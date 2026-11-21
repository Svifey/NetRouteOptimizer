param(
  [int]$Attempts = 7
)

. "$PSScriptRoot\NetRouteCommon.ps1"

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$runRoot = New-NroRunDirectory -Prefix 'dns_benchmark'
$logRoot = Join-Path $runRoot 'logs'
Start-Transcript -Path (Join-Path $logRoot 'transcript.txt') -Force | Out-Null

Write-Host "DNS benchmark folder: $runRoot"

$context = Get-NroNetworkContext
Save-NroJson -Data $context -Path (Join-Path $runRoot 'network_context.json')

$currentServers = @()
if (-not [string]::IsNullOrWhiteSpace($context.DnsServers)) {
  $currentServers = @($context.DnsServers -split ',\s*' | Where-Object { $_ })
}

$resolverItems = New-Object System.Collections.Generic.List[object]
$index = 1
foreach ($server in $currentServers) {
  $resolverItems.Add([pscustomobject]@{ Provider = "Current DNS $index"; Server = $server }) | Out-Null
  $index++
}
foreach ($item in @(
  @{ Provider = 'ISP secondary'; Server = '213.57.22.5' },
  @{ Provider = 'ISP primary'; Server = '213.57.2.5' },
  @{ Provider = 'Cloudflare primary'; Server = '1.1.1.1' },
  @{ Provider = 'Cloudflare secondary'; Server = '1.0.0.1' },
  @{ Provider = 'Google primary'; Server = '8.8.8.8' },
  @{ Provider = 'Google secondary'; Server = '8.8.4.4' },
  @{ Provider = 'Quad9'; Server = '9.9.9.9' }
)) {
  $resolverItems.Add([pscustomobject]$item) | Out-Null
}

$resolvers = $resolverItems |
  Group-Object Server |
  ForEach-Object {
    $names = ($_.Group | Select-Object -ExpandProperty Provider) -join ' / '
    [pscustomobject]@{ Provider = $names; Server = $_.Name }
  }

$namesToTest = @(
  (Get-NroServiceTargets | Where-Object Kind -eq 'Hostname' | Select-Object -ExpandProperty Target)
  'valorant.com'
) | Select-Object -Unique

Write-Host 'Running DNS resolver benchmark.'
$rawRows = foreach ($resolver in $resolvers) {
  foreach ($name in $namesToTest) {
    Invoke-NroDnsTiming -Name $name -Server $resolver.Server -Attempts $Attempts -Provider $resolver.Provider
  }
}
Save-NroTable -Data $rawRows -CsvPath (Join-Path $runRoot 'dns_benchmark_raw.csv') -TextPath (Join-Path $runRoot 'dns_benchmark_raw.txt')

$summary = Get-NroDnsSummary -Rows $rawRows | Sort-Object AvgMs
Save-NroTable -Data $summary -CsvPath (Join-Path $runRoot 'dns_benchmark_summary.csv') -TextPath (Join-Path $runRoot 'dns_benchmark_summary.txt')

$best = $summary | Where-Object { $_.SuccessfulQueries -gt 0 } | Select-Object -First 1
$worst = $summary | Where-Object { $_.SuccessfulQueries -gt 0 } | Sort-Object AvgMs -Descending | Select-Object -First 1

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('# DNS Benchmark') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')") | Out-Null
$lines.Add('Run folder: `' + $runRoot + '`') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("Current adapter DNS: $($context.DnsServers)") | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Resolver Ranking') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('| Rank | Resolver | Server | Avg | Min | Max | Failed |') | Out-Null
$lines.Add('| ---: | --- | --- | ---: | ---: | ---: | ---: |') | Out-Null
$rank = 1
foreach ($row in $summary) {
  $lines.Add("| $rank | $($row.Provider) | $($row.Server) | $($row.AvgMs) ms | $($row.MinMs) ms | $($row.MaxMs) ms | $($row.FailedQueries) |") | Out-Null
  $rank++
}
$lines.Add('') | Out-Null
$lines.Add('## Recommendation') | Out-Null
$lines.Add('') | Out-Null
if ($best) {
  $lines.Add('- Best resolver in this run: ' + $best.Provider + ' `' + $best.Server + '` at ' + $best.AvgMs + ' ms average.') | Out-Null
}
if ($worst) {
  $lines.Add('- Worst resolver in this run: ' + $worst.Provider + ' `' + $worst.Server + '` at ' + $worst.AvgMs + ' ms average.') | Out-Null
}
$lines.Add('- This script did not change DNS. Treat the winner as a candidate to test, not magic.') | Out-Null
$lines.Add('- For gaming, DNS can affect login/API/CDN address choice, but in-match ping is mostly routing and server selection.') | Out-Null

($lines -join [Environment]::NewLine) | Out-File -LiteralPath (Join-Path $runRoot 'DNS_BENCHMARK_REPORT.md') -Encoding UTF8 -Width 260
($lines -join [Environment]::NewLine) | Out-File -LiteralPath (Join-Path $script:NroResultsRoot 'LATEST_DNS_BENCHMARK_REPORT.md') -Encoding UTF8 -Width 260

Save-NroJson -Data ([ordered]@{
  RunRoot = $runRoot
  BestProvider = if ($best) { $best.Provider } else { '' }
  BestServer = if ($best) { $best.Server } else { '' }
  BestAvgMs = if ($best) { $best.AvgMs } else { '' }
}) -Path (Join-Path $runRoot 'summary.json')

Write-Host "DNS benchmark complete: $runRoot"
if ($best) { Write-Host "Best DNS: $($best.Provider) $($best.Server) ($($best.AvgMs) ms avg)" }
Stop-Transcript | Out-Null

param(
  [int]$ResolveAttempts = 8,
  [int]$PingCount = 40,
  [int]$TraceMaxHops = 18
)

. "$PSScriptRoot\NetRouteCommon.ps1"

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$runRoot = New-NroRunDirectory -Prefix 'route_benchmark'
$logRoot = Join-Path $runRoot 'logs'
Start-Transcript -Path (Join-Path $logRoot 'transcript.txt') -Force | Out-Null

Write-Host "Route benchmark folder: $runRoot"

$context = Get-NroNetworkContext
Save-NroJson -Data $context -Path (Join-Path $runRoot 'network_context.json')

$serviceTargets = Get-NroServiceTargets
$hostnameTargets = @($serviceTargets | Where-Object Kind -eq 'Hostname')
$directIpTargets = @($serviceTargets | Where-Object Kind -eq 'IP')
$hostnames = @($hostnameTargets | Select-Object -ExpandProperty Target -Unique)

Write-Host 'Resolving hostnames repeatedly.'
$resolveRows = foreach ($target in $hostnameTargets) {
  foreach ($row in (Resolve-NroNameMany -Name $target.Target -Attempts $ResolveAttempts)) {
    [pscustomobject]@{
      ServiceGroup = $target.ServiceGroup
      Service = $target.Service
      Name = $row.Name
      Attempt = $row.Attempt
      Status = $row.Status
      Addresses = $row.Addresses
    }
  }
}
Save-NroTable -Data $resolveRows -CsvPath (Join-Path $runRoot 'resolved_addresses.csv') -TextPath (Join-Path $runRoot 'resolved_addresses.txt')

$targetRows = New-Object System.Collections.Generic.List[object]
foreach ($target in $hostnameTargets) {
  $nameRows = $resolveRows | Where-Object Name -eq $target.Target
  foreach ($ip in (Get-NroUniqueResolvedIps -Rows $nameRows)) {
    $targetRows.Add([pscustomobject]@{
      ServiceGroup = $target.ServiceGroup
      Service = $target.Service
      Source = 'Resolved'
      Hostname = $target.Target
      IP = $ip
    }) | Out-Null
  }
}
foreach ($target in $directIpTargets) {
  $source = 'Direct IP'
  $targetRows.Add([pscustomobject]@{
    ServiceGroup = $target.ServiceGroup
    Service = $target.Service
    Source = $source
    Hostname = $target.Service
    IP = $target.Target
  }) | Out-Null
}
$targets = $targetRows | Sort-Object IP, Hostname -Unique
Save-NroTable -Data $targets -CsvPath (Join-Path $runRoot 'route_targets.csv') -TextPath (Join-Path $runRoot 'route_targets.txt')

Write-Host 'Pinging each resolved route target.'
$pingRows = foreach ($target in $targets) {
  $ping = Invoke-NroPingSummary -Target $target.IP -Count $PingCount
  [pscustomobject]@{
    ServiceGroup = $target.ServiceGroup
    Service = $target.Service
    Source = $target.Source
    Hostname = $target.Hostname
    IP = $target.IP
    Sent = $ping.Sent
    Received = $ping.Received
    LossPercent = $ping.LossPercent
    MinMs = $ping.MinMs
    AvgMs = $ping.AvgMs
    MaxMs = $ping.MaxMs
    JitterMs = $ping.JitterMs
    Status = $ping.Status
    Method = $ping.Method
  }
}
Save-NroTable -Data $pingRows -CsvPath (Join-Path $runRoot 'route_ping_summary.csv') -TextPath (Join-Path $runRoot 'route_ping_summary.txt')

# Traceroutes are slow, so only trace what helps an ISP ticket: the best and worst
# answering route for each gaming hostname, plus any hostname with a big spread.
# Routes that never answered are skipped (a trace to them runs the full hop count).
$traceTargets = foreach ($group in ($pingRows | Where-Object { $null -ne $_.AvgMs } | Group-Object Hostname)) {
  $sorted = @($group.Group | Sort-Object { [double]$_.AvgMs })
  $spread = [double]$sorted[-1].AvgMs - [double]$sorted[0].AvgMs
  if ($sorted[0].ServiceGroup -eq 'Gaming' -or $spread -ge 25) {
    $sorted[0]
    if ($sorted.Count -gt 1) { $sorted[-1] }
  }
}
$traceTargets = @($traceTargets | Sort-Object IP -Unique)
Write-Host "Running traceroutes ($($traceTargets.Count) routes)."
foreach ($target in $traceTargets) {
  $safeHost = ConvertTo-NroSafeFileName -Value $target.Hostname
  $safeIp = ConvertTo-NroSafeFileName -Value $target.IP
  Invoke-NroTraceRoute -Target $target.IP -LogPath (Join-Path $logRoot "tracert_$safeHost`_$safeIp.txt") -MaxHops $TraceMaxHops
}

$winner = Get-NroPingWinnerSummary -Rows $pingRows
$rotationRows = foreach ($name in $hostnames) {
  $ips = @($targets | Where-Object Hostname -eq $name | Select-Object -ExpandProperty IP -Unique)
  $pings = @($pingRows | Where-Object Hostname -eq $name | Where-Object { $null -ne $_.AvgMs })
  $bestAvg = if ($pings.Count) { ($pings | Sort-Object AvgMs | Select-Object -First 1).AvgMs } else { $null }
  $worstAvg = if ($pings.Count) { ($pings | Sort-Object AvgMs -Descending | Select-Object -First 1).AvgMs } else { $null }
  $targetInfo = Get-NroServiceTargetInfo -Target $name
  [pscustomobject]@{
    ServiceGroup = $targetInfo.ServiceGroup
    Service = $targetInfo.Service
    Hostname = $name
    UniqueIPs = $ips.Count
    IPs = ($ips -join ', ')
    BestAvgMs = $bestAvg
    WorstAvgMs = $worstAvg
    AvgSpreadMs = if ($null -ne $bestAvg -and $null -ne $worstAvg) { [Math]::Round([double]$worstAvg - [double]$bestAvg, 2) } else { $null }
    RouteRotationRisk = if ($ips.Count -gt 1 -and $null -ne $bestAvg -and $null -ne $worstAvg -and ([double]$worstAvg - [double]$bestAvg) -ge 25) { 'High' } elseif ($ips.Count -gt 1) { 'Present' } else { 'Low' }
  }
}
Save-NroTable -Data $rotationRows -CsvPath (Join-Path $runRoot 'route_rotation_analysis.csv') -TextPath (Join-Path $runRoot 'route_rotation_analysis.txt')

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('# Route Benchmark') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')") | Out-Null
$lines.Add('Run folder: `' + $runRoot + '`') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Winners And Problems') | Out-Null
$lines.Add('') | Out-Null
if ($winner.BestByAverage) { $lines.Add("- Best route by average ping: $($winner.BestByAverage.IP) from $($winner.BestByAverage.Hostname), $($winner.BestByAverage.AvgMs) ms.") | Out-Null }
if ($winner.WorstByMax) { $lines.Add("- Worst route by max spike: $($winner.WorstByMax.IP) from $($winner.WorstByMax.Hostname), max $($winner.WorstByMax.MaxMs) ms.") | Out-Null }
if ($winner.WorstByJitter) { $lines.Add("- Most unstable route by jitter: $($winner.WorstByJitter.IP) from $($winner.WorstByJitter.Hostname), jitter $($winner.WorstByJitter.JitterMs) ms.") | Out-Null }
$lines.Add('') | Out-Null
$lines.Add('## Route Ping Summary') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('| Group | Service | Hostname | IP | Loss | Avg | Max | Jitter | Source |') | Out-Null
$lines.Add('| --- | --- | --- | --- | ---: | ---: | ---: | ---: | --- |') | Out-Null
foreach ($row in ($pingRows | Sort-Object AvgMs)) {
  $lines.Add("| $($row.ServiceGroup) | $($row.Service) | $($row.Hostname) | $($row.IP) | $($row.LossPercent)% | $($row.AvgMs) ms | $($row.MaxMs) ms | $($row.JitterMs) ms | $($row.Source) |") | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('## Route Rotation Analysis') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('| Group | Service | Hostname | Unique IPs | Best Avg | Worst Avg | Spread | Risk |') | Out-Null
$lines.Add('| --- | --- | --- | ---: | ---: | ---: | ---: | --- |') | Out-Null
foreach ($row in $rotationRows) {
  $lines.Add("| $($row.ServiceGroup) | $($row.Service) | $($row.Hostname) | $($row.UniqueIPs) | $($row.BestAvgMs) ms | $($row.WorstAvgMs) ms | $($row.AvgSpreadMs) ms | $($row.RouteRotationRisk) |") | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('Traceroute logs are in the run folder logs directory.') | Out-Null
$lines.Add('No network settings were changed.') | Out-Null

($lines -join [Environment]::NewLine) | Out-File -LiteralPath (Join-Path $runRoot 'ROUTE_BENCHMARK_REPORT.md') -Encoding UTF8 -Width 260
($lines -join [Environment]::NewLine) | Out-File -LiteralPath (Join-Path $script:NroResultsRoot 'LATEST_ROUTE_BENCHMARK_REPORT.md') -Encoding UTF8 -Width 260

Save-NroJson -Data ([ordered]@{
  RunRoot = $runRoot
  BestRouteIP = if ($winner.BestByAverage) { $winner.BestByAverage.IP } else { '' }
  BestRouteAvgMs = if ($winner.BestByAverage) { $winner.BestByAverage.AvgMs } else { '' }
  WorstRouteIP = if ($winner.WorstByMax) { $winner.WorstByMax.IP } else { '' }
  WorstRouteMaxMs = if ($winner.WorstByMax) { $winner.WorstByMax.MaxMs } else { '' }
}) -Path (Join-Path $runRoot 'summary.json')

Write-Host "Route benchmark complete: $runRoot"
Stop-Transcript | Out-Null

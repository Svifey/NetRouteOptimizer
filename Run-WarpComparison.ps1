param(
  [int]$PingCount = 30,
  [int]$DnsAttempts = 5,
  [string]$Preset = ''
)

. "$PSScriptRoot\NetRouteCommon.ps1"

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

function Invoke-WarpPhase {
  param(
    [Parameter(Mandatory=$true)][string]$PhaseName,
    [Parameter(Mandatory=$true)][string]$PhaseRoot,
    [int]$PingCount,
    [int]$DnsAttempts,
    [string]$Preset
  )

  New-Item -ItemType Directory -Path $PhaseRoot -Force | Out-Null
  New-Item -ItemType Directory -Path (Join-Path $PhaseRoot 'logs') -Force | Out-Null
  $context = Get-NroNetworkContext
  Save-NroJson -Data $context -Path (Join-Path $PhaseRoot 'network_context.json')
  ($context | Format-List | Out-String -Width 220).TrimEnd() |
    Out-File -LiteralPath (Join-Path $PhaseRoot 'network_context.txt') -Encoding UTF8 -Width 220

  $targetItems = New-Object System.Collections.Generic.List[object]
  if (-not [string]::IsNullOrWhiteSpace($context.DefaultGateway)) {
    $targetItems.Add([pscustomobject]@{ ServiceGroup = 'Local Network'; Service = 'Default gateway'; Target = $context.DefaultGateway; Kind = 'IP' }) | Out-Null
  }
  foreach ($target in (Get-NroServiceTargets -Preset $Preset)) { $targetItems.Add($target) | Out-Null }
  $targetItems = $targetItems | Sort-Object Target -Unique

  $pingRows = foreach ($target in $targetItems) {
    $ping = Invoke-NroPingSummary -Target $target.Target -Count $PingCount
    [pscustomobject]@{
      ServiceGroup = $target.ServiceGroup
      Service = $target.Service
      Target = $ping.Target
      Sent = $ping.Sent
      Received = $ping.Received
      LossPercent = $ping.LossPercent
      MinMs = $ping.MinMs
      AvgMs = $ping.AvgMs
      MaxMs = $ping.MaxMs
      JitterMs = $ping.JitterMs
      Status = $ping.Status
    }
  }
  Save-NroTable -Data $pingRows -CsvPath (Join-Path $PhaseRoot 'ping_summary.csv') -TextPath (Join-Path $PhaseRoot 'ping_summary.txt')

  $dnsNames = @($targetItems | Where-Object Kind -eq 'Hostname' | Select-Object -ExpandProperty Target -Unique)
  $dnsRows = foreach ($name in $dnsNames) {
    $info = Get-NroServiceTargetInfo -Target $name
    foreach ($row in (Invoke-NroDnsTiming -Name $name -Attempts $DnsAttempts -Provider $PhaseName)) {
      [pscustomobject]@{
        ServiceGroup = $info.ServiceGroup
        Service = $info.Service
        Provider = $row.Provider
        Server = $row.Server
        Name = $row.Name
        Attempt = $row.Attempt
        Milliseconds = $row.Milliseconds
        Status = $row.Status
        Addresses = $row.Addresses
      }
    }
  }
  Save-NroTable -Data $dnsRows -CsvPath (Join-Path $PhaseRoot 'dns_timing.csv') -TextPath (Join-Path $PhaseRoot 'dns_timing.txt')

  $traceTargets = @($targetItems | Where-Object { $_.ServiceGroup -in @('Gaming','Streaming','General') } | Select-Object -ExpandProperty Target -Unique)
  foreach ($target in $traceTargets) {
    Invoke-NroTraceRoute -Target $target -LogPath (Join-Path $PhaseRoot "logs\tracert_$(ConvertTo-NroSafeFileName $target).txt") -MaxHops 18
  }
}

$runRoot = New-NroRunDirectory -Prefix 'warp_comparison'
$logRoot = Join-Path $runRoot 'logs'
Start-Transcript -Path (Join-Path $logRoot 'transcript.txt') -Force | Out-Null

Write-Host "WARP comparison folder: $runRoot"
Write-Host 'Phase 1: testing normal connection. Make sure Cloudflare WARP is OFF.'
Read-Host 'Press Enter when WARP is OFF'
Invoke-WarpPhase -PhaseName 'normal' -PhaseRoot (Join-Path $runRoot 'normal') -PingCount $PingCount -DnsAttempts $DnsAttempts -Preset $Preset

Write-Host ''
Write-Host 'Turn Cloudflare WARP ON manually, wait until it is connected, then press Enter.'
Read-Host 'Press Enter when WARP is ON'
Invoke-WarpPhase -PhaseName 'warp' -PhaseRoot (Join-Path $runRoot 'warp') -PingCount $PingCount -DnsAttempts $DnsAttempts -Preset $Preset

Write-Host ''
Write-Host 'Turn Cloudflare WARP OFF manually, wait until normal internet is restored, then press Enter.'
Read-Host 'Press Enter when WARP is OFF again'

$normalPing = Import-Csv -LiteralPath (Join-Path $runRoot 'normal\ping_summary.csv')
$warpPing = Import-Csv -LiteralPath (Join-Path $runRoot 'warp\ping_summary.csv')
$compare = foreach ($normal in $normalPing) {
  $warp = $warpPing | Where-Object Target -eq $normal.Target | Select-Object -First 1
  if ($warp) {
    [pscustomobject]@{
      ServiceGroup = $normal.ServiceGroup
      Service = $normal.Service
      Target = $normal.Target
      NormalAvgMs = $normal.AvgMs
      WarpAvgMs = $warp.AvgMs
      AvgDeltaMs = if ($normal.AvgMs -ne '' -and $warp.AvgMs -ne '') { [Math]::Round([double]$warp.AvgMs - [double]$normal.AvgMs, 2) } else { $null }
      NormalMaxMs = $normal.MaxMs
      WarpMaxMs = $warp.MaxMs
      MaxDeltaMs = if ($normal.MaxMs -ne '' -and $warp.MaxMs -ne '') { [Math]::Round([double]$warp.MaxMs - [double]$normal.MaxMs, 2) } else { $null }
      NormalJitterMs = $normal.JitterMs
      WarpJitterMs = $warp.JitterMs
      JitterDeltaMs = if ($normal.JitterMs -ne '' -and $warp.JitterMs -ne '') { [Math]::Round([double]$warp.JitterMs - [double]$normal.JitterMs, 2) } else { $null }
      NormalLoss = $normal.LossPercent
      WarpLoss = $warp.LossPercent
    }
  }
}
Save-NroTable -Data $compare -CsvPath (Join-Path $runRoot 'warp_comparison.csv') -TextPath (Join-Path $runRoot 'warp_comparison.txt')

$summary = Get-NroComparisonSummary -Rows $compare -OverlayName 'WARP'
$groupSummary = Get-NroServiceGroupComparison -Rows $compare -OverlayName 'WARP'
Save-NroTable -Data $groupSummary -CsvPath (Join-Path $runRoot 'warp_service_group_summary.csv') -TextPath (Join-Path $runRoot 'warp_service_group_summary.txt')
$result = $summary.Verdict
if ($summary.HelpedTargets -gt 0 -and $summary.HurtTargets -eq 0) {
  $decision = 'Use WARP for the tested services.'
} elseif ($summary.HurtTargets -gt $summary.HelpedTargets) {
  $decision = 'Do not use WARP as your default based on this run.'
} elseif ($summary.HelpedTargets -gt $summary.HurtTargets) {
  $decision = 'Use WARP only for the service groups that improved.'
} else {
  $decision = 'WARP did not clearly beat normal internet in this run.'
}

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('# Cloudflare WARP Comparison') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')") | Out-Null
$lines.Add('Run folder: `' + $runRoot + '`') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("Result: $result") | Out-Null
$lines.Add("Decision: $decision") | Out-Null
$lines.Add("Compared targets: $($summary.ComparedTargets); helped: $($summary.HelpedTargets); hurt: $($summary.HurtTargets); neutral: $($summary.NeutralTargets); average delta: $($summary.AverageDeltaMs) ms.") | Out-Null
$lines.Add('') | Out-Null
$lines.Add('Negative deltas mean WARP was faster/better. Positive deltas mean WARP was worse.') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Service Group Summary') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('| Group | Compared | Helped | Hurt | Neutral | Avg Delta | Verdict |') | Out-Null
$lines.Add('| --- | ---: | ---: | ---: | ---: | ---: | --- |') | Out-Null
foreach ($row in $groupSummary) {
  $lines.Add("| $($row.ServiceGroup) | $($row.ComparedTargets) | $($row.HelpedTargets) | $($row.HurtTargets) | $($row.NeutralTargets) | $($row.AverageDeltaMs) ms | $($row.Verdict) |") | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('## Target Details') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('| Group | Service | Target | Normal Avg | WARP Avg | Delta | Normal Max | WARP Max | Max Delta | Normal Jitter | WARP Jitter |') | Out-Null
$lines.Add('| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |') | Out-Null
foreach ($row in $compare) {
  $lines.Add("| $($row.ServiceGroup) | $($row.Service) | $($row.Target) | $($row.NormalAvgMs) ms | $($row.WarpAvgMs) ms | $($row.AvgDeltaMs) ms | $($row.NormalMaxMs) ms | $($row.WarpMaxMs) ms | $($row.MaxDeltaMs) ms | $($row.NormalJitterMs) ms | $($row.WarpJitterMs) ms |") | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('No WARP install, DNS setting, adapter setting, registry value, firewall rule, or service setting was changed by this script.') | Out-Null

($lines -join [Environment]::NewLine) | Out-File -LiteralPath (Join-Path $runRoot 'WARP_COMPARISON_REPORT.md') -Encoding UTF8 -Width 260
($lines -join [Environment]::NewLine) | Out-File -LiteralPath (Join-Path $script:NroResultsRoot 'LATEST_WARP_COMPARISON_REPORT.md') -Encoding UTF8 -Width 260

Write-Host $result
Write-Host $decision
Write-Host "WARP comparison complete: $runRoot"
Stop-Transcript | Out-Null

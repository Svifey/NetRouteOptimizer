param(
  [int]$PingCount = 30,
  [int]$DnsAttempts = 5,
  [string]$Preset = ''
)

. "$PSScriptRoot\..\NetRouteCommon.ps1"

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

function Invoke-WireGuardPhase {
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

$runRoot = New-NroRunDirectory -Prefix 'wireguard_vps_comparison'
$logRoot = Join-Path $runRoot 'logs'
Start-Transcript -Path (Join-Path $logRoot 'transcript.txt') -Force | Out-Null

Write-Host "WireGuard comparison folder: $runRoot"
Write-Host 'Phase 1: testing normal route. Make sure WireGuard is disconnected.'
Read-Host 'Press Enter when WireGuard is disconnected'
Invoke-WireGuardPhase -PhaseName 'normal' -PhaseRoot (Join-Path $runRoot 'normal') -PingCount $PingCount -DnsAttempts $DnsAttempts -Preset $Preset

Write-Host ''
Write-Host 'Connect WireGuard manually, wait until the tunnel is active, then press Enter.'
Read-Host 'Press Enter when WireGuard is connected'
Invoke-WireGuardPhase -PhaseName 'wireguard' -PhaseRoot (Join-Path $runRoot 'wireguard') -PingCount $PingCount -DnsAttempts $DnsAttempts -Preset $Preset

Write-Host ''
Write-Host 'Disconnect WireGuard manually, then press Enter.'
Read-Host 'Press Enter when WireGuard is disconnected again'

$normalPing = Import-Csv -LiteralPath (Join-Path $runRoot 'normal\ping_summary.csv')
$wgPing = Import-Csv -LiteralPath (Join-Path $runRoot 'wireguard\ping_summary.csv')
$compare = foreach ($normal in $normalPing) {
  $wg = $wgPing | Where-Object Target -eq $normal.Target | Select-Object -First 1
  if ($wg) {
    [pscustomobject]@{
      ServiceGroup = $normal.ServiceGroup
      Service = $normal.Service
      Target = $normal.Target
      NormalAvgMs = $normal.AvgMs
      WireGuardAvgMs = $wg.AvgMs
      AvgDeltaMs = if ($normal.AvgMs -ne '' -and $wg.AvgMs -ne '') { [Math]::Round([double]$wg.AvgMs - [double]$normal.AvgMs, 2) } else { $null }
      NormalMaxMs = $normal.MaxMs
      WireGuardMaxMs = $wg.MaxMs
      MaxDeltaMs = if ($normal.MaxMs -ne '' -and $wg.MaxMs -ne '') { [Math]::Round([double]$wg.MaxMs - [double]$normal.MaxMs, 2) } else { $null }
      NormalJitterMs = $normal.JitterMs
      WireGuardJitterMs = $wg.JitterMs
      JitterDeltaMs = if ($normal.JitterMs -ne '' -and $wg.JitterMs -ne '') { [Math]::Round([double]$wg.JitterMs - [double]$normal.JitterMs, 2) } else { $null }
      NormalLoss = $normal.LossPercent
      WireGuardLoss = $wg.LossPercent
    }
  }
}
Save-NroTable -Data $compare -CsvPath (Join-Path $runRoot 'wireguard_comparison.csv') -TextPath (Join-Path $runRoot 'wireguard_comparison.txt')

$summary = Get-NroComparisonSummary -Rows $compare -OverlayName 'WireGuard/VPS'
$groupSummary = Get-NroServiceGroupComparison -Rows $compare -OverlayName 'WireGuard/VPS'
Save-NroTable -Data $groupSummary -CsvPath (Join-Path $runRoot 'wireguard_service_group_summary.csv') -TextPath (Join-Path $runRoot 'wireguard_service_group_summary.txt')
$result = $summary.Verdict
if ($summary.HelpedTargets -gt 0 -and $summary.HurtTargets -eq 0) {
  $decision = 'WireGuard helped.'
} elseif ($summary.HurtTargets -gt $summary.HelpedTargets) {
  $decision = 'WireGuard is not worth using for this VPS.'
} elseif ($summary.HelpedTargets -gt $summary.HurtTargets) {
  $decision = 'WireGuard helped only some services. Use it only for the groups that improved.'
} else {
  $decision = 'WireGuard was mixed or neutral.'
}

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('# Normal Vs WireGuard VPS Comparison') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')") | Out-Null
$lines.Add("Result: $result") | Out-Null
$lines.Add("Decision: $decision") | Out-Null
$lines.Add("Compared targets: $($summary.ComparedTargets); helped: $($summary.HelpedTargets); hurt: $($summary.HurtTargets); neutral: $($summary.NeutralTargets); average delta: $($summary.AverageDeltaMs) ms.") | Out-Null
$lines.Add('') | Out-Null
$lines.Add('Negative deltas mean WireGuard was faster/better. Positive deltas mean WireGuard was worse.') | Out-Null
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
$lines.Add('| Group | Service | Target | Normal Avg | WireGuard Avg | Delta | Normal Max | WireGuard Max | Max Delta | Normal Jitter | WireGuard Jitter |') | Out-Null
$lines.Add('| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |') | Out-Null
foreach ($row in $compare) {
  $lines.Add("| $($row.ServiceGroup) | $($row.Service) | $($row.Target) | $($row.NormalAvgMs) ms | $($row.WireGuardAvgMs) ms | $($row.AvgDeltaMs) ms | $($row.NormalMaxMs) ms | $($row.WireGuardMaxMs) ms | $($row.MaxDeltaMs) ms | $($row.NormalJitterMs) ms | $($row.WireGuardJitterMs) ms |") | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('No WireGuard install or tunnel configuration was performed by this script.') | Out-Null

($lines -join [Environment]::NewLine) | Out-File -LiteralPath (Join-Path $runRoot 'WIREGUARD_COMPARISON_REPORT.md') -Encoding UTF8 -Width 260
($lines -join [Environment]::NewLine) | Out-File -LiteralPath (Join-Path $script:NroResultsRoot 'LATEST_WIREGUARD_COMPARISON_REPORT.md') -Encoding UTF8 -Width 260

Write-Host $result
Write-Host $decision
Write-Host "WireGuard comparison complete: $runRoot"
Stop-Transcript | Out-Null

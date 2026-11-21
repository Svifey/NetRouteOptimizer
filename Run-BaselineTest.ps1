param(
  [int]$PingCount = 30,
  [string]$Preset = ''
)

. "$PSScriptRoot\NetRouteCommon.ps1"

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$runRoot = New-NroRunDirectory -Prefix 'baseline'
$logRoot = Join-Path $runRoot 'logs'
Start-Transcript -Path (Join-Path $logRoot 'transcript.txt') -Force | Out-Null

Write-Host "Baseline run folder: $runRoot"

$context = Get-NroNetworkContext
Save-NroJson -Data $context -Path (Join-Path $runRoot 'network_context.json')
($context | Format-List | Out-String -Width 220).TrimEnd() |
  Out-File -LiteralPath (Join-Path $runRoot 'network_context.txt') -Encoding UTF8 -Width 220

Get-NetAdapter |
  Select-Object Name, InterfaceDescription, Status, LinkSpeed, MediaType, MacAddress |
  Export-Csv -LiteralPath (Join-Path $runRoot 'network_adapters.csv') -NoTypeInformation -Encoding UTF8

Get-DnsClientServerAddress -AddressFamily IPv4, IPv6 |
  Export-Csv -LiteralPath (Join-Path $runRoot 'dns_servers.csv') -NoTypeInformation -Encoding UTF8

$targetItems = New-Object System.Collections.Generic.List[object]
if (-not [string]::IsNullOrWhiteSpace($context.DefaultGateway)) {
  $targetItems.Add([pscustomobject]@{
    ServiceGroup = 'Local Network'
    Service = 'Default gateway'
    Target = $context.DefaultGateway
  }) | Out-Null
}
foreach ($target in (Get-NroServiceTargets -Preset $Preset)) {
  $targetItems.Add([pscustomobject]@{
    ServiceGroup = $target.ServiceGroup
    Service = $target.Service
    Target = $target.Target
  }) | Out-Null
}
$targetItems = $targetItems | Sort-Object Target -Unique

Write-Host 'Running baseline ping tests.'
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
Save-NroTable -Data $pingRows -CsvPath (Join-Path $runRoot 'baseline_ping.csv') -TextPath (Join-Path $runRoot 'baseline_ping.txt')

$winner = Get-NroPingWinnerSummary -Rows $pingRows

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('# Baseline Network Test') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')") | Out-Null
$lines.Add('Run folder: `' + $runRoot + '`') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Network Context') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("- Active adapter: $($context.ActiveAdapter)") | Out-Null
$lines.Add("- Adapter description: $($context.InterfaceDescription)") | Out-Null
$lines.Add("- Status: $($context.Status)") | Out-Null
$lines.Add("- Link speed: $($context.LinkSpeed)") | Out-Null
$lines.Add("- Media type: $($context.MediaType)") | Out-Null
$lines.Add("- Local IPv4: $($context.LocalIPv4)") | Out-Null
$lines.Add("- Default gateway: $($context.DefaultGateway)") | Out-Null
$lines.Add("- DNS servers: $($context.DnsServers)") | Out-Null
$lines.Add("- Public IP: $($context.PublicIp)") | Out-Null
$lines.Add("- Cloudflare WARP appears active: $($context.WarpAppearsActive)") | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Ping Results') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('| Group | Service | Target | Loss | Min | Avg | Max | Jitter | Status |') | Out-Null
$lines.Add('| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | --- |') | Out-Null
foreach ($row in $pingRows) {
  $lines.Add("| $($row.ServiceGroup) | $($row.Service) | $($row.Target) | $($row.LossPercent)% | $($row.MinMs) ms | $($row.AvgMs) ms | $($row.MaxMs) ms | $($row.JitterMs) ms | $($row.Status) |") | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('## Quick Interpretation') | Out-Null
$lines.Add('') | Out-Null
if ($winner.WorstByLoss -and [double]$winner.WorstByLoss.LossPercent -gt 0) {
  $lines.Add("- Packet loss was observed. Highest loss: $($winner.WorstByLoss.Target) at $($winner.WorstByLoss.LossPercent)%.") | Out-Null
} else {
  $lines.Add('- No packet loss was observed in this baseline sample.') | Out-Null
}
if ($winner.WorstByJitter) {
  $lines.Add("- Highest jitter: $($winner.WorstByJitter.Target) at $($winner.WorstByJitter.JitterMs) ms.") | Out-Null
}
if ($context.DefaultGateway) {
  $gatewayRow = $pingRows | Where-Object Target -eq $context.DefaultGateway | Select-Object -First 1
  if ($gatewayRow -and [double]$gatewayRow.AvgMs -le 5 -and [double]$gatewayRow.LossPercent -eq 0) {
    $lines.Add('- Local gateway looks clean in this sample. That points away from local Ethernet/router link trouble.') | Out-Null
  }
}
$lines.Add('') | Out-Null
$lines.Add('No settings were changed.') | Out-Null

($lines -join [Environment]::NewLine) | Out-File -LiteralPath (Join-Path $runRoot 'BASELINE_REPORT.md') -Encoding UTF8 -Width 260
($lines -join [Environment]::NewLine) | Out-File -LiteralPath (Join-Path $script:NroResultsRoot 'LATEST_BASELINE_REPORT.md') -Encoding UTF8 -Width 260

Write-Host "Baseline complete: $runRoot"
Stop-Transcript | Out-Null

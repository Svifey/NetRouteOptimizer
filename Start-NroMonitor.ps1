param(
  # Minutes between samples.
  [ValidateRange(1, 240)][int]$IntervalMinutes = 15,
  # How long to keep sampling. Leave the window open (minimized is fine).
  [ValidateRange(0.1, 168)][double]$DurationHours = 24,
  # Pings per target per sample. Small on purpose: this runs while you use the PC.
  [ValidateRange(3, 60)][int]$PingCount = 10,
  # Take one sample and exit. Useful with Windows Task Scheduler.
  [switch]$Once
)

. "$PSScriptRoot\NetRouteCommon.ps1"

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$inv = [Globalization.CultureInfo]::InvariantCulture

$monitorRoot = Join-Path $script:NroResultsRoot 'monitor'
New-Item -ItemType Directory -Path $monitorRoot -Force | Out-Null
$samplesPath = Join-Path $monitorRoot 'monitor_samples.csv'

function Get-MonitorTargets {
  $list = New-Object System.Collections.Generic.List[object]
  $route = Get-NroDefaultRoute
  if ($route -and $route.NextHop) {
    $list.Add([pscustomobject]@{ ServiceGroup = 'Local'; Service = 'Router'; Target = [string]$route.NextHop }) | Out-Null
  }
  $gaming = @(Get-NroServiceTargets | Where-Object { $_.ServiceGroup -eq 'Gaming' -and $_.Service -notmatch 'Discord' } | Select-Object -First 3)
  foreach ($t in $gaming) { $list.Add([pscustomobject]@{ ServiceGroup = 'Gaming'; Service = $t.Service; Target = $t.Target }) | Out-Null }
  $list.Add([pscustomobject]@{ ServiceGroup = 'General'; Service = 'Cloudflare DNS'; Target = '1.1.1.1' }) | Out-Null
  return $list
}

function Format-MonitorNumber {
  param($Value)
  if ($null -eq $Value) { return '' }
  return ([double]$Value).ToString('0.##', $inv)
}

function Invoke-MonitorSample {
  $stamp = Get-Date
  $targets = Get-MonitorTargets
  $rows = foreach ($t in $targets) {
    $ping = Invoke-NroPingSummary -Target $t.Target -Count $PingCount
    [pscustomobject]@{
      Timestamp = $stamp.ToString('s', $inv)
      ServiceGroup = $t.ServiceGroup
      Service = $t.Service
      Target = $t.Target
      AvgMs = Format-MonitorNumber $ping.AvgMs
      MaxMs = Format-MonitorNumber $ping.MaxMs
      JitterMs = Format-MonitorNumber $ping.JitterMs
      LossPercent = Format-MonitorNumber $ping.LossPercent
    }
  }
  $rows | Export-Csv -LiteralPath $samplesPath -NoTypeInformation -Encoding UTF8 -Append
  $summary = ($rows | ForEach-Object {
    $v = if ($_.AvgMs -eq '') { 'no reply' } else { "$($_.AvgMs) ms" }
    "$($_.Service): $v"
  }) -join ' | '
  Write-Host "[$($stamp.ToString('HH:mm'))] $summary"
}

if ($Once) {
  Invoke-MonitorSample
  exit 0
}

$end = (Get-Date).AddHours($DurationHours)
$sampleCount = [Math]::Ceiling($DurationHours * 60 / $IntervalMinutes)
Write-Host ''
Write-Host 'NetRouteOptimizer - time-of-day monitor'
Write-Host "One light sample every $IntervalMinutes min until $($end.ToString('ddd HH:mm')) (about $sampleCount samples)."
Write-Host "Each sample sends $PingCount pings to your router, up to 3 game targets and 1.1.1.1. It is safe to keep using the PC."
Write-Host "Samples are saved to: $samplesPath"
Write-Host 'Press Ctrl+C to stop at any time. Then run New-NroHtmlReport.ps1 to see the time-of-day chart.'
Write-Host ''

while ((Get-Date) -lt $end) {
  Invoke-MonitorSample
  $next = (Get-Date).AddMinutes($IntervalMinutes)
  if ($next -gt $end) { break }
  while ((Get-Date) -lt $next) { Start-Sleep -Seconds 10 }
}
Write-Host ''
Write-Host 'Monitoring finished. Run New-NroHtmlReport.ps1 (menu option 14) to see the results.'

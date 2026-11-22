param(
  # Fewer pings per target: about 2-3 minutes instead of 4-6. Less precise.
  [switch]$Quick,
  # Skip the WARP question (for unattended runs).
  [switch]$SkipWarp,
  # Don't open the HTML report at the end.
  [switch]$NoOpen
)

. "$PSScriptRoot\NetRouteCommon.ps1"

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$pings = if ($Quick) { 15 } else { 30 }
$routePings = if ($Quick) { 20 } else { 40 }
$dnsAttempts = if ($Quick) { 4 } else { 7 }

$preset = Get-NroSelectedPreset
$profileText = if ($preset) { "$($preset.Game) - $($preset.Region)" } else { 'default targets (Valorant EU + general services)' }

Write-Host ''
Write-Host '======================================================'
Write-Host ' NetRouteOptimizer - Diagnose'
Write-Host '======================================================'
Write-Host "Testing: $profileText"
Write-Host '(Different game? Press Ctrl+C now and use menu option 12.)'
Write-Host ''
Write-Host 'This only measures. Nothing on your PC is changed.'
Write-Host 'For honest numbers: pause downloads, streams and game updates while it runs.'
Write-Host ''

$warpAnswer = 'n'
if (-not $SkipWarp) {
  $warpAnswer = Read-Host 'Do you have Cloudflare WARP (1.1.1.1 app) installed and want to compare it too? (y/N)'
}
$testWarp = ($warpAnswer -match '^[Yy]')

$steps = @(
  @{ Name = 'Local network and service ping'; Script = 'Run-BaselineTest.ps1'; Args = @{ PingCount = $pings } },
  @{ Name = 'DNS speed'; Script = 'Run-DnsBenchmark.ps1'; Args = @{ Attempts = $dnsAttempts } },
  @{ Name = 'Routes to each service'; Script = 'Run-RouteBenchmark.ps1'; Args = @{ PingCount = $routePings; ResolveAttempts = 6; TraceMaxHops = 15 } }
)
if ($testWarp) {
  $steps += @{ Name = 'Normal vs WARP (you will switch WARP on and off when asked)'; Script = 'Run-WarpComparison.ps1'; Args = @{ PingCount = $pings; DnsAttempts = 4 } }
}

$started = Get-Date
$n = 1
foreach ($step in $steps) {
  Write-Host ''
  Write-Host "[$n/$($steps.Count)] $($step.Name)..."
  $scriptPath = Join-Path $PSScriptRoot $step.Script
  $stepArgs = $step.Args
  try {
    & $scriptPath @stepArgs | Out-Null
  } catch {
    Write-Host "  Step failed: $($_.Exception.Message)"
    Write-Host '  Continuing with the remaining steps.'
  }
  $n++
}

Write-Host ''
Write-Host 'Building the report...'
& (Join-Path $PSScriptRoot 'Generate-Report.ps1') -MaxAgeHours 12 | Out-Null
$htmlArgs = @{}
if (-not $NoOpen) { $htmlArgs.Open = $true }
& (Join-Path $PSScriptRoot 'New-NroHtmlReport.ps1') @htmlArgs | Out-Null

$decisionPath = Join-Path $script:NroResultsRoot 'LATEST_DECISION.json'
if (-not (Test-Path -LiteralPath $decisionPath)) {
  Write-Host 'The report could not be generated. Check the results folder for errors.'
  exit 1
}
$decision = Get-Content -LiteralPath $decisionPath -Raw -Encoding UTF8 | ConvertFrom-Json
$elapsed = (Get-Date) - $started

Write-Host ''
Write-Host '======================================================'
Write-Host " RESULT: $($decision.FinalAnswer)"
Write-Host '======================================================'
foreach ($line in (Get-NroPlainSummary -Decision $decision)) {
  Write-Host " - $line"
}
Write-Host ''
Write-Host "Why: $($decision.FinalReason)"
Write-Host ''
Write-Host "Done in $([int]$elapsed.TotalMinutes) min $($elapsed.Seconds) s."
Write-Host "Full report:      $(Join-Path $script:NroResultsRoot 'LATEST_REPORT.html')"
Write-Host "Share-safe copy:  $(Join-Path $script:NroResultsRoot 'LATEST_REPORT_share.html')  (IP addresses hidden - post this one)"
if ($decision.RoutingBottleneck) {
  Write-Host ''
  Write-Host 'Tip: lag that only appears in the evening is common with route problems.'
  Write-Host 'Run the time-of-day monitor (menu option 13) for a day to prove it.'
}

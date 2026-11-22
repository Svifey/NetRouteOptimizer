param()

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$projectRoot = $PSScriptRoot
. (Join-Path $projectRoot 'NetRouteCommon.ps1')

function Invoke-NroMenuScript {
  param([Parameter(Mandatory=$true)][string]$ScriptPath)
  if (-not (Test-Path -LiteralPath $ScriptPath)) {
    Write-Host "Missing script: $ScriptPath"
    return
  }
  & $ScriptPath
}

function Export-NroLatestResultsZip {
  $resultsRoot = Join-Path $projectRoot 'results'
  if (-not (Test-Path -LiteralPath $resultsRoot)) {
    Write-Host 'No results folder exists yet.'
    return
  }

  $latestRuns = @(Get-ChildItem -LiteralPath $resultsRoot -Directory -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 8)

  if ($latestRuns.Count -eq 0) {
    Write-Host 'No timestamped result folders found yet.'
    return
  }

  $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
  $zipPath = Join-Path $projectRoot "NetRouteOptimizer_results_$stamp.zip"
  Compress-Archive -LiteralPath $latestRuns.FullName -DestinationPath $zipPath -Force
  Write-Host "Exported latest result folders to: $zipPath"
  Write-Host 'Note: this zip contains your IP addresses and traceroutes. To share results publicly, use results\LATEST_REPORT_share.html instead.'
}

:menu while ($true) {
  $presetText = 'default targets'
  try {
    $preset = Get-NroSelectedPreset
    if ($preset) { $presetText = "$($preset.Game) - $($preset.Region)" }
  } catch {}
  Write-Host ''
  Write-Host "NetRouteOptimizer v$script:NroVersion   [testing: $presetText]"
  Write-Host ''
  Write-Host ' D. Diagnose - run everything and get one answer (recommended, ~5 min)'
  Write-Host ''
  Write-Host ' Individual tests (measure only)'
  Write-Host '  1. Normal baseline           4. Compare WARP on/off'
  Write-Host '  2. DNS benchmark             5. Compare WireGuard on/off'
  Write-Host '  3. Route benchmark           8. No-tunnel ping audit (bufferbloat, background apps)'
  Write-Host ''
  Write-Host ' Results'
  Write-Host '  6. Generate report          14. HTML report with charts (+ share-safe copy)'
  Write-Host '  7. Export results zip       13. Time-of-day monitor (runs for hours)'
  Write-Host ''
  Write-Host ' Settings and fixes'
  Write-Host ' 12. Choose game and region'
  Write-Host '  9. Apply safe fixes (each one asks YES; DNS and adapter changes are recorded)'
  Write-Host ' 11. Undo changes made by NetRouteOptimizer'
  Write-Host ' 10. Open no-tunnel ping guide'
  Write-Host ''
  Write-Host '  0. Exit'
  Write-Host ''
  $choice = Read-Host 'Choose an option'

  switch ($choice) {
    '1' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Run-BaselineTest.ps1') }
    '2' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Run-DnsBenchmark.ps1') }
    '3' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Run-RouteBenchmark.ps1') }
    '4' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Run-WarpComparison.ps1') }
    '5' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'optional-wireguard-vps\Test-NormalVsWireGuard.ps1') }
    '6' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Generate-Report.ps1') }
    '7' { Export-NroLatestResultsZip }
    '8' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Run-NoTunnelPingAudit.ps1') }
    '9' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Apply-SafeNoTunnelFixes.ps1') }
    '10' {
      $guidePath = Join-Path $projectRoot 'docs\NO_TUNNEL_PING_GUIDE.md'
      if (Test-Path -LiteralPath $guidePath) {
        Invoke-Item -LiteralPath $guidePath
      } else {
        Write-Host "Missing guide: $guidePath"
      }
    }
    '11' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Undo-NetRouteChanges.ps1') }
    '12' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Set-NroGamePreset.ps1') }
    '13' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Start-NroMonitor.ps1') }
    '14' { & (Join-Path $projectRoot 'New-NroHtmlReport.ps1') -Open }
    { $_ -in @('d', 'D') } { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Run-Diagnose.ps1') }
    '0' { break menu }
    default { Write-Host 'Unknown option.' }
  }
}

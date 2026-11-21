param()

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$projectRoot = $PSScriptRoot
. "$PSScriptRoot\NetRouteCommon.ps1"

function Invoke-NroMenuScript {
  param(
    [Parameter(Mandatory=$true)][string]$ScriptPath,
    [hashtable]$Parameters = @{}
  )
  if (-not (Test-Path -LiteralPath $ScriptPath)) {
    Write-Host "Missing script: $ScriptPath"
    return
  }
  & $ScriptPath @Parameters
}

function Invoke-NroPresetMenuScript {
  param([Parameter(Mandatory=$true)][string]$ScriptPath)
  $preset = Read-NroGamePreset
  Invoke-NroMenuScript -ScriptPath $ScriptPath -Parameters @{ Preset = $preset }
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
}

while ($true) {
  Write-Host ''
  Write-Host 'NetRouteOptimizer'
  Write-Host '1. Run normal baseline'
  Write-Host '2. Run DNS benchmark'
  Write-Host '3. Run route benchmark'
  Write-Host '4. Compare WARP on/off'
  Write-Host '5. Compare WireGuard on/off'
  Write-Host '6. Generate report'
  Write-Host '7. Export latest results zip'
  Write-Host '8. Run no-tunnel ping audit'
  Write-Host '9. Apply safe no-tunnel fixes'
  Write-Host '10. Open no-tunnel ping guide'
  Write-Host '11. Undo latest network changes'
  Write-Host '0. Exit'
  Write-Host ''
  Write-Host 'Read-only by default. Options 9 and 11 can change settings only after you type YES; use option 11 to restore saved adapter/DNS state.'
  $choice = Read-Host 'Choose an option'

  switch ($choice) {
    '1' { Invoke-NroPresetMenuScript -ScriptPath (Join-Path $projectRoot 'Run-BaselineTest.ps1') }
    '2' { Invoke-NroPresetMenuScript -ScriptPath (Join-Path $projectRoot 'Run-DnsBenchmark.ps1') }
    '3' { Invoke-NroPresetMenuScript -ScriptPath (Join-Path $projectRoot 'Run-RouteBenchmark.ps1') }
    '4' { Invoke-NroPresetMenuScript -ScriptPath (Join-Path $projectRoot 'Run-WarpComparison.ps1') }
    '5' { Invoke-NroPresetMenuScript -ScriptPath (Join-Path $projectRoot 'optional-wireguard-vps\Test-NormalVsWireGuard.ps1') }
    '6' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Generate-Report.ps1') }
    '7' { Export-NroLatestResultsZip }
    '8' { Invoke-NroPresetMenuScript -ScriptPath (Join-Path $projectRoot 'Run-NoTunnelPingAudit.ps1') }
    '9' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Apply-SafeNoTunnelFixes.ps1') }
    '11' { Invoke-NroMenuScript -ScriptPath (Join-Path $projectRoot 'Undo-NetRouteChanges.ps1') }
    '10' {
      $guidePath = Join-Path $projectRoot 'docs\NO_TUNNEL_PING_GUIDE.md'
      if (Test-Path -LiteralPath $guidePath) {
        Invoke-Item -LiteralPath $guidePath
      } else {
        Write-Host "Missing guide: $guidePath"
      }
    }
    '0' { break }
    default { Write-Host 'Unknown option.' }
  }
}

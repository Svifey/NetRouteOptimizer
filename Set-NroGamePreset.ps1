param(
  # Preset id to select without the menu, e.g. -PresetId fortnite-eu. Use 'none' for the defaults.
  [string]$PresetId
)

. "$PSScriptRoot\NetRouteCommon.ps1"

$presets = @(Get-NroPresets)
if ($presets.Count -eq 0) {
  Write-Host 'No presets found in config\presets.json.'
  exit 1
}

if ($PresetId) {
  if ($PresetId -eq 'none') {
    Set-NroSelectedPresetId -PresetId ''
    Write-Host 'Preset cleared. Using the default targets from config\targets.json.'
    exit 0
  }
  $match = $presets | Where-Object { $_.Id -eq $PresetId } | Select-Object -First 1
  if (-not $match) {
    Write-Host "Unknown preset '$PresetId'. Available: $(($presets.Id) -join ', ')"
    exit 1
  }
  Set-NroSelectedPresetId -PresetId $match.Id
  Write-Host "Selected: $($match.Game) - $($match.Region)"
  exit 0
}

$current = Get-NroSelectedPreset
Write-Host ''
Write-Host 'Choose the game and region you play on'
Write-Host ''
if ($current) { Write-Host "Current: $($current.Game) - $($current.Region)" } else { Write-Host 'Current: default targets (Valorant EU + general services)' }
Write-Host ''
$i = 1
foreach ($p in $presets) {
  Write-Host ("{0,3}. {1} - {2}" -f $i, $p.Game, $p.Region)
  $i++
}
Write-Host '  0. Use default targets (no preset)'
Write-Host ''
Write-Host "Your game isn't listed? Add its servers to config\targets.local.json (see README)."
$choice = Read-Host 'Choose a number, or press Enter to keep the current choice'
if ([string]::IsNullOrWhiteSpace($choice)) { exit 0 }
$n = -1
if (-not [int]::TryParse($choice, [ref]$n) -or $n -lt 0 -or $n -gt $presets.Count) {
  Write-Host 'Invalid choice. Nothing changed.'
  exit 1
}
if ($n -eq 0) {
  Set-NroSelectedPresetId -PresetId ''
  Write-Host 'Using default targets.'
  exit 0
}
$selected = $presets[$n - 1]
Set-NroSelectedPresetId -PresetId $selected.Id
Write-Host ''
Write-Host "Selected: $($selected.Game) - $($selected.Region)"
Write-Host "Targets: $((@($selected.Targets) | ForEach-Object { $_.Target }) -join ', ')"
Write-Host "Source: $($selected.Source)"
Write-Host 'Run the benchmarks again to test these servers.'

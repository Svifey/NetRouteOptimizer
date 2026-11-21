param(
  [string]$SnapshotPath = ''
)

. "$PSScriptRoot\NetRouteCommon.ps1"

$ErrorActionPreference = 'Stop'
$resultsRoot = Join-Path $PSScriptRoot 'results'

if ([string]::IsNullOrWhiteSpace($SnapshotPath)) {
  $Snapshot = Get-ChildItem -LiteralPath $resultsRoot -Filter 'network_changes_before.json' -File -Recurse -ErrorAction SilentlyContinue |
    Where-Object { -not (Test-Path -LiteralPath (Join-Path $_.DirectoryName 'network_changes_undone.txt')) } |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 1
  if (-not $Snapshot) {
    Write-Host 'No unapplied network-change snapshots were found under results\.'
    exit 1
  }
  $SnapshotPath = $Snapshot.FullName
}

if ((Split-Path -Leaf $SnapshotPath) -ne 'network_changes_before.json' -or -not (Test-Path -LiteralPath $SnapshotPath -PathType Leaf)) {
  Write-Host 'SnapshotPath must point to an existing network_changes_before.json file.'
  exit 1
}

$records = @(Get-Content -LiteralPath $SnapshotPath -Raw | ConvertFrom-Json)
if ($records.Count -eq 0) {
  Write-Host "The snapshot is empty: $SnapshotPath"
  exit 1
}

Write-Host 'This will restore the saved adapter DNS and adapter settings from:'
Write-Host $SnapshotPath
Write-Host 'Network adapters may briefly disconnect while settings are restored.'
$answer = Read-Host 'Type YES to restore these saved settings'
if ($answer -ne 'YES') {
  Write-Host 'Cancelled.'
  exit 0
}

function Get-NroSnapshotAdapter {
  param([Parameter(Mandatory=$true)]$SavedAdapter)
  $adapters = @(Get-NetAdapter -ErrorAction Stop)
  if (-not [string]::IsNullOrWhiteSpace([string]$SavedAdapter.InterfaceGuid)) {
    $savedGuid = ([string]$SavedAdapter.InterfaceGuid).Trim('{}').ToLowerInvariant()
    $match = $adapters | Where-Object {
      $_.InterfaceGuid -and ([guid]$_.InterfaceGuid).ToString('N').ToLowerInvariant() -eq $savedGuid.Replace('-', '')
    } | Select-Object -First 1
    if ($match) { return $match }
  }
  if (-not [string]::IsNullOrWhiteSpace([string]$SavedAdapter.Name)) {
    return ($adapters | Where-Object Name -eq $SavedAdapter.Name | Select-Object -First 1)
  }
  return $null
}

$errors = New-Object System.Collections.Generic.List[string]
for ($i = $records.Count - 1; $i -ge 0; $i--) {
  $record = $records[$i]
  try {
    $adapter = Get-NroSnapshotAdapter -SavedAdapter $record.Adapter
    if (-not $adapter) { throw "Could not find saved adapter '$($record.Adapter.Name)' ($($record.Adapter.Description))." }

    switch ([string]$record.Type) {
      'DnsServerAddresses' {
        Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ResetServerAddresses -ErrorAction Stop
        $servers = @($record.PreviousServerAddresses | ForEach-Object { [string]$_ } | Where-Object { $_ })
        if ($servers.Count -gt 0) {
          Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $servers -ErrorAction Stop
          Write-Host "Restored saved static DNS servers on $($adapter.Name): $($servers -join ', ')"
        } else {
          Write-Host "Restored automatic DNS on $($adapter.Name)."
        }
      }
      'AdapterPowerManagement' {
        $setCommand = Get-Command Set-NetAdapterPowerManagement -ErrorAction Stop
        $setParams = @{ Name = $adapter.Name; ErrorAction = 'Stop' }
        foreach ($property in $record.PreviousValues.PSObject.Properties) {
          if ($setCommand.Parameters.ContainsKey($property.Name)) { $setParams[$property.Name] = $property.Value }
        }
        if ($setParams.Count -le 2) { throw 'The snapshot has no power-management settings supported by this Windows version.' }
        Set-NetAdapterPowerManagement @setParams
        Write-Host "Restored saved power-management settings on $($adapter.Name)."
      }
      'AdvancedAdapterProperties' {
        foreach ($property in @($record.Properties)) {
          if ([string]::IsNullOrWhiteSpace([string]$property.DisplayName)) { continue }
          Set-NetAdapterAdvancedProperty -Name $adapter.Name -DisplayName ([string]$property.DisplayName) -DisplayValue ([string]$property.DisplayValue) -NoRestart -ErrorAction Stop
          Write-Host "Restored '$($property.DisplayName)' on $($adapter.Name)."
        }
      }
      default { throw "Unknown snapshot record type '$($record.Type)'." }
    }
  } catch {
    $errors.Add("$($record.Type): $($_.Exception.Message)") | Out-Null
  }
}

if ($errors.Count -gt 0) {
  Write-Host ''
  Write-Host 'Some settings could not be restored. The snapshot remains available so you can retry:'
  $errors | ForEach-Object { Write-Host "- $_" }
  exit 1
}

$undoMarker = Join-Path (Split-Path -Parent $SnapshotPath) 'network_changes_undone.txt'
"Restored from $SnapshotPath at $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')" |
  Out-File -LiteralPath $undoMarker -Encoding UTF8
Write-Host ''
Write-Host 'Restore complete.'

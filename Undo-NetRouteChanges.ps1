param(
  # Undo every applied change without the menu (still asks for YES once).
  [switch]$All
)

. "$PSScriptRoot\NetRouteCommon.ps1"

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

function Undo-NroChange {
  param([Parameter(Mandatory=$true)]$Record)

  $before = $Record.Before
  try {
    switch ($Record.Type) {
      'DnsServers' {
        $servers = @($before.ServerAddresses | Where-Object { $_ })
        if ($servers.Count -eq 0) {
          Set-DnsClientServerAddress -InterfaceAlias $Record.AdapterName -ResetServerAddresses -ErrorAction Stop
          Write-Host "  DNS on '$($Record.AdapterName)' reset to automatic (DHCP)."
        } else {
          Write-Host "  Previous DNS servers: $($servers -join ', ')"
          Write-Host '  If those came from your router automatically (DHCP), choose A to go back to automatic instead.'
          $mode = Read-Host '  Restore [E]xact previous servers or [A]utomatic/DHCP? (E/A)'
          if ($mode -match '^[Aa]') {
            Set-DnsClientServerAddress -InterfaceAlias $Record.AdapterName -ResetServerAddresses -ErrorAction Stop
            Write-Host "  DNS on '$($Record.AdapterName)' reset to automatic (DHCP)."
          } else {
            Set-DnsClientServerAddress -InterfaceAlias $Record.AdapterName -ServerAddresses $servers -ErrorAction Stop
            Write-Host "  DNS on '$($Record.AdapterName)' restored to $($servers -join ', ')."
          }
        }
      }
      'AdapterPowerManagement' {
        $value = [string]$before.AllowComputerToTurnOffDevice
        Set-NetAdapterPowerManagement -Name $Record.AdapterName -AllowComputerToTurnOffDevice $value -ErrorAction Stop
        Write-Host "  AllowComputerToTurnOffDevice on '$($Record.AdapterName)' restored to $value."
      }
      'AdapterAdvancedProperty' {
        Set-NetAdapterAdvancedProperty -Name $Record.AdapterName -DisplayName $before.DisplayName -DisplayValue $before.DisplayValue -NoRestart -ErrorAction Stop
        Write-Host "  '$($before.DisplayName)' on '$($Record.AdapterName)' restored to $($before.DisplayValue)."
      }
      default {
        Write-Host "  Unknown change type '$($Record.Type)'. Skipped."
        return $false
      }
    }
    Set-NroChangeRecordStatus -Path $Record.Path -Status 'Undone'
    return $true
  } catch {
    Write-Host "  Undo failed: $($_.Exception.Message)"
    Set-NroChangeRecordStatus -Path $Record.Path -Status 'UndoFailed'
    return $false
  }
}

$records = @(Get-NroChangeRecords)
$undoable = @($records | Where-Object { $_.Status -in @('Applied', 'UndoFailed') })

Write-Host ''
Write-Host 'NetRouteOptimizer - undo changes'
Write-Host ''

if ($records.Count -eq 0) {
  Write-Host 'No changes have been recorded. NetRouteOptimizer has not changed any settings on this PC.'
  exit 0
}

$i = 1
foreach ($r in $records) {
  $marker = if ($r.Status -in @('Applied', 'UndoFailed')) { "[$i]" } else { '   ' }
  Write-Host ("{0} {1}  {2,-11} {3}" -f $marker, $r.CreatedAt, $r.Status, $r.Description)
  if ($r.Status -in @('Applied', 'UndoFailed')) { $i++ }
}
Write-Host ''

if ($undoable.Count -eq 0) {
  Write-Host 'Nothing to undo. Every recorded change is already undone, cancelled, or failed before applying.'
  exit 0
}

if (-not (Test-NroIsAdmin)) {
  Write-Host 'Undoing network settings needs an elevated PowerShell (Run as administrator).'
  Write-Host 'Right-click PowerShell, choose "Run as administrator", and run this script again.'
  exit 1
}

if ($All) {
  $selection = $undoable
} else {
  $choice = Read-Host 'Enter a number to undo one change, A to undo all (newest first), or press Enter to cancel'
  if ([string]::IsNullOrWhiteSpace($choice)) { Write-Host 'Cancelled.'; exit 0 }
  if ($choice -match '^[Aa]$') {
    $selection = $undoable
  } else {
    $n = 0
    if (-not [int]::TryParse($choice, [ref]$n) -or $n -lt 1 -or $n -gt $undoable.Count) {
      Write-Host 'Invalid choice. Nothing was changed.'
      exit 1
    }
    $selection = @($undoable[$n - 1])
  }
}

Write-Host ''
foreach ($r in $selection) { Write-Host " - $($r.Description)" }
$confirm = Read-Host "Undo the $(@($selection).Count) change(s) above? Type YES to continue"
if ($confirm -ne 'YES') { Write-Host 'Cancelled.'; exit 0 }

$ok = 0
foreach ($r in $selection) {
  Write-Host ''
  Write-Host "Undoing: $($r.Description)"
  if (Undo-NroChange -Record $r) { $ok++ }
}
Write-Host ''
Write-Host "Undone: $ok of $(@($selection).Count)."
if ($selection | Where-Object { $_.Type -like 'Adapter*' }) {
  Write-Host 'Adapter changes may need the adapter to reconnect (a few seconds) or a restart to fully apply.'
}

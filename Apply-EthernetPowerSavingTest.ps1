param()

. "$PSScriptRoot\NetRouteCommon.ps1"

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

if (-not (Test-NroIsAdmin)) {
  Write-Host 'This script must be run from an elevated PowerShell window.'
  Write-Host 'It changes only Green Ethernet and Power Saving Mode on the active adapter.'
  Write-Host 'Both values are recorded first and can be restored with Undo-NetRouteChanges.ps1.'
  exit 1
}

$runRoot = New-NroRunDirectory -Prefix 'ethernet_power_saving_test'
$route = Get-NroDefaultRoute
if (-not $route) {
  Write-Host 'Could not detect default route.'
  exit 1
}

$adapter = Get-NetAdapter -InterfaceIndex $route.InterfaceIndex -ErrorAction Stop
$before = Get-NetAdapterAdvancedProperty -Name $adapter.Name -ErrorAction SilentlyContinue
$before | Export-Csv -LiteralPath (Join-Path $runRoot 'advanced_properties_before.csv') -NoTypeInformation -Encoding UTF8

@(
  '# Ethernet Power Saving Restore Note',
  '',
  "Captured: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')",
  "Adapter: $($adapter.Name)",
  "Description: $($adapter.InterfaceDescription)",
  '',
  'Only these settings are targeted:',
  '- Green Ethernet -> Disabled',
  '- Power Saving Mode -> Disabled',
  '',
  'Original matching values:'
) | Out-File -LiteralPath (Join-Path $runRoot 'RESTORE_NOTE.md') -Encoding UTF8

$before |
  Where-Object { $_.DisplayName -match 'Green Ethernet|Power Saving Mode|Energy Efficient|EEE' } |
  Select-Object DisplayName, DisplayValue, RegistryKeyword |
  Format-Table -AutoSize |
  Out-String -Width 220 |
  Out-File -LiteralPath (Join-Path $runRoot 'RESTORE_NOTE.md') -Append -Encoding UTF8

Write-Host "Adapter: $($adapter.Name) - $($adapter.InterfaceDescription)"
Write-Host 'About to disable only Green Ethernet and Power Saving Mode.'
Write-Host 'This may briefly reset the adapter.'
$answer = Read-Host 'Type YES to continue'
if ($answer -ne 'YES') {
  Write-Host 'Cancelled.'
  exit 0
}

$results = New-Object System.Collections.Generic.List[object]
foreach ($setting in @('Green Ethernet', 'Power Saving Mode')) {
  $prop = Get-NetAdapterAdvancedProperty -Name $adapter.Name -DisplayName $setting -ErrorAction SilentlyContinue
  if (-not $prop) {
    $results.Add([pscustomobject]@{ Setting = $setting; Before = ''; After = ''; Result = 'Not found'; Error = '' }) | Out-Null
    continue
  }

  if ([string]$prop.DisplayValue -eq 'Disabled') {
    $results.Add([pscustomobject]@{ Setting = $setting; Before = 'Disabled'; After = 'Disabled'; Result = 'Already disabled'; Error = '' }) | Out-Null
    continue
  }

  $recordPath = New-NroChangeRecord -Type 'AdapterAdvancedProperty' -AdapterName $adapter.Name `
    -Description "Set '$setting' to Disabled on $($adapter.Name)" `
    -Before ([ordered]@{ DisplayName = $setting; DisplayValue = [string]$prop.DisplayValue })
  try {
    Set-NetAdapterAdvancedProperty -Name $adapter.Name -DisplayName $setting -DisplayValue 'Disabled' -NoRestart -ErrorAction Stop
    $after = Get-NetAdapterAdvancedProperty -Name $adapter.Name -DisplayName $setting -ErrorAction SilentlyContinue
    Set-NroChangeRecordStatus -Path $recordPath -Status 'Applied' -After ([ordered]@{ DisplayName = $setting; DisplayValue = 'Disabled' })
    $results.Add([pscustomobject]@{
      Setting = $setting
      Before = $prop.DisplayValue
      After = if ($after) { $after.DisplayValue } else { '' }
      Result = 'Changed'
      Error = ''
    }) | Out-Null
  } catch {
    Set-NroChangeRecordStatus -Path $recordPath -Status 'Failed'
    $results.Add([pscustomobject]@{
      Setting = $setting
      Before = $prop.DisplayValue
      After = $prop.DisplayValue
      Result = 'Failed'
      Error = $_.Exception.Message
    }) | Out-Null
  }
}

$afterAll = Get-NetAdapterAdvancedProperty -Name $adapter.Name -ErrorAction SilentlyContinue
$afterAll | Export-Csv -LiteralPath (Join-Path $runRoot 'advanced_properties_after.csv') -NoTypeInformation -Encoding UTF8
$results | Export-Csv -LiteralPath (Join-Path $runRoot 'change_results.csv') -NoTypeInformation -Encoding UTF8

Write-Host ''
$results | Format-Table -AutoSize
Write-Host ''
Write-Host "Saved logs: $runRoot"
Write-Host 'Now retest with: .\Run-NoTunnelPingAudit.ps1'
Write-Host 'To revert: .\Undo-NetRouteChanges.ps1'

param()

. "$PSScriptRoot\NetRouteCommon.ps1"

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$runRoot = New-NroRunDirectory -Prefix 'no_tunnel_safe_fixes'
$logRoot = Join-Path $runRoot 'logs'
Start-Transcript -Path (Join-Path $logRoot 'transcript.txt') -Force | Out-Null

function Confirm-NroFix {
  param([Parameter(Mandatory=$true)][string]$Message)
  Write-Host ''
  Write-Host $Message
  $answer = Read-Host 'Type YES to continue'
  return ($answer -eq 'YES')
}

function Get-LatestNroRun {
  param([string]$Prefix)
  Get-ChildItem -LiteralPath $script:NroResultsRoot -Directory -Filter "$Prefix`_*" -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 1
}

function Import-NroCsvIfExists {
  param([string]$Path)
  if (Test-Path -LiteralPath $Path) { Import-Csv -LiteralPath $Path } else { @() }
}

function Show-NoTunnelNetworkProcesses {
  $tcp = @(Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue)
  $rows = foreach ($group in ($tcp | Where-Object { $_.OwningProcess -gt 0 } | Group-Object OwningProcess)) {
    $procId = [int]$group.Name
    $process = $null
    try { $process = Get-Process -Id $procId -ErrorAction Stop } catch {}
    [pscustomobject]@{
      ProcessName = if ($process) { $process.ProcessName } else { "PID_$procId" }
      PID = $procId
      Connections = $group.Count
      Caution = if ($process -and $process.ProcessName -match 'OneDrive|steam|EpicGamesLauncher|EpicWebHelper|EADesktop|EABackgroundService|RiotClient|Discord|chrome|msedge|firefox|brave|qbittorrent|utorrent|bittorrent|transmission|deluge') { 'Gaming-session candidate to close/pause if active.' } else { '' }
    }
  }
  $rows | Sort-Object Connections -Descending | Select-Object -First 30
}

function Invoke-NoTunnelFlushDns {
  if (Confirm-NroFix 'Flush DNS cache now? This is safe and temporary. It does not change DNS servers.') {
    Clear-DnsClientCache
    'DNS cache flushed.' | Tee-Object -FilePath (Join-Path $runRoot 'flush_dns.txt')
  }
}

function Invoke-NoTunnelReleaseRenew {
  if (Confirm-NroFix 'Release and renew IP now? This can briefly disconnect internet. It does not change DNS, routes, registry, firewall, or adapter settings.') {
    ipconfig.exe /release | Tee-Object -FilePath (Join-Path $runRoot 'ip_release.txt')
    ipconfig.exe /renew | Tee-Object -FilePath (Join-Path $runRoot 'ip_renew.txt')
  }
}

function Invoke-NoTunnelClearDeliveryOptimization {
  if (Confirm-NroFix 'Clear Delivery Optimization cache now? This uses the Windows Delivery Optimization cmdlet when available. It does not delete personal files.') {
    if (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) {
      Delete-DeliveryOptimizationCache -Force | Tee-Object -FilePath (Join-Path $runRoot 'delivery_optimization_cache_clear.txt')
    } else {
      'Delete-DeliveryOptimizationCache is not available on this Windows install. No manual ProgramData deletion was attempted.' |
        Tee-Object -FilePath (Join-Path $runRoot 'delivery_optimization_cache_clear.txt')
    }
  }
}

function Invoke-NoTunnelStopDeliveryOptimization {
  Write-Host ''
  Write-Host 'Current Delivery Optimization status, if available:'
  try { Get-DeliveryOptimizationStatus | Format-Table -AutoSize } catch { Write-Host 'Delivery Optimization status unavailable.' }
  if (Confirm-NroFix 'Stop the Delivery Optimization service for this session? This does not disable it permanently, but it may interrupt Windows Store/Update downloads.') {
    Stop-Service -Name DoSvc -ErrorAction Continue
    'Requested Stop-Service DoSvc. The service was not disabled.' | Tee-Object -FilePath (Join-Path $runRoot 'stop_delivery_optimization.txt')
  }
}

function Invoke-NoTunnelCloseBackgroundApps {
  $rows = @(Show-NoTunnelNetworkProcesses)
  Save-NroTable -Data $rows -CsvPath (Join-Path $runRoot 'network_processes_before_close.csv') -TextPath (Join-Path $runRoot 'network_processes_before_close.txt')
  $rows | Format-Table ProcessName, PID, Connections, Caution -AutoSize
  Write-Host ''
  Write-Host 'Protected processes will be skipped: Windows service hosts, Defender/Bitdefender, anti-cheat (Riot Vanguard), audio stack, shell, and core system processes.'
  $pidText = Read-Host 'Enter comma-separated PIDs to close, or press Enter to cancel'
  if ([string]::IsNullOrWhiteSpace($pidText)) { return }
  $protectedNames = '^(system|idle|registry|smss|csrss|wininit|services|lsass|svchost|explorer|audiodg|vgc|vgtray|MsMpEng|bdservicehost|RtkAudUService64|voicemeeter|iCUE|lghub)$'
  foreach ($pidString in ($pidText -split ',')) {
    $procId = 0
    if (-not [int]::TryParse($procIdString.Trim(), [ref]$procId)) { continue }
    $process = $null
    try { $process = Get-Process -Id $procId -ErrorAction Stop } catch {}
    if (-not $process) {
      Write-Host "PID $procId not found."
      continue
    }
    if ($process.ProcessName -match $protectedNames) {
      Write-Host "Skipped protected process: $($process.ProcessName) ($procId)"
      continue
    }
    if (Confirm-NroFix "Close process $($process.ProcessName) ($procId)? Unsaved work in that app could be lost.") {
      Stop-Process -Id $procId -ErrorAction Continue
      "Closed $($process.ProcessName) ($procId)" | Out-File -LiteralPath (Join-Path $runRoot 'closed_processes.txt') -Encoding UTF8 -Append
    }
  }
}

function Invoke-NoTunnelDisableAdapterPowerSaving {
  $context = Get-NroNetworkContext
  $route = Get-NroDefaultRoute
  $adapter = $null
  if ($route) {
    try { $adapter = Get-NetAdapter -InterfaceIndex $route.InterfaceIndex -ErrorAction Stop } catch {}
  }
  if (-not $adapter) {
    Write-Host 'Could not detect active adapter.'
    return
  }

  $restorePath = Join-Path $runRoot 'adapter_power_saving_restore_note.txt'
  "Adapter: $($adapter.Name)" | Out-File -LiteralPath $restorePath -Encoding UTF8
  "Description: $($adapter.InterfaceDescription)" | Out-File -LiteralPath $restorePath -Encoding UTF8 -Append
  "Captured: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')" | Out-File -LiteralPath $restorePath -Encoding UTF8 -Append
  try {
    Get-NetAdapterPowerManagement -Name $adapter.Name | Format-List | Out-String -Width 220 |
      Out-File -LiteralPath $restorePath -Encoding UTF8 -Append
  } catch {
    'Get-NetAdapterPowerManagement was unavailable.' | Out-File -LiteralPath $restorePath -Encoding UTF8 -Append
  }

  $pm = $null
  try { $pm = Get-NetAdapterPowerManagement -Name $adapter.Name -ErrorAction Stop } catch {}
  if (-not $pm) {
    Write-Host 'Could not read the current power-management state, so this change cannot be recorded for undo. Skipping.'
    return
  }
  if ([string]$pm.AllowComputerToTurnOffDevice -eq 'Disabled') {
    Write-Host 'Adapter power saving is already disabled. Nothing to change.'
    return
  }

  if (Confirm-NroFix "Disable 'Allow the computer to turn off this device' for '$($adapter.Name)'? The current value is saved and can be restored with Undo-NetRouteChanges.ps1.") {
    if (-not (Test-NroIsAdmin)) {
      Write-Host 'This change needs an elevated PowerShell (Run as administrator). Nothing was changed.'
      return
    }
    $recordPath = New-NroChangeRecord -Type 'AdapterPowerManagement' -AdapterName $adapter.Name `
      -Description "Disable AllowComputerToTurnOffDevice on $($adapter.Name)" `
      -Before ([ordered]@{ AllowComputerToTurnOffDevice = [string]$pm.AllowComputerToTurnOffDevice })
    try {
      Set-NetAdapterPowerManagement -Name $adapter.Name -AllowComputerToTurnOffDevice Disabled -ErrorAction Stop
      Set-NroChangeRecordStatus -Path $recordPath -Status 'Applied' -After ([ordered]@{ AllowComputerToTurnOffDevice = 'Disabled' })
      Write-Host "Adapter power saving disabled. Undo record: $recordPath"
    } catch {
      Set-NroChangeRecordStatus -Path $recordPath -Status 'Failed'
      Write-Host "Change failed: $($_.Exception.Message)"
    }
  }
}

function Invoke-NoTunnelChangeDns {
  $latestDns = Get-LatestNroRun 'dns_benchmark'
  $summary = @()
  if ($latestDns) {
    $summary = @(Import-NroCsvIfExists (Join-Path $latestDns.FullName 'dns_benchmark_summary.csv'))
  }
  if ($summary.Count -gt 0) {
    Write-Host ''
    Write-Host "Latest DNS benchmark: $($latestDns.FullName)"
    $summary | Where-Object { $_.SuccessfulQueries -gt 0 } | Sort-Object {[double]$_.AvgMs} | Format-Table Provider, Server, AvgMs, MaxMs, FailedQueries -AutoSize
  } else {
    Write-Host 'No DNS benchmark summary found. Run option 2 from the main menu first if you want evidence-based DNS selection.'
  }

  $serverText = Read-Host 'Enter DNS servers to apply, comma-separated, or press Enter to cancel'
  if ([string]::IsNullOrWhiteSpace($serverText)) { return }
  $servers = @($serverText -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
  if ($servers.Count -eq 0) { return }

  $route = Get-NroDefaultRoute
  if (-not $route) {
    Write-Host 'Could not detect default route/interface.'
    return
  }

  $adapterName = ''
  try { $adapterName = (Get-NetAdapter -InterfaceIndex $route.InterfaceIndex -ErrorAction Stop).Name } catch {}
  if (-not $adapterName) {
    Write-Host 'Could not detect the active adapter name.'
    return
  }
  foreach ($server in $servers) {
    $parsed = $null
    if (-not [System.Net.IPAddress]::TryParse($server, [ref]$parsed)) {
      Write-Host "Not a valid IP address: $server. Nothing was changed."
      return
    }
  }
  $original = @(Get-DnsClientServerAddress -InterfaceAlias $adapterName -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ServerAddresses)

  if (Confirm-NroFix "Change DNS on '$adapterName' from [$($original -join ', ')] to [$($servers -join ', ')]? This stays until changed back; the current servers are saved and can be restored with Undo-NetRouteChanges.ps1.") {
    if (-not (Test-NroIsAdmin)) {
      Write-Host 'Changing DNS needs an elevated PowerShell (Run as administrator). Nothing was changed.'
      return
    }
    $recordPath = New-NroChangeRecord -Type 'DnsServers' -AdapterName $adapterName `
      -Description "Set IPv4 DNS on $adapterName to $($servers -join ', ')" `
      -Before ([ordered]@{ ServerAddresses = $original })
    try {
      Set-DnsClientServerAddress -InterfaceAlias $adapterName -ServerAddresses $servers -ErrorAction Stop
      Set-NroChangeRecordStatus -Path $recordPath -Status 'Applied' -After ([ordered]@{ ServerAddresses = $servers })
      Write-Host "DNS changed. Undo record: $recordPath"
    } catch {
      Set-NroChangeRecordStatus -Path $recordPath -Status 'Failed'
      Write-Host "DNS change failed: $($_.Exception.Message)"
    }
  }
}

function Invoke-NoTunnelCreateGamingChecklist {
  $checklistPath = Join-Path $script:NroProjectRoot 'GAMING_CHECKLIST.md'
  $lines = @(
    '# Gaming Network Checklist',
    '',
    'Before ranked games:',
    '',
    '- Pause Steam, Epic, EA App, Battle.net, Xbox app, and Riot Client downloads.',
    '- Pause OneDrive/Google Drive/Dropbox/MEGA sync if they are uploading or syncing.',
    '- Close torrent clients.',
    '- Stop browser downloads and heavy streaming tabs.',
    '- Avoid Discord screen share/upload while playing if ping is unstable.',
    '- Run `.\Run-NoTunnelPingAudit.ps1` if ping feels wrong before using tunnels.',
    '- If loaded ping spikes, fix router SQM/QoS instead of chasing Windows tweaks.',
    '- If local gateway is clean but game/CDN routes are bad, normal local fixes may not solve it.',
    '',
    'Do not:',
    '',
    '- Edit hosts file.',
    '- Disable IPv6.',
    '- Disable firewall or Defender.',
    '- Touch anti-cheat services (Vanguard, FACEIT, etc.).',
    '- Apply registry network tweaks.',
    '- Change MTU permanently without evidence.'
  )
  $lines -join [Environment]::NewLine | Out-File -LiteralPath $checklistPath -Encoding UTF8 -Width 220
  Write-Host "Created checklist: $checklistPath"
}

:menu while ($true) {
  Write-Host ''
  Write-Host 'Safe No-Tunnel Fixes'
  Write-Host '1. Flush DNS cache'
  Write-Host '2. Release/renew IP'
  Write-Host '3. Clear Delivery Optimization cache'
  Write-Host '4. Stop active Delivery Optimization downloads for this session'
  Write-Host '5. Show network-heavy apps and optionally close selected apps'
  Write-Host '6. Disable network adapter power saving'
  Write-Host '7. Change DNS after benchmark review'
  Write-Host '8. Create Gaming checklist file'
  Write-Host '0. Exit'
  Write-Host ''
  Write-Host 'Every option asks you to type YES first. Options 6 and 7 change settings; both are recorded and can be undone with Undo-NetRouteChanges.ps1.'
  Write-Host 'This menu never edits the hosts file, disables IPv6, changes MTU, disables firewall/Defender, touches anti-cheat, or installs tools.'
  $choice = Read-Host 'Choose an option'

  switch ($choice) {
    '1' { Invoke-NoTunnelFlushDns }
    '2' { Invoke-NoTunnelReleaseRenew }
    '3' { Invoke-NoTunnelClearDeliveryOptimization }
    '4' { Invoke-NoTunnelStopDeliveryOptimization }
    '5' { Invoke-NoTunnelCloseBackgroundApps }
    '6' { Invoke-NoTunnelDisableAdapterPowerSaving }
    '7' { Invoke-NoTunnelChangeDns }
    '8' { Invoke-NoTunnelCreateGamingChecklist }
    '0' { break menu }
    default { Write-Host 'Unknown option.' }
  }
}

Write-Host "Safe no-tunnel fixes log folder: $runRoot"
Stop-Transcript | Out-Null

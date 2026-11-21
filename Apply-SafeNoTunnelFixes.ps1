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
    $pid = [int]$group.Name
    $process = $null
    try { $process = Get-Process -Id $pid -ErrorAction Stop } catch {}
    [pscustomobject]@{
      ProcessName = if ($process) { $process.ProcessName } else { "PID_$pid" }
      PID = $pid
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
  Write-Host 'Protected processes will be skipped: Windows service hosts, Defender/Bitdefender, Riot Vanguard, audio stack, shell, and core system processes.'
  $pidText = Read-Host 'Enter comma-separated PIDs to close, or press Enter to cancel'
  if ([string]::IsNullOrWhiteSpace($pidText)) { return }
  $protectedNames = '^(system|idle|registry|smss|csrss|wininit|services|lsass|svchost|explorer|audiodg|vgc|vgtray|MsMpEng|bdservicehost|RtkAudUService64|voicemeeter|iCUE|lghub)$'
  foreach ($pidString in ($pidText -split ',')) {
    $pid = 0
    if (-not [int]::TryParse($pidString.Trim(), [ref]$pid)) { continue }
    $process = $null
    try { $process = Get-Process -Id $pid -ErrorAction Stop } catch {}
    if (-not $process) {
      Write-Host "PID $pid not found."
      continue
    }
    if ($process.ProcessName -match $protectedNames) {
      Write-Host "Skipped protected process: $($process.ProcessName) ($pid)"
      continue
    }
    if (Confirm-NroFix "Close process $($process.ProcessName) ($pid)? Unsaved work in that app could be lost.") {
      Stop-Process -Id $pid -ErrorAction Continue
      "Closed $($process.ProcessName) ($pid)" | Out-File -LiteralPath (Join-Path $runRoot 'closed_processes.txt') -Encoding UTF8 -Append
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

  $powerState = Get-NroPowerManagementSnapshot -Adapter $adapter
  if ($null -eq $powerState) {
    Write-Host 'Could not capture restorable adapter power-management state. No change was made.'
    return
  }

  if (Confirm-NroFix "Disable network adapter power saving for '$($adapter.Name)'? A machine-readable restore snapshot will be saved first.") {
    $restoreRecord = [ordered]@{
      Type = 'AdapterPowerManagement'
      CapturedAt = (Get-Date).ToString('o')
      Adapter = Get-NroAdapterIdentity -Adapter $adapter
      PreviousValues = $powerState
    }
    $restorePath = Save-NroRestoreRecord -RunRoot $runRoot -Record $restoreRecord
    if (Get-Command Disable-NetAdapterPowerManagement -ErrorAction SilentlyContinue) {
      Disable-NetAdapterPowerManagement -Name $adapter.Name -ErrorAction Continue
    } elseif (Get-Command Set-NetAdapterPowerManagement -ErrorAction SilentlyContinue) {
      Set-NetAdapterPowerManagement -Name $adapter.Name -AllowComputerToTurnOffDevice Disabled -ErrorAction Continue
    } else {
      Write-Host 'No NetAdapter power-management setter cmdlet is available. Use Device Manager manually if needed.'
    }
    "Attempted adapter power saving change for $($adapter.Name). Undo with: .\Undo-NetRouteChanges.ps1 -SnapshotPath '$restorePath'" |
      Tee-Object -FilePath (Join-Path $runRoot 'adapter_power_saving_change.txt')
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

  $restorePath = Join-Path $runRoot 'dns_restore_note.txt'
  $adapter = Get-NetAdapter -InterfaceIndex $route.InterfaceIndex -ErrorAction SilentlyContinue
  if (-not $adapter -or -not $adapter.InterfaceGuid) {
    Write-Host 'Could not identify the active adapter for a restorable DNS snapshot. No change was made.'
    return
  }
  $interfaceGuid = ([guid]$adapter.InterfaceGuid).ToString('B')
  $registryPath = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$interfaceGuid"
  $registryPathV6 = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$interfaceGuid"
  if (-not (Test-Path -LiteralPath $registryPath)) {
    Write-Host 'Could not read the adapter DNS configuration key. No change was made.'
    return
  }
  $staticNameServerV4 = ''
  $staticNameServerV6 = ''
  try { $staticNameServerV4 = [string](Get-ItemProperty -LiteralPath $registryPath -Name NameServer -ErrorAction SilentlyContinue).NameServer } catch {}
  if (Test-Path -LiteralPath $registryPathV6) {
    try { $staticNameServerV6 = [string](Get-ItemProperty -LiteralPath $registryPathV6 -Name NameServer -ErrorAction SilentlyContinue).NameServer } catch {}
  }
  $originalStaticServers = @()
  foreach ($nameServer in @($staticNameServerV4, $staticNameServerV6)) {
    $originalStaticServers += @([string]$nameServer -split '[,;\s]+' | Where-Object { $_ })
  }
  $usesAutomaticDns = ($originalStaticServers.Count -eq 0)
  $original = @(Get-DnsClientServerAddress -InterfaceIndex $route.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ServerAddresses)
  "InterfaceIndex: $($route.InterfaceIndex)" | Out-File -LiteralPath $restorePath -Encoding UTF8
  "Current IPv4 DNS: $($original -join ', ')" | Out-File -LiteralPath $restorePath -Encoding UTF8 -Append
  "Original mode: $(if ($usesAutomaticDns) { 'automatic (DHCP)' } else { 'static' })" | Out-File -LiteralPath $restorePath -Encoding UTF8 -Append
  'Restore command: .\Undo-NetRouteChanges.ps1' | Out-File -LiteralPath $restorePath -Encoding UTF8 -Append

  if (Confirm-NroFix "Change adapter DNS to $($servers -join ', ')? This is persistent until changed back. A restore snapshot will be saved first.") {
    $restoreRecord = [ordered]@{
      Type = 'DnsServerAddresses'
      CapturedAt = (Get-Date).ToString('o')
      Adapter = Get-NroAdapterIdentity -Adapter $adapter
      UsesAutomaticDns = $usesAutomaticDns
      PreviousServerAddresses = $originalStaticServers
    }
    $manifestPath = Save-NroRestoreRecord -RunRoot $runRoot -Record $restoreRecord
    Set-DnsClientServerAddress -InterfaceIndex $route.InterfaceIndex -ServerAddresses $servers -ErrorAction Continue
    "Set DNS to: $($servers -join ', '). Undo with: .\Undo-NetRouteChanges.ps1 -SnapshotPath '$manifestPath'" | Tee-Object -FilePath (Join-Path $runRoot 'dns_change.txt')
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
    '- If local gateway is clean but Riot/Cloudflare routes are bad, normal local fixes may not solve it.',
    '',
    'Do not:',
    '',
    '- Edit hosts file.',
    '- Disable IPv6.',
    '- Disable firewall or Defender.',
    '- Touch Riot Vanguard.',
    '- Apply registry network tweaks.',
    '- Change MTU permanently without evidence.'
  )
  $lines -join [Environment]::NewLine | Out-File -LiteralPath $checklistPath -Encoding UTF8 -Width 220
  Write-Host "Created checklist: $checklistPath"
}

while ($true) {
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
  Write-Host 'This menu will not edit hosts, disable IPv6, change MTU, touch registry, disable firewall/Defender, touch Vanguard, or install tools.'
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
    '0' { break }
    default { Write-Host 'Unknown option.' }
  }
}

Write-Host "Safe no-tunnel fixes log folder: $runRoot"
Stop-Transcript | Out-Null

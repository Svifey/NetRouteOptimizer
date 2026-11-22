param(
  [int]$PingCount = 30,
  [int]$LoadedPingCount = 30,
  [int]$DnsAttempts = 4
)

. "$PSScriptRoot\NetRouteCommon.ps1"

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

function ConvertTo-NroDoubleOrNull {
  param($Value)
  if ($null -eq $Value) { return $null }
  $text = [string]$Value
  if ([string]::IsNullOrWhiteSpace($text)) { return $null }
  $number = 0.0
  if ([double]::TryParse($text, [ref]$number)) { return $number }
  return $null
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

function Invoke-NoTunnelPingSet {
  param(
    [Parameter(Mandatory=$true)]$Targets,
    [Parameter(Mandatory=$true)][string]$Phase,
    [int]$Count
  )

  foreach ($target in $Targets) {
    $ping = Invoke-NroPingSummary -Target $target.Target -Count $Count
    [pscustomobject]@{
      Phase = $Phase
      ServiceGroup = $target.ServiceGroup
      Service = $target.Service
      Target = $ping.Target
      Sent = $ping.Sent
      Received = $ping.Received
      LossPercent = $ping.LossPercent
      MinMs = $ping.MinMs
      AvgMs = $ping.AvgMs
      MaxMs = $ping.MaxMs
      JitterMs = $ping.JitterMs
      Status = $ping.Status
    }
  }
}

function Get-NoTunnelBackgroundTraffic {
  $rows = New-Object System.Collections.Generic.List[object]
  $processCache = @{}
  $tcp = @(Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue)
  $udp = @(Get-NetUDPEndpoint -ErrorAction SilentlyContinue)
  $all = @()

  foreach ($item in $tcp) {
    $all += [pscustomobject]@{ OwningProcess = $item.OwningProcess; Protocol = 'TCP'; RemoteAddress = $item.RemoteAddress }
  }
  foreach ($item in $udp) {
    $all += [pscustomobject]@{ OwningProcess = $item.OwningProcess; Protocol = 'UDP'; RemoteAddress = '' }
  }

  foreach ($group in ($all | Where-Object { $_.OwningProcess -gt 0 } | Group-Object OwningProcess)) {
    $processId = [int]$group.Name
    if (-not $processCache.ContainsKey($processId)) {
      try {
        $processCache[$processId] = Get-Process -Id $processId -ErrorAction Stop
      } catch {
        $processCache[$processId] = $null
      }
    }
    $process = $processCache[$processId]
    $name = if ($process) { $process.ProcessName } else { "PID_$processId" }
    $caution = ''
    if ($name -match 'OneDrive|Dropbox|GoogleDrive|DriveFS|MEGAsync') { $caution = 'Cloud sync: pause before gaming if syncing.' }
    elseif ($name -match 'steam|EpicGamesLauncher|EpicWebHelper|EADesktop|EABackgroundService|RiotClient') { $caution = 'Game launcher/client: pause downloads and auto-updates.' }
    elseif ($name -match 'Discord') { $caution = 'Discord: check streams, uploads, and downloads.' }
    elseif ($name -match 'chrome|msedge|firefox|brave|opera') { $caution = 'Browser: check downloads, video, cloud apps, and tabs.' }
    elseif ($name -match 'qbittorrent|utorrent|bittorrent|transmission|deluge') { $caution = 'Torrent client: close or pause before gaming.' }
    elseif ($name -match 'svchost') { $caution = 'Windows service host: check Windows Update/Delivery Optimization separately.' }

    $rows.Add([pscustomobject]@{
      ProcessName = $name
      PID = $processId
      Connections = $group.Count
      Protocols = (($group.Group | Select-Object -ExpandProperty Protocol -Unique) -join ', ')
      Caution = $caution
    }) | Out-Null
  }

  return @($rows | Sort-Object Connections -Descending | Select-Object -First 30)
}

function Get-NoTunnelAdapterDriverInfo {
  param($Adapter)
  if (-not $Adapter) { return @() }
  try {
    Get-CimInstance Win32_PnPSignedDriver -ErrorAction Stop |
      Where-Object { $_.DeviceName -eq $Adapter.InterfaceDescription -or $_.FriendlyName -eq $Adapter.InterfaceDescription } |
      Select-Object DeviceName, Manufacturer, DriverVersion, DriverDate, InfName
  } catch {
    @()
  }
}

function Get-NoTunnelAdapterPropertyAudit {
  param($Adapter)
  if (-not $Adapter) { return @() }

  $properties = @(Get-NetAdapterAdvancedProperty -Name $Adapter.Name -ErrorAction SilentlyContinue)
  $interesting = $properties | Where-Object {
    $_.DisplayName -match 'Energy Efficient|EEE|Green|Power Saving|Power Saving Mode|Interrupt Moderation|Flow Control|Receive Side Scaling|RSS|Speed.*Duplex'
  }

  foreach ($property in $interesting) {
    $displayName = [string]$property.DisplayName
    $value = [string]$property.DisplayValue
    $category = 'Other'
    $mark = 'NEEDS TESTING'
    $reason = 'Test before and after; do not change blindly.'

    if ($displayName -match 'Energy Efficient|EEE|Green|Power Saving') {
      $category = 'Adapter power saving / EEE'
      if ($value -match 'Enabled|On|Auto') {
        $mark = 'SAFE TO CONSIDER'
        $reason = 'Can sometimes add latency or wake/sleep delay. Disable only as an A/B test.'
      } else {
        $mark = 'LEAVE ALONE'
        $reason = 'Already appears disabled or not active.'
      }
    } elseif ($displayName -match 'Interrupt Moderation') {
      $category = 'Interrupt Moderation'
      $mark = 'NEEDS TESTING'
      $reason = 'Can reduce CPU usage but may add latency. Test before and after.'
    } elseif ($displayName -match 'Flow Control') {
      $category = 'Flow Control'
      $mark = 'LEAVE ALONE'
      $reason = 'Usually leave alone unless testing proves it causes latency or drops.'
    } elseif ($displayName -match 'Receive Side Scaling|RSS') {
      $category = 'Receive Side Scaling'
      $mark = 'LEAVE ALONE'
      $reason = 'Usually should stay enabled on modern CPUs.'
    } elseif ($displayName -match 'Speed.*Duplex') {
      $category = 'Speed & Duplex'
      if ($value -match 'Auto') {
        $mark = 'LEAVE ALONE'
        $reason = 'Auto Negotiation is usually correct and safest.'
      } else {
        $mark = 'NEEDS TESTING'
        $reason = 'Manual speed/duplex can cause mismatch problems unless intentionally set.'
      }
    }

    [pscustomobject]@{
      DisplayName = $displayName
      DisplayValue = $value
      RegistryKeyword = $property.RegistryKeyword
      Category = $category
      Recommendation = $mark
      Reason = $reason
    }
  }
}

function Get-NoTunnelPowerNetworkAudit {
  param($Adapter)
  $powerPlan = ''
  try { $powerPlan = (powercfg.exe /GetActiveScheme | Out-String).Trim() } catch {}

  $adapterPower = @()
  if ($Adapter) {
    try {
      $adapterPower = @(Get-NetAdapterPowerManagement -Name $Adapter.Name -ErrorAction Stop)
    } catch {}
  }

  $gameMode = 'Unknown'
  try {
    $gameBar = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\GameBar' -ErrorAction Stop
    if ($gameBar.AutoGameModeEnabled -eq 1) { $gameMode = 'On' }
    elseif ($gameBar.AutoGameModeEnabled -eq 0) { $gameMode = 'Off' }
  } catch {}

  $winHttpProxy = ''
  try { $winHttpProxy = (netsh.exe winhttp show proxy | Out-String).Trim() } catch {}

  $userProxy = ''
  try {
    $proxy = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
    $userProxy = "ProxyEnable=$($proxy.ProxyEnable); ProxyServer=$($proxy.ProxyServer)"
  } catch {}

  $vpnAdapters = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
    $_.Status -eq 'Up' -and ($_.Name -match 'VPN|WARP|WireGuard|TAP|TUN|Cloudflare' -or $_.InterfaceDescription -match 'VPN|WARP|WireGuard|TAP|TUN|Cloudflare')
  } | Select-Object Name, InterfaceDescription, Status, LinkSpeed)

  [pscustomobject]@{
    PowerPlan = $powerPlan
    AdapterPowerManagement = if ($adapterPower.Count -gt 0) { ($adapterPower | Format-List | Out-String -Width 220).Trim() } else { 'Unavailable' }
    GameMode = $gameMode
    WinHttpProxy = $winHttpProxy
    UserProxy = $userProxy
    ActiveVpnLikeAdapters = if ($vpnAdapters.Count -gt 0) { ($vpnAdapters | Format-Table | Out-String -Width 220).Trim() } else { 'None detected' }
  }
}

function Invoke-NoTunnelQuickDnsCheck {
  param(
    $Context,
    [int]$Attempts
  )

  $currentServers = @()
  if (-not [string]::IsNullOrWhiteSpace($Context.DnsServers)) {
    $currentServers = @($Context.DnsServers -split ',\s*' | Where-Object { $_ })
  }

  $resolverItems = New-Object System.Collections.Generic.List[object]
  $index = 1
  foreach ($server in $currentServers) {
    $resolverItems.Add([pscustomobject]@{ Provider = "Current DNS $index"; Server = $server }) | Out-Null
    $index++
  }
  foreach ($item in @(
    @{ Provider = 'Cloudflare'; Server = '1.1.1.1' },
    @{ Provider = 'Google'; Server = '8.8.8.8' },
    @{ Provider = 'Quad9'; Server = '9.9.9.9' }
  )) {
    $resolverItems.Add([pscustomobject]$item) | Out-Null
  }

  $resolvers = $resolverItems | Group-Object Server | ForEach-Object {
    [pscustomobject]@{ Provider = (($_.Group | Select-Object -ExpandProperty Provider) -join ' / '); Server = $_.Name }
  }

  $names = @(@('google.com','cloudflare.com') + @(Get-NroServiceTargets | Where-Object { $_.Kind -eq 'Hostname' -and $_.ServiceGroup -eq 'Gaming' } | Select-Object -First 2 -ExpandProperty Target)) | Select-Object -Unique
  foreach ($resolver in $resolvers) {
    foreach ($name in $names) {
      Invoke-NroDnsTiming -Name $name -Server $resolver.Server -Attempts $Attempts -Provider $resolver.Provider
    }
  }
}

$runRoot = New-NroRunDirectory -Prefix 'no_tunnel_ping_audit'
$logRoot = Join-Path $runRoot 'logs'
Start-Transcript -Path (Join-Path $logRoot 'transcript.txt') -Force | Out-Null

Write-Host "No-tunnel ping audit folder: $runRoot"

$context = Get-NroNetworkContext
Save-NroJson -Data $context -Path (Join-Path $runRoot 'network_context.json')
($context | Format-List | Out-String -Width 220).TrimEnd() |
  Out-File -LiteralPath (Join-Path $runRoot 'network_context.txt') -Encoding UTF8 -Width 220

$route = Get-NroDefaultRoute
$adapter = $null
if ($route) {
  try { $adapter = Get-NetAdapter -InterfaceIndex $route.InterfaceIndex -ErrorAction Stop } catch {}
}

$idleTargets = New-Object System.Collections.Generic.List[object]
if (-not [string]::IsNullOrWhiteSpace($context.DefaultGateway)) {
  $idleTargets.Add([pscustomobject]@{ ServiceGroup = 'Local Network'; Service = 'Default gateway'; Target = $context.DefaultGateway }) | Out-Null
}
foreach ($target in @(
  [pscustomobject]@{ ServiceGroup = 'General'; Service = 'Cloudflare DNS'; Target = '1.1.1.1' },
  [pscustomobject]@{ ServiceGroup = 'General'; Service = 'Google DNS'; Target = '8.8.8.8' },
  [pscustomobject]@{ ServiceGroup = 'General'; Service = 'Google'; Target = 'google.com' },
  [pscustomobject]@{ ServiceGroup = 'Gaming'; Service = 'Discord voice/app'; Target = 'discord.com' },
  [pscustomobject]@{ ServiceGroup = 'General'; Service = 'Cloudflare'; Target = 'cloudflare.com' }
)) {
  $idleTargets.Add($target) | Out-Null
}
$idleTargets = $idleTargets | Sort-Object Target -Unique

Write-Host 'Running idle no-tunnel ping tests.'
$idleRows = @(Invoke-NoTunnelPingSet -Targets $idleTargets -Phase 'Idle' -Count $PingCount)
Save-NroTable -Data $idleRows -CsvPath (Join-Path $runRoot 'idle_ping.csv') -TextPath (Join-Path $runRoot 'idle_ping.txt')

$loadTargets = @($idleTargets | Where-Object { $_.Target -eq $context.DefaultGateway -or $_.Target -eq '1.1.1.1' -or $_.Target -eq 'google.com' })
Write-Host ''
Write-Host 'Manual bufferbloat test.'
Write-Host 'Start a speed test or download/upload load manually, then press Enter. Type SKIP to skip this loaded test.'
$loadAnswer = Read-Host 'Press Enter when the connection is loaded'
$loadedRows = @()
$bufferbloatRows = @()
if ($loadAnswer -notmatch '^(?i:skip)$') {
  Write-Host 'Running loaded ping tests. Keep the speed test/download/upload running until this finishes.'
  $loadedRows = @(Invoke-NoTunnelPingSet -Targets $loadTargets -Phase 'Loaded' -Count $LoadedPingCount)
  Save-NroTable -Data $loadedRows -CsvPath (Join-Path $runRoot 'loaded_ping.csv') -TextPath (Join-Path $runRoot 'loaded_ping.txt')

  $bufferbloatRows = foreach ($idle in $idleRows | Where-Object { $_.Target -in @($loadTargets.Target) }) {
    $loaded = $loadedRows | Where-Object Target -eq $idle.Target | Select-Object -First 1
    if ($loaded) {
      $idleAvg = ConvertTo-NroDoubleOrNull $idle.AvgMs
      $loadedAvg = ConvertTo-NroDoubleOrNull $loaded.AvgMs
      $idleMax = ConvertTo-NroDoubleOrNull $idle.MaxMs
      $loadedMax = ConvertTo-NroDoubleOrNull $loaded.MaxMs
      $avgIncrease = if ($null -ne $idleAvg -and $null -ne $loadedAvg) { [Math]::Round($loadedAvg - $idleAvg, 2) } else { $null }
      $maxIncrease = if ($null -ne $idleMax -and $null -ne $loadedMax) { [Math]::Round($loadedMax - $idleMax, 2) } else { $null }
      $risk = 'Low'
      if (($null -ne $avgIncrease -and $avgIncrease -ge 30) -or ($null -ne $maxIncrease -and $maxIncrease -ge 75) -or ([double]$loaded.LossPercent -gt [double]$idle.LossPercent)) {
        $risk = 'Likely bufferbloat'
      } elseif (($null -ne $avgIncrease -and $avgIncrease -ge 15) -or ($null -ne $maxIncrease -and $maxIncrease -ge 40)) {
        $risk = 'Possible bufferbloat'
      }
      [pscustomobject]@{
        Target = $idle.Target
        IdleAvgMs = $idle.AvgMs
        LoadedAvgMs = $loaded.AvgMs
        AvgIncreaseMs = $avgIncrease
        IdleMaxMs = $idle.MaxMs
        LoadedMaxMs = $loaded.MaxMs
        MaxIncreaseMs = $maxIncrease
        IdleLossPercent = $idle.LossPercent
        LoadedLossPercent = $loaded.LossPercent
        Risk = $risk
      }
    }
  }
  Save-NroTable -Data $bufferbloatRows -CsvPath (Join-Path $runRoot 'bufferbloat_comparison.csv') -TextPath (Join-Path $runRoot 'bufferbloat_comparison.txt')
} else {
  'Loaded bufferbloat test skipped by user.' | Out-File -LiteralPath (Join-Path $runRoot 'bufferbloat_comparison.txt') -Encoding UTF8
}

Write-Host 'Collecting background traffic/process indicators.'
$backgroundRows = @(Get-NoTunnelBackgroundTraffic)
Save-NroTable -Data $backgroundRows -CsvPath (Join-Path $runRoot 'background_network_processes.csv') -TextPath (Join-Path $runRoot 'background_network_processes.txt')

$deliveryRows = @()
try { $deliveryRows = @(Get-DeliveryOptimizationStatus -ErrorAction Stop) } catch {}
if ($deliveryRows.Count -gt 0) {
  Save-NroTable -Data $deliveryRows -CsvPath (Join-Path $runRoot 'delivery_optimization_status.csv') -TextPath (Join-Path $runRoot 'delivery_optimization_status.txt')
} else {
  'Delivery Optimization status was unavailable or had no active rows.' | Out-File -LiteralPath (Join-Path $runRoot 'delivery_optimization_status.txt') -Encoding UTF8
}

Write-Host 'Checking DNS evidence.'
$latestDnsRun = Get-LatestNroRun 'dns_benchmark'
$dnsSummary = @()
$dnsSource = 'Quick audit DNS test'
if ($latestDnsRun) {
  $latestDnsPath = Join-Path $latestDnsRun.FullName 'dns_benchmark_summary.csv'
  $dnsSummary = @(Import-NroCsvIfExists $latestDnsPath)
  if ($dnsSummary.Count -gt 0) {
    $dnsSource = "Reused latest DNS benchmark: $($latestDnsRun.FullName)"
    Copy-Item -LiteralPath $latestDnsPath -Destination (Join-Path $runRoot 'dns_summary_reused.csv') -Force
  }
}
if ($dnsSummary.Count -eq 0) {
  $dnsRaw = @(Invoke-NoTunnelQuickDnsCheck -Context $context -Attempts $DnsAttempts)
  Save-NroTable -Data $dnsRaw -CsvPath (Join-Path $runRoot 'quick_dns_raw.csv') -TextPath (Join-Path $runRoot 'quick_dns_raw.txt')
  $dnsSummary = @(Get-NroDnsSummary -Rows $dnsRaw | Sort-Object AvgMs)
  Save-NroTable -Data $dnsSummary -CsvPath (Join-Path $runRoot 'quick_dns_summary.csv') -TextPath (Join-Path $runRoot 'quick_dns_summary.txt')
}

Write-Host 'Collecting Ethernet adapter settings.'
$adapterRows = @()
if ($adapter) {
  $adapterRows = @($adapter | Select-Object Name, InterfaceDescription, Status, LinkSpeed, MediaType, DriverInformation, MacAddress)
}
Save-NroTable -Data $adapterRows -CsvPath (Join-Path $runRoot 'active_adapter.csv') -TextPath (Join-Path $runRoot 'active_adapter.txt')

$driverRows = @(Get-NoTunnelAdapterDriverInfo -Adapter $adapter)
if ($driverRows.Count -gt 0) {
  Save-NroTable -Data $driverRows -CsvPath (Join-Path $runRoot 'adapter_driver.csv') -TextPath (Join-Path $runRoot 'adapter_driver.txt')
} else {
  'Adapter driver info was unavailable from Win32_PnPSignedDriver.' | Out-File -LiteralPath (Join-Path $runRoot 'adapter_driver.txt') -Encoding UTF8
}

$adapterAdvancedRows = @(Get-NoTunnelAdapterPropertyAudit -Adapter $adapter)
if ($adapterAdvancedRows.Count -gt 0) {
  Save-NroTable -Data $adapterAdvancedRows -CsvPath (Join-Path $runRoot 'adapter_advanced_properties.csv') -TextPath (Join-Path $runRoot 'adapter_advanced_properties.txt')
} else {
  'No matching advanced adapter properties were returned.' | Out-File -LiteralPath (Join-Path $runRoot 'adapter_advanced_properties.txt') -Encoding UTF8
}

$powerAudit = Get-NoTunnelPowerNetworkAudit -Adapter $adapter
Save-NroJson -Data $powerAudit -Path (Join-Path $runRoot 'power_network_audit.json')
($powerAudit | Format-List | Out-String -Width 260).TrimEnd() |
  Out-File -LiteralPath (Join-Path $runRoot 'power_network_audit.txt') -Encoding UTF8 -Width 260

$gatewayPing = if ($context.DefaultGateway) { $idleRows | Where-Object Target -eq $context.DefaultGateway | Select-Object -First 1 } else { $null }
$gatewayAvg = if ($gatewayPing) { ConvertTo-NroDoubleOrNull $gatewayPing.AvgMs } else { $null }
$gatewayMax = if ($gatewayPing) { ConvertTo-NroDoubleOrNull $gatewayPing.MaxMs } else { $null }
$gatewayLoss = if ($gatewayPing) { ConvertTo-NroDoubleOrNull $gatewayPing.LossPercent } else { $null }
$isEthernet = $false
if ($context.MediaType -match '802\.3|Ethernet' -or $context.InterfaceDescription -notmatch 'Wi-Fi|Wireless|802\.11') { $isEthernet = $true }

$bufferbloatLikely = [bool]($bufferbloatRows | Where-Object { $_.Risk -eq 'Likely bufferbloat' })
$bufferbloatPossible = [bool]($bufferbloatRows | Where-Object { $_.Risk -eq 'Possible bufferbloat' })
$backgroundConcernRows = @($backgroundRows | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Caution) -and $_.ProcessName -notmatch '^svchost$' })
$adapterPowerSavingConcern = [bool]($adapterAdvancedRows | Where-Object { $_.Category -eq 'Adapter power saving / EEE' -and $_.Recommendation -eq 'SAFE TO CONSIDER' })
$eeeConcern = [bool]($adapterAdvancedRows | Where-Object { $_.DisplayName -match 'Energy Efficient|EEE|Green' -and $_.Recommendation -eq 'SAFE TO CONSIDER' })

$bestDns = $dnsSummary | Where-Object { $_.SuccessfulQueries -gt 0 } | Sort-Object {[double]$_.AvgMs} | Select-Object -First 1
$bestCurrentDns = $dnsSummary | Where-Object { $_.Provider -match 'Current DNS' -and $_.SuccessfulQueries -gt 0 } | Sort-Object {[double]$_.AvgMs} | Select-Object -First 1
$dnsWorthChanging = $false
if ($bestDns -and $bestCurrentDns) {
  $bestAvg = ConvertTo-NroDoubleOrNull $bestDns.AvgMs
  $currentAvg = ConvertTo-NroDoubleOrNull $bestCurrentDns.AvgMs
  if ($null -ne $bestAvg -and $null -ne $currentAvg -and ($currentAvg - $bestAvg) -ge 15) { $dnsWorthChanging = $true }
}

$ethernetStable = ($isEthernet -and $null -ne $gatewayAvg -and $gatewayAvg -le 5 -and $null -ne $gatewayLoss -and $gatewayLoss -eq 0 -and ($null -eq $gatewayMax -or $gatewayMax -le 20))
$localCanImprove = 'No'
if ($bufferbloatLikely -or $backgroundConcernRows.Count -gt 0 -or $dnsWorthChanging -or $adapterPowerSavingConcern) {
  $localCanImprove = 'Yes'
} elseif (-not $ethernetStable -or $bufferbloatPossible) {
  $localCanImprove = 'Mixed'
}

$routingBottleneck = $false
$latestRouteRun = Get-LatestNroRun 'route_benchmark'
if ($latestRouteRun) {
  $rotationRows = @(Import-NroCsvIfExists (Join-Path $latestRouteRun.FullName 'route_rotation_analysis.csv'))
  if ($rotationRows | Where-Object { $_.RouteRotationRisk -eq 'High' }) { $routingBottleneck = $true }
}

$noTunnelRecommendation = 'No no-tunnel fix found'
if ($bufferbloatLikely -or $bufferbloatPossible) {
  $noTunnelRecommendation = 'Fix bufferbloat with QoS/SQM'
} elseif ($backgroundConcernRows.Count -gt 0) {
  $noTunnelRecommendation = 'Close/disable background traffic before gaming'
} elseif ($dnsWorthChanging) {
  $noTunnelRecommendation = 'Change DNS based on benchmark'
} elseif ($adapterPowerSavingConcern -or $eeeConcern) {
  $noTunnelRecommendation = 'Disable adapter power saving / EEE and retest'
} elseif ($ethernetStable -and $routingBottleneck) {
  $noTunnelRecommendation = 'Local network is clean; only routing overlay/ISP/VPS can improve further'
}

$summary = [ordered]@{
  RunRoot = $runRoot
  CapturedAt = (Get-Date).ToString('s')
  LocalCanImprove = $localCanImprove
  NoTunnelRecommendation = $noTunnelRecommendation
  GatewayAvgMs = if ($gatewayPing) { $gatewayPing.AvgMs } else { '' }
  GatewayMaxMs = if ($gatewayPing) { $gatewayPing.MaxMs } else { '' }
  GatewayLossPercent = if ($gatewayPing) { $gatewayPing.LossPercent } else { '' }
  EthernetLikely = $isEthernet
  EthernetStable = $ethernetStable
  BufferbloatLikely = $bufferbloatLikely
  BufferbloatPossible = $bufferbloatPossible
  BackgroundTrafficFound = ($backgroundConcernRows.Count -gt 0)
  BackgroundTrafficCandidates = (($backgroundConcernRows | Select-Object -First 8 | ForEach-Object { "$($_.ProcessName)($($_.PID))" }) -join ', ')
  DnsSource = $dnsSource
  DnsWorthChanging = $dnsWorthChanging
  BestDnsProvider = if ($bestDns) { $bestDns.Provider } else { '' }
  BestDnsServer = if ($bestDns) { $bestDns.Server } else { '' }
  BestDnsAvgMs = if ($bestDns) { $bestDns.AvgMs } else { '' }
  AdapterPowerSavingConcern = $adapterPowerSavingConcern
  EeeConcern = $eeeConcern
  RouterQosBestNextFix = ($bufferbloatLikely -or $bufferbloatPossible)
  RoutingOverlayStillNeeded = ($ethernetStable -and $routingBottleneck -and -not $bufferbloatLikely -and -not $backgroundConcernRows.Count)
}
Save-NroJson -Data $summary -Path (Join-Path $runRoot 'summary.json')

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('# NoTunnelPingOptimizer Audit') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')") | Out-Null
$lines.Add('Run folder: `' + $runRoot + '`') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Summary') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("- Recommendation: $noTunnelRecommendation") | Out-Null
$lines.Add("- Can local changes improve ping: $localCanImprove") | Out-Null
$lines.Add("- Ethernet stable at idle: $ethernetStable") | Out-Null
$lines.Add("- Bufferbloat likely: $bufferbloatLikely") | Out-Null
$lines.Add("- Bufferbloat possible: $bufferbloatPossible") | Out-Null
$lines.Add("- Background traffic found: $($backgroundConcernRows.Count -gt 0)") | Out-Null
$lines.Add("- DNS worth changing: $dnsWorthChanging") | Out-Null
$lines.Add("- Adapter power saving / EEE concern: $($adapterPowerSavingConcern -or $eeeConcern)") | Out-Null
$lines.Add("- Routing overlay still likely needed for routing/peering: $($summary.RoutingOverlayStillNeeded)") | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Local Network Stability') | Out-Null
$lines.Add('') | Out-Null
if ($gatewayPing) {
  $lines.Add("- Gateway ping: avg $($gatewayPing.AvgMs) ms, max $($gatewayPing.MaxMs) ms, loss $($gatewayPing.LossPercent)%, jitter $($gatewayPing.JitterMs) ms.") | Out-Null
  if ($isEthernet -and $gatewayAvg -gt 10) { $lines.Add('- Warning: gateway average ping is high for Ethernet. Check cable, router load, adapter, or LAN path.') | Out-Null }
  elseif ($isEthernet -and $gatewayAvg -gt 5) { $lines.Add('- Warning: gateway average ping is above ideal Ethernet range. Retest when the network is quiet.') | Out-Null }
  if ($gatewayMax -gt 30) { $lines.Add('- Warning: gateway max spike is high. That points to router/LAN/adapter instability, not game server routing.') | Out-Null }
}
$lines.Add('') | Out-Null
$lines.Add('## Idle Ping Results') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('| Group | Service | Target | Avg | Max | Jitter | Loss |') | Out-Null
$lines.Add('| --- | --- | --- | ---: | ---: | ---: | ---: |') | Out-Null
foreach ($row in $idleRows) {
  $lines.Add("| $($row.ServiceGroup) | $($row.Service) | $($row.Target) | $($row.AvgMs) ms | $($row.MaxMs) ms | $($row.JitterMs) ms | $($row.LossPercent)% |") | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('## Bufferbloat Manual Test') | Out-Null
$lines.Add('') | Out-Null
if ($bufferbloatRows.Count -gt 0) {
  $lines.Add('| Target | Idle Avg | Loaded Avg | Avg Increase | Idle Max | Loaded Max | Max Increase | Risk |') | Out-Null
  $lines.Add('| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |') | Out-Null
  foreach ($row in $bufferbloatRows) {
    $lines.Add("| $($row.Target) | $($row.IdleAvgMs) ms | $($row.LoadedAvgMs) ms | $($row.AvgIncreaseMs) ms | $($row.IdleMaxMs) ms | $($row.LoadedMaxMs) ms | $($row.MaxIncreaseMs) ms | $($row.Risk) |") | Out-Null
  }
} else {
  $lines.Add('Loaded bufferbloat test was skipped or unavailable.') | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('## Background Traffic Candidates') | Out-Null
$lines.Add('') | Out-Null
if ($backgroundRows.Count -gt 0) {
  $lines.Add('| Process | PID | Connections | Protocols | Caution |') | Out-Null
  $lines.Add('| --- | ---: | ---: | --- | --- |') | Out-Null
  foreach ($row in $backgroundRows) {
    $lines.Add("| $($row.ProcessName) | $($row.PID) | $($row.Connections) | $($row.Protocols) | $($row.Caution) |") | Out-Null
  }
} else {
  $lines.Add('No active network process rows were returned.') | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('## DNS Sanity') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("- DNS source: $dnsSource") | Out-Null
if ($bestDns) { $lines.Add('- Best DNS evidence: ' + $bestDns.Provider + ' `' + $bestDns.Server + '` at ' + $bestDns.AvgMs + ' ms average.') | Out-Null }
$lines.Add("- DNS worth changing: $dnsWorthChanging") | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Ethernet Adapter Audit') | Out-Null
$lines.Add('') | Out-Null
if ($adapter) {
  $lines.Add("- Active adapter: $($adapter.Name)") | Out-Null
  $lines.Add("- Description: $($adapter.InterfaceDescription)") | Out-Null
  $lines.Add("- Link speed: $($adapter.LinkSpeed)") | Out-Null
}
if ($adapterAdvancedRows.Count -gt 0) {
  $lines.Add('') | Out-Null
  $lines.Add('| Setting | Value | Category | Recommendation | Reason |') | Out-Null
  $lines.Add('| --- | --- | --- | --- | --- |') | Out-Null
  foreach ($row in $adapterAdvancedRows) {
    $lines.Add("| $($row.DisplayName) | $($row.DisplayValue) | $($row.Category) | $($row.Recommendation) | $($row.Reason) |") | Out-Null
  }
}
$lines.Add('') | Out-Null
$lines.Add('## Windows Power / Network Settings') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("- Power plan: $($powerAudit.PowerPlan)") | Out-Null
$lines.Add("- Game Mode: $($powerAudit.GameMode)") | Out-Null
$lines.Add("- WinHTTP proxy: $($powerAudit.WinHttpProxy)") | Out-Null
$lines.Add("- User proxy: $($powerAudit.UserProxy)") | Out-Null
$lines.Add("- Active VPN-like adapters: $($powerAudit.ActiveVpnLikeAdapters)") | Out-Null
$lines.Add('') | Out-Null
$lines.Add('No network settings were changed. No tunnel was used or configured by this script.') | Out-Null

($lines -join [Environment]::NewLine) | Out-File -LiteralPath (Join-Path $runRoot 'NO_TUNNEL_PING_AUDIT_REPORT.md') -Encoding UTF8 -Width 260
($lines -join [Environment]::NewLine) | Out-File -LiteralPath (Join-Path $script:NroResultsRoot 'LATEST_NO_TUNNEL_PING_AUDIT_REPORT.md') -Encoding UTF8 -Width 260

Write-Host "No-tunnel audit complete: $runRoot"
Write-Host "Recommendation: $noTunnelRecommendation"
Stop-Transcript | Out-Null

$script:NroProjectRoot = $PSScriptRoot
$script:NroResultsRoot = Join-Path $script:NroProjectRoot 'results'

function Format-NroBytes {
  param([Nullable[Int64]]$Bytes)
  if ($null -eq $Bytes) { return '' }
  if ($Bytes -ge 1TB) { return ('{0:N2} TB' -f ($Bytes / 1TB)) }
  if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
  if ($Bytes -ge 1MB) { return ('{0:N2} MB' -f ($Bytes / 1MB)) }
  if ($Bytes -ge 1KB) { return ('{0:N2} KB' -f ($Bytes / 1KB)) }
  return ('{0:N0} B' -f $Bytes)
}

function New-NroRunDirectory {
  param([Parameter(Mandatory=$true)][string]$Prefix)
  New-Item -ItemType Directory -Path $script:NroResultsRoot -Force | Out-Null
  $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
  $path = Join-Path $script:NroResultsRoot "$Prefix`_$stamp"
  New-Item -ItemType Directory -Path $path -Force | Out-Null
  New-Item -ItemType Directory -Path (Join-Path $path 'logs') -Force | Out-Null
  return $path
}

function Save-NroTable {
  param(
    [Parameter(Mandatory=$true)]$Data,
    [Parameter(Mandatory=$true)][string]$CsvPath,
    [Parameter(Mandatory=$true)][string]$TextPath
  )
  $Data | Export-Csv -LiteralPath $CsvPath -NoTypeInformation -Encoding UTF8
  ($Data | Format-Table -Wrap | Out-String -Width 260).TrimEnd() |
    Out-File -LiteralPath $TextPath -Encoding UTF8 -Width 260
}

function Save-NroJson {
  param(
    [Parameter(Mandatory=$true)]$Data,
    [Parameter(Mandatory=$true)][string]$Path
  )
  $Data | ConvertTo-Json -Depth 8 | Out-File -LiteralPath $Path -Encoding UTF8
}

function Get-NroConfig {
  $path = Join-Path $script:NroProjectRoot 'config\netrouteoptimizer.json'
  if (-not (Test-Path -LiteralPath $path)) {
    throw "NetRouteOptimizer config is missing: $path"
  }
  try {
    return (Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop)
  } catch {
    throw "Could not read NetRouteOptimizer config '$path': $($_.Exception.Message)"
  }
}

function Get-NroDnsResolvers {
  param([string[]]$CurrentServers = @())
  $items = New-Object System.Collections.Generic.List[object]
  $index = 1
  foreach ($server in @($CurrentServers | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | Select-Object -Unique)) {
    $items.Add([pscustomobject]@{ Provider = "Current DNS $index"; Server = ([string]$server).Trim() }) | Out-Null
    $index++
  }
  foreach ($resolver in (Get-NroConfig).dnsResolvers) {
    if ($resolver.provider -and $resolver.server) {
      $items.Add([pscustomobject]@{ Provider = [string]$resolver.provider; Server = [string]$resolver.server }) | Out-Null
    }
  }
  return @($items | Group-Object Server | ForEach-Object {
    $providers = ($_.Group | Select-Object -ExpandProperty Provider -Unique) -join ' / '
    [pscustomobject]@{ Provider = $providers; Server = $_.Name }
  })
}

function Get-NroDefaultGamePreset {
  $config = Get-NroConfig
  if ($config.defaultGamePreset) { return [string]$config.defaultGamePreset }
  return 'All'
}

function Read-NroGamePreset {
  $config = Get-NroConfig
  $choices = @($config.gamePresets.PSObject.Properties.Name | Sort-Object)
  $default = Get-NroDefaultGamePreset
  Write-Host "Game presets: All, $($choices -join ', ')"
  $answer = Read-Host "Preset [$default]"
  if ([string]::IsNullOrWhiteSpace($answer)) { return $default }
  return $answer.Trim()
}

function Save-NroRestoreRecord {
  param(
    [Parameter(Mandatory=$true)][string]$RunRoot,
    [Parameter(Mandatory=$true)]$Record
  )
  $path = Join-Path $RunRoot 'network_changes_before.json'
  $records = @()
  if (Test-Path -LiteralPath $path) {
    try { $records = @(Get-Content -LiteralPath $path -Raw | ConvertFrom-Json) } catch { throw "Existing restore manifest is unreadable: $path" }
  }
  $records += $Record
  Save-NroJson -Data $records -Path $path
  return $path
}

function Get-NroAdapterIdentity {
  param([Parameter(Mandatory=$true)]$Adapter)
  $guid = ''
  if ($Adapter.InterfaceGuid) { $guid = ([guid]$Adapter.InterfaceGuid).ToString('B') }
  $interfaceIndex = $Adapter.ifIndex
  if (-not $interfaceIndex -and $Adapter.InterfaceIndex) { $interfaceIndex = $Adapter.InterfaceIndex }
  [pscustomobject]@{
    InterfaceGuid = $guid
    InterfaceIndex = [int]$interfaceIndex
    Name = [string]$Adapter.Name
    Description = [string]$Adapter.InterfaceDescription
  }
}

function Get-NroPowerManagementSnapshot {
  param([Parameter(Mandatory=$true)]$Adapter)
  $getter = Get-Command Get-NetAdapterPowerManagement -ErrorAction SilentlyContinue
  $setter = Get-Command Set-NetAdapterPowerManagement -ErrorAction SilentlyContinue
  if (-not $getter -or -not $setter) { return $null }
  try { $state = Get-NetAdapterPowerManagement -Name $Adapter.Name -ErrorAction Stop } catch { return $null }
  $values = [ordered]@{}
  foreach ($property in $state.PSObject.Properties) {
    if ($setter.Parameters.ContainsKey($property.Name) -and $property.Name -ne 'Name') {
      $values[$property.Name] = $property.Value
    }
  }
  if ($values.Count -eq 0) { return $null }
  return $values
}

function ConvertTo-NroSafeFileName {
  param([Parameter(Mandatory=$true)][string]$Value)
  return ($Value -replace '[^a-zA-Z0-9._-]', '_')
}

function Get-NroDefaultRoute {
  try {
    Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop |
      Where-Object { $_.NextHop -and $_.NextHop -ne '0.0.0.0' } |
      Sort-Object RouteMetric, InterfaceMetric |
      Select-Object -First 1
  } catch {
    $null
  }
}

function Get-NroPublicIp {
  foreach ($uri in @('https://api.ipify.org', 'https://ifconfig.me/ip')) {
    try {
      return (Invoke-RestMethod -Uri $uri -TimeoutSec 5 -ErrorAction Stop).ToString().Trim()
    } catch {}
  }
  return ''
}

function Test-NroWarpActive {
  $adapterMatch = $false
  $processMatch = $false
  $cliFound = $false
  $cliActive = $false
  $cliStatus = 'Unavailable'
  $statusSource = 'Adapter fallback'
  try {
    $adapterMatch = [bool](Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'WARP|Cloudflare' -and $_.Status -eq 'Up' })
  } catch {}
  try {
    $processMatch = [bool](Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'warp|cloudflare' })
  } catch {}
  $warpCli = Get-Command 'warp-cli' -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($warpCli) {
    $cliFound = $true
    $statusSource = 'warp-cli status'
    try {
      $statusLines = @(& $warpCli.Source status 2>&1)
      $cliStatus = ($statusLines | ForEach-Object { [string]$_ }) -join ' '
      if ($LASTEXITCODE -ne 0) {
        $cliStatus = "Command failed: $cliStatus"
      } elseif ($cliStatus -match '(?i)\bconnected\b' -and $cliStatus -notmatch '(?i)\b(disconnected|connecting|disconnecting|reconnecting)\b') {
        $cliActive = $true
      }
    } catch {
      $cliStatus = "Command error: $($_.Exception.Message)"
    }
  }
  $appearsActive = if ($cliFound) { $cliActive } else { $adapterMatch }
  [pscustomobject]@{
    AppearsActive = $appearsActive
    AdapterDetected = $adapterMatch
    ProcessDetected = $processMatch
    WarpCliDetected = $cliFound
    WarpCliStatus = $cliStatus
    StatusSource = $statusSource
  }
}

function Get-NroNetworkContext {
  $route = Get-NroDefaultRoute
  $adapter = $null
  $ipConfig = $null
  $dns = @()
  if ($route) {
    try { $adapter = Get-NetAdapter -InterfaceIndex $route.InterfaceIndex -ErrorAction Stop } catch {}
    try { $ipConfig = Get-NetIPConfiguration -InterfaceIndex $route.InterfaceIndex -ErrorAction Stop } catch {}
    try {
      $dns = Get-DnsClientServerAddress -InterfaceIndex $route.InterfaceIndex -ErrorAction Stop |
        Select-Object -ExpandProperty ServerAddresses
    } catch {}
  }
  $warp = Test-NroWarpActive
  [pscustomobject]@{
    CapturedAt = (Get-Date).ToString('s')
    ActiveAdapter = if ($adapter) { $adapter.Name } else { '' }
    InterfaceDescription = if ($adapter) { $adapter.InterfaceDescription } else { '' }
    Status = if ($adapter) { $adapter.Status } else { '' }
    LinkSpeed = if ($adapter) { $adapter.LinkSpeed } else { '' }
    MediaType = if ($adapter) { $adapter.MediaType } else { '' }
    LocalIPv4 = if ($ipConfig -and $ipConfig.IPv4Address) { ($ipConfig.IPv4Address.IPAddress -join ', ') } else { '' }
    DefaultGateway = if ($route) { $route.NextHop } else { '' }
    DnsServers = ($dns -join ', ')
    PublicIp = Get-NroPublicIp
    WarpAppearsActive = $warp.AppearsActive
    WarpAdapterDetected = $warp.AdapterDetected
    WarpProcessDetected = $warp.ProcessDetected
    WarpCliDetected = $warp.WarpCliDetected
    WarpCliStatus = $warp.WarpCliStatus
    WarpStatusSource = $warp.StatusSource
  }
}

function Invoke-NroPingSummary {
  param(
    [Parameter(Mandatory=$true)][string]$Target,
    [int]$Count = 30
  )
  $times = @()
  $status = 'OK'
  try {
    $results = Test-Connection -ComputerName $Target -Count $Count -ErrorAction SilentlyContinue
    foreach ($result in $results) {
      if ($result.PSObject.Properties.Name -contains 'Latency') {
        $times += [double]$result.Latency
      } elseif ($result.PSObject.Properties.Name -contains 'ResponseTime') {
        $times += [double]$result.ResponseTime
      }
    }
  } catch {
    $status = $_.Exception.Message
  }

  $stats = $null
  if ($times.Count -gt 0) { $stats = $times | Measure-Object -Average -Minimum -Maximum }
  $jitter = $null
  if ($times.Count -gt 1) {
    $sum = 0.0
    for ($i = 1; $i -lt $times.Count; $i++) {
      $sum += [Math]::Abs($times[$i] - $times[$i - 1])
    }
    $jitter = [Math]::Round($sum / ($times.Count - 1), 2)
  }

  [pscustomobject]@{
    Target = $Target
    Sent = $Count
    Received = $times.Count
    LossPercent = if ($Count) { [Math]::Round((($Count - $times.Count) / $Count) * 100, 2) } else { 0 }
    MinMs = if ($stats) { [Math]::Round($stats.Minimum, 2) } else { $null }
    AvgMs = if ($stats) { [Math]::Round($stats.Average, 2) } else { $null }
    MaxMs = if ($stats) { [Math]::Round($stats.Maximum, 2) } else { $null }
    JitterMs = $jitter
    Status = $status
  }
}

function Invoke-NroDnsTiming {
  param(
    [Parameter(Mandatory=$true)][string]$Name,
    [string]$Server = '',
    [int]$Attempts = 5,
    [string]$Provider = 'System'
  )

  for ($i = 1; $i -le $Attempts; $i++) {
    $status = 'OK'
    $elapsed = $null
    $addresses = ''
    try {
      if ([string]::IsNullOrWhiteSpace($Server)) {
        $timer = Measure-Command { $answer = Resolve-DnsName -Name $Name -Type A -ErrorAction Stop }
      } else {
        $timer = Measure-Command { $answer = Resolve-DnsName -Name $Name -Type A -Server $Server -DnsOnly -ErrorAction Stop }
      }
      $elapsed = [Math]::Round($timer.TotalMilliseconds, 2)
      $addresses = ($answer | Where-Object IPAddress | Select-Object -ExpandProperty IPAddress) -join ', '
    } catch {
      $status = $_.Exception.Message
    }

    [pscustomobject]@{
      Provider = $Provider
      Server = $Server
      Name = $Name
      Attempt = $i
      Milliseconds = $elapsed
      Status = $status
      Addresses = $addresses
    }
  }
}

function Get-NroDnsSummary {
  param([Parameter(Mandatory=$true)]$Rows)
  $groups = $Rows | Group-Object Provider, Server
  foreach ($group in $groups) {
    $ok = $group.Group | Where-Object { $_.Status -eq 'OK' -and $_.Milliseconds -ne $null -and $_.Milliseconds -ne '' }
    $failed = $group.Group.Count - $ok.Count
    if ($ok.Count -gt 0) {
      $stats = $ok | Measure-Object Milliseconds -Average -Minimum -Maximum
      [pscustomobject]@{
        Provider = $ok[0].Provider
        Server = $ok[0].Server
        SuccessfulQueries = $ok.Count
        FailedQueries = $failed
        AvgMs = [Math]::Round($stats.Average, 2)
        MinMs = [Math]::Round($stats.Minimum, 2)
        MaxMs = [Math]::Round($stats.Maximum, 2)
      }
    } else {
      [pscustomobject]@{
        Provider = $group.Group[0].Provider
        Server = $group.Group[0].Server
        SuccessfulQueries = 0
        FailedQueries = $failed
        AvgMs = $null
        MinMs = $null
        MaxMs = $null
      }
    }
  }
}

function Resolve-NroNameMany {
  param(
    [Parameter(Mandatory=$true)][string]$Name,
    [int]$Attempts = 8
  )
  for ($i = 1; $i -le $Attempts; $i++) {
    $status = 'OK'
    $addresses = @()
    try {
      Clear-DnsClientCache -ErrorAction SilentlyContinue
      $answer = Resolve-DnsName -Name $Name -Type A -ErrorAction Stop
      $addresses = @($answer | Where-Object IPAddress | Select-Object -ExpandProperty IPAddress)
    } catch {
      $status = $_.Exception.Message
    }
    [pscustomobject]@{
      Name = $Name
      Attempt = $i
      Status = $status
      Addresses = ($addresses -join ', ')
    }
  }
}

function Get-NroUniqueResolvedIps {
  param([Parameter(Mandatory=$true)]$Rows)

  $addresses = New-Object System.Collections.Generic.List[string]

  foreach ($row in @($Rows)) {
    if ($null -eq $row) { continue }
    if ($row.Status -ne 'OK') { continue }

    foreach ($address in ([string]$row.Addresses -split ',\s*')) {
      $clean = ([string]$address).Trim()
      if (-not [string]::IsNullOrWhiteSpace($clean)) {
        [void]$addresses.Add($clean)
      }
    }
  }

  return @($addresses | Sort-Object -Unique)
}

function Invoke-NroTraceRoute {
  param(
    [Parameter(Mandatory=$true)][string]$Target,
    [Parameter(Mandatory=$true)][string]$LogPath,
    [int]$MaxHops = 18
  )
  "tracert -d -h $MaxHops $Target" | Out-File -LiteralPath $LogPath -Encoding UTF8
  tracert.exe -d -h $MaxHops $Target | Out-File -LiteralPath $LogPath -Encoding UTF8 -Append
}

function Get-NroPingWinnerSummary {
  param([Parameter(Mandatory=$true)]$Rows)
  $ok = $Rows | Where-Object { $_.Received -gt 0 -and $_.Status -eq 'OK' }
  [pscustomobject]@{
    BestByAverage = $ok | Sort-Object AvgMs | Select-Object -First 1
    WorstByMax = $ok | Sort-Object MaxMs -Descending | Select-Object -First 1
    WorstByJitter = $ok | Sort-Object JitterMs -Descending | Select-Object -First 1
    WorstByLoss = $Rows | Sort-Object LossPercent -Descending | Select-Object -First 1
  }
}

function ConvertTo-NroMarkdownTable {
  param(
    [Parameter(Mandatory=$true)]$Rows,
    [Parameter(Mandatory=$true)][string[]]$Columns
  )
  $lines = New-Object System.Collections.Generic.List[string]
  $lines.Add('| ' + ($Columns -join ' | ') + ' |') | Out-Null
  $lines.Add('| ' + (($Columns | ForEach-Object { '---' }) -join ' | ') + ' |') | Out-Null
  foreach ($row in $Rows) {
    $values = foreach ($col in $Columns) {
      (($row.$col | Out-String).Trim() -replace '\|', '/' -replace "`r?`n", ' ')
    }
    $lines.Add('| ' + ($values -join ' | ') + ' |') | Out-Null
  }
  return ($lines -join [Environment]::NewLine)
}

function Get-NroServiceTargets {
  param([string]$Preset = '')
  $config = Get-NroConfig
  if ([string]::IsNullOrWhiteSpace($Preset)) { $Preset = Get-NroDefaultGamePreset }
  $available = @($config.gamePresets.PSObject.Properties.Name)
  if ($Preset -ne 'All' -and $Preset -notin $available) {
    throw "Unknown game preset '$Preset'. Choose All or one of: $($available -join ', ')"
  }
  $targets = New-Object System.Collections.Generic.List[object]
  foreach ($target in @($config.commonTargets)) {
    $targets.Add([pscustomobject]@{
      ServiceGroup = [string]$target.serviceGroup
      Service = [string]$target.service
      Target = [string]$target.target
      Kind = [string]$target.kind
    }) | Out-Null
  }
  $presetsToLoad = if ($Preset -eq 'All') { $available } else { @($Preset) }
  foreach ($presetName in $presetsToLoad) {
    $preset = $config.gamePresets.PSObject.Properties[$presetName].Value
    foreach ($target in @($preset)) {
      $targets.Add([pscustomobject]@{
        ServiceGroup = [string]$target.serviceGroup
        Service = [string]$target.service
        Target = [string]$target.target
        Kind = [string]$target.kind
      }) | Out-Null
    }
  }
  return @($targets | Group-Object ServiceGroup, Service, Target, Kind | ForEach-Object { $_.Group[0] })
}

function Get-NroServiceTargetInfo {
  param([Parameter(Mandatory=$true)][string]$Target)
  $normalized = $Target.Trim().ToLowerInvariant()
  $match = Get-NroServiceTargets | Where-Object { $_.Target.ToLowerInvariant() -eq $normalized } | Select-Object -First 1
  if ($match) { return $match }

  if ($normalized -match 'pvp\.net|riot|valorant|discord|steampowered|steamcommunity|epicgames') {
    return [pscustomobject]@{ ServiceGroup = 'Gaming'; Service = 'Inferred gaming route'; Target = $Target; Kind = 'Unknown' }
  }
  if ($normalized -match 'youtube|twitch') {
    return [pscustomobject]@{ ServiceGroup = 'Streaming'; Service = 'Inferred streaming route'; Target = $Target; Kind = 'Unknown' }
  }
  if ($normalized -match 'steam|epic') {
    return [pscustomobject]@{ ServiceGroup = 'Downloads/CDN'; Service = 'Inferred download/CDN route'; Target = $Target; Kind = 'Unknown' }
  }
  if ($normalized -match 'google|cloudflare|1\.1\.1\.1|1\.0\.0\.1|8\.8\.8\.8') {
    return [pscustomobject]@{ ServiceGroup = 'General'; Service = 'Inferred general route'; Target = $Target; Kind = 'Unknown' }
  }
  return [pscustomobject]@{ ServiceGroup = 'Other'; Service = 'Other'; Target = $Target; Kind = 'Unknown' }
}

function Add-NroServiceColumns {
  param(
    [Parameter(Mandatory=$true)]$Rows,
    [string]$TargetProperty = 'Target'
  )
  foreach ($row in $Rows) {
    $targetValue = ''
    if ($row.PSObject.Properties.Name -contains $TargetProperty) {
      $targetValue = [string]$row.$TargetProperty
    } elseif ($row.PSObject.Properties.Name -contains 'Hostname') {
      $targetValue = [string]$row.Hostname
    } elseif ($row.PSObject.Properties.Name -contains 'IP') {
      $targetValue = [string]$row.IP
    }
    $info = Get-NroServiceTargetInfo -Target $targetValue
    $props = [ordered]@{
      ServiceGroup = $info.ServiceGroup
      Service = $info.Service
    }
    foreach ($property in $row.PSObject.Properties) {
      $props[$property.Name] = $property.Value
    }
    [pscustomobject]$props
  }
}

function Get-NroComparisonSummary {
  param(
    [Parameter(Mandatory=$true)]$Rows,
    [string]$OverlayName = 'overlay'
  )
  $validRows = @($Rows | Where-Object { $_.AvgDeltaMs -ne $null -and $_.AvgDeltaMs -ne '' })
  $helped = @($validRows | Where-Object { [double]$_.AvgDeltaMs -le -5 }).Count
  $hurt = @($validRows | Where-Object { [double]$_.AvgDeltaMs -ge 5 }).Count
  $neutral = $validRows.Count - $helped - $hurt
  $averageDelta = $null
  if ($validRows.Count -gt 0) {
    $averageDelta = [Math]::Round(($validRows | Measure-Object AvgDeltaMs -Average).Average, 2)
  }

  $verdict = "$OverlayName was mixed or neutral."
  if ($helped -gt 0 -and $hurt -eq 0) {
    $verdict = "$OverlayName helped."
  } elseif ($helped -gt $hurt) {
    $verdict = "$OverlayName helped more targets than it hurt."
  } elseif ($hurt -gt $helped -and $helped -eq 0) {
    $verdict = "$OverlayName hurt."
  } elseif ($hurt -gt $helped) {
    $verdict = "$OverlayName hurt more targets than it helped."
  }

  [pscustomobject]@{
    OverlayName = $OverlayName
    ComparedTargets = $validRows.Count
    HelpedTargets = $helped
    HurtTargets = $hurt
    NeutralTargets = $neutral
    AverageDeltaMs = $averageDelta
    Verdict = $verdict
  }
}

function Get-NroServiceGroupComparison {
  param(
    [Parameter(Mandatory=$true)]$Rows,
    [string]$OverlayName = 'overlay'
  )
  $withGroups = Add-NroServiceColumns -Rows $Rows -TargetProperty 'Target'
  foreach ($group in ($withGroups | Group-Object ServiceGroup)) {
    $summary = Get-NroComparisonSummary -Rows $group.Group -OverlayName $OverlayName
    [pscustomobject]@{
      ServiceGroup = $group.Name
      ComparedTargets = $summary.ComparedTargets
      HelpedTargets = $summary.HelpedTargets
      HurtTargets = $summary.HurtTargets
      NeutralTargets = $summary.NeutralTargets
      AverageDeltaMs = $summary.AverageDeltaMs
      Verdict = $summary.Verdict
    }
  }
}

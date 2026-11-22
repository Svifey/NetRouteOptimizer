$script:NroProjectRoot = $PSScriptRoot
$script:NroVersion = '1.1.0'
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
  $cliStatus = ''
  $cliConnected = $null
  $adapterMatch = $false
  $warpCli = Get-Command 'warp-cli' -ErrorAction SilentlyContinue
  if (-not $warpCli) {
    $defaultCli = Join-Path $env:ProgramFiles 'Cloudflare\Cloudflare WARP\warp-cli.exe'
    if (Test-Path -LiteralPath $defaultCli) { $warpCli = Get-Command $defaultCli -ErrorAction SilentlyContinue }
  }
  if ($warpCli) {
    try {
      $cliStatus = ((& $warpCli.Source status 2>&1) | Out-String).Trim()
      if ($cliStatus -match 'Disconnected') { $cliConnected = $false }
      elseif ($cliStatus -match 'Connected') { $cliConnected = $true }
    } catch {}
  }
  try {
    $adapterMatch = [bool](Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { ($_.Name -match 'WARP|Cloudflare' -or $_.InterfaceDescription -match 'WARP|Cloudflare') -and $_.Status -eq 'Up' })
  } catch {}
  # warp-cli is authoritative when present; otherwise fall back to an Up WARP adapter.
  # A running WARP process alone does not mean the tunnel is connected.
  $active = if ($null -ne $cliConnected) { $cliConnected } else { $adapterMatch }
  [pscustomobject]@{
    AppearsActive = $active
    AdapterDetected = $adapterMatch
    CliStatus = $cliStatus
    Method = if ($null -ne $cliConnected) { 'warp-cli' } elseif ($warpCli) { 'adapter (warp-cli output not recognized)' } else { 'adapter' }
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
      $dns = Get-DnsClientServerAddress -InterfaceIndex $route.InterfaceIndex -AddressFamily IPv4 -ErrorAction Stop |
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
    WarpDetectionMethod = $warp.Method
  }
}

function Get-NroPingStats {
  # Pure helper: turns reply times into the summary every test uses.
  param(
    [AllowEmptyCollection()][double[]]$Times = @(),
    [Parameter(Mandatory=$true)][int]$Sent
  )
  $times = @($Times)
  $stats = $null
  if ($times.Count -gt 0) { $stats = $times | Measure-Object -Average -Minimum -Maximum }
  $jitter = $null
  if ($times.Count -gt 1) {
    $sum = 0.0
    for ($i = 1; $i -lt $times.Count; $i++) { $sum += [Math]::Abs($times[$i] - $times[$i - 1]) }
    $jitter = [Math]::Round($sum / ($times.Count - 1), 2)
  }
  [pscustomobject]@{
    Sent = $Sent
    Received = $times.Count
    LossPercent = if ($Sent -gt 0) { [Math]::Round((($Sent - $times.Count) / $Sent) * 100, 2) } else { 0 }
    MinMs = if ($stats) { [Math]::Round($stats.Minimum, 2) } else { $null }
    AvgMs = if ($stats) { [Math]::Round($stats.Average, 2) } else { $null }
    MaxMs = if ($stats) { [Math]::Round($stats.Maximum, 2) } else { $null }
    JitterMs = $jitter
  }
}

function Measure-NroTcpConnect {
  <#
    Fallback for servers that ignore ping: time the TCP handshake (SYN -> SYN/ACK),
    which is roughly one round trip. Returns the connect times in ms (successes only).
  #>
  param(
    [Parameter(Mandatory=$true)][string]$Target,
    [int]$Port = 443,
    [int]$Count = 5,
    [int]$TimeoutMs = 1500
  )
  $times = New-Object System.Collections.Generic.List[double]
  for ($i = 0; $i -lt $Count; $i++) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
      $sw = [System.Diagnostics.Stopwatch]::StartNew()
      $task = $client.ConnectAsync($Target, $Port)
      if ($task.Wait($TimeoutMs) -and $client.Connected) {
        $sw.Stop()
        $times.Add([Math]::Round($sw.Elapsed.TotalMilliseconds, 2)) | Out-Null
      } elseif ($i -eq 1 -and $times.Count -eq 0) {
        break   # two failures in a row: the port is closed or filtered
      }
    } catch {
      if ($i -ge 1 -and $times.Count -eq 0) { break }
    } finally {
      $client.Close()
    }
    Start-Sleep -Milliseconds 150
  }
  # Plain output (not ,array): callers collect it with @(...).
  return $times.ToArray()
}

function Send-NroIcmpEcho {
  # One ICMP echo. Returns the round-trip time in ms, or $null for no reply.
  # Throws if the target can't be resolved. Separate function so tests can mock it.
  param(
    [Parameter(Mandatory=$true)]$Pinger,
    [Parameter(Mandatory=$true)][string]$Target,
    [int]$TimeoutMs = 1000
  )
  $reply = $Pinger.Send($Target, $TimeoutMs, (New-Object byte[] 32))
  if ($reply -and $reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) { return [double]$reply.RoundtripTime }
  return $null
}

function Invoke-NroPingSummary {
  <#
    Fast ICMP ping using .NET (works the same on PowerShell 5.1 and 7):
    1 s timeout, ~5 pings per second. If the first pings all go unanswered the
    server is treated as "doesn't answer ping" and we stop early instead of
    waiting out every timeout. Then we try a TCP handshake on 443/80 so servers
    that block ping can still be measured.
  #>
  param(
    [Parameter(Mandatory=$true)][string]$Target,
    [int]$Count = 30,
    [int]$TimeoutMs = 1000,
    [int]$IntervalMs = 200,
    [int]$EarlyAbortAfter = 4,
    [switch]$NoTcpFallback
  )
  $times = New-Object System.Collections.Generic.List[double]
  $status = 'OK'
  $method = 'ICMP'
  $sent = 0
  $pinger = New-Object System.Net.NetworkInformation.Ping
  try {
    for ($i = 0; $i -lt $Count; $i++) {
      $sent++
      $rtt = $null
      try { $rtt = Send-NroIcmpEcho -Pinger $pinger -Target $Target -TimeoutMs $TimeoutMs } catch {
        # The useful message (e.g. "No such host is known") is the innermost one.
        $status = "Error: $($_.Exception.GetBaseException().Message)"
        break
      }
      if ($null -ne $rtt) {
        $times.Add($rtt) | Out-Null
        if ($i -lt $Count - 1) { Start-Sleep -Milliseconds $IntervalMs }
      } elseif ($times.Count -eq 0 -and $sent -ge $EarlyAbortAfter) {
        $status = 'NoReply'
        break
      }
    }
  } finally {
    $pinger.Dispose()
  }

  if ($times.Count -eq 0 -and -not $NoTcpFallback -and $status -notlike 'Error:*') {
    foreach ($port in 443, 80) {
      $tcp = @(Measure-NroTcpConnect -Target $Target -Port $port -Count ([Math]::Min(10, [Math]::Max(5, [int]($Count / 3)))))
      if ($tcp.Count -gt 0) {
        $stats = Get-NroPingStats -Times $tcp -Sent ([Math]::Min(10, [Math]::Max(5, [int]($Count / 3))))
        $stats | Add-Member -NotePropertyName Target -NotePropertyValue $Target
        $stats | Add-Member -NotePropertyName Status -NotePropertyValue "OK (no ping reply, measured TCP $port)"
        $stats | Add-Member -NotePropertyName Method -NotePropertyValue "TCP $port"
        return $stats
      }
    }
    $status = 'NoReply'
  }

  $result = Get-NroPingStats -Times $times.ToArray() -Sent $sent
  if ($status -eq 'NoReply') { $result.Sent = $Count; $result.LossPercent = 100 }
  $result | Add-Member -NotePropertyName Target -NotePropertyValue $Target
  $result | Add-Member -NotePropertyName Status -NotePropertyValue $status
  $result | Add-Member -NotePropertyName Method -NotePropertyValue $(if ($times.Count -gt 0) { $method } else { 'none' })
  return $result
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
    $ok = $group.Group | Where-Object { $_.Status -eq 'OK' -and $null -ne $_.Milliseconds -and $_.Milliseconds -ne '' }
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
  "tracert -d -w 500 -h $MaxHops $Target" | Out-File -LiteralPath $LogPath -Encoding UTF8
  tracert.exe -d -w 500 -h $MaxHops $Target | Out-File -LiteralPath $LogPath -Encoding UTF8 -Append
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

function Get-NroConfig {
  if ($script:NroConfigCache) { return $script:NroConfigCache }
  $configDir = Join-Path $script:NroProjectRoot 'config'
  $localPath = Join-Path $configDir 'targets.local.json'
  $defaultPath = Join-Path $configDir 'targets.json'
  # Use the personal override only if it exists and is not empty (Scoop creates empty persisted files).
  $useLocal = (Test-Path -LiteralPath $localPath) -and ((Get-Item -LiteralPath $localPath).Length -gt 2)
  $path = if ($useLocal) { $localPath } else { $defaultPath }
  if (-not (Test-Path -LiteralPath $path)) {
    throw "Target config not found: $defaultPath"
  }
  try {
    $config = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
  } catch {
    throw "Could not parse target config '$path': $($_.Exception.Message)"
  }
  if (-not $config.targets -or @($config.targets).Count -eq 0) {
    throw "Target config '$path' has no targets."
  }
  $script:NroConfigPath = $path
  $script:NroConfigCache = $config
  return $config
}

function Get-NroPresets {
  $path = Join-Path (Join-Path $script:NroProjectRoot 'config') 'presets.json'
  if (-not (Test-Path -LiteralPath $path)) { return @() }
  try {
    $data = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
  } catch {
    throw "Could not parse preset file '$path': $($_.Exception.Message)"
  }
  return @($data.presets)
}

function Get-NroSettingsPath {
  return (Join-Path (Join-Path $script:NroProjectRoot 'config') 'settings.local.json')
}

function Get-NroSelectedPresetId {
  $path = Get-NroSettingsPath
  if (-not (Test-Path -LiteralPath $path)) { return '' }
  try {
    $settings = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    return [string]$settings.Preset
  } catch {
    return ''
  }
}

function Set-NroSelectedPresetId {
  param([AllowEmptyString()][string]$PresetId)
  $path = Get-NroSettingsPath
  [ordered]@{ Preset = $PresetId } | ConvertTo-Json | Out-File -LiteralPath $path -Encoding UTF8
}

function Get-NroSelectedPreset {
  $id = Get-NroSelectedPresetId
  if ([string]::IsNullOrWhiteSpace($id)) { return $null }
  return (Get-NroPresets | Where-Object { $_.Id -eq $id } | Select-Object -First 1)
}

function ConvertTo-NroTarget {
  param($Item, [string]$DefaultGroup = 'Other')
  $target = ([string]$Item.Target).Trim()
  if ([string]::IsNullOrWhiteSpace($target)) { return }
  $kind = [string]$Item.Kind
  if ($kind -notin @('Hostname', 'IP')) {
    $parsed = $null
    $kind = if ([System.Net.IPAddress]::TryParse($target, [ref]$parsed)) { 'IP' } else { 'Hostname' }
  }
  [pscustomobject]@{
    ServiceGroup = if ($Item.ServiceGroup) { [string]$Item.ServiceGroup } else { $DefaultGroup }
    Service = if ($Item.Service) { [string]$Item.Service } else { $target }
    Target = $target
    Kind = $kind
  }
}

function Get-NroServiceTargets {
  $config = Get-NroConfig
  $base = @(foreach ($t in @($config.targets)) { ConvertTo-NroTarget -Item $t })
  $preset = Get-NroSelectedPreset
  if (-not $preset) { return $base }

  # A preset replaces the Gaming targets, but keeps Discord (voice chat matters for every game).
  $kept = @($base | Where-Object { $_.ServiceGroup -ne 'Gaming' -or $_.Service -match 'Discord' })
  $presetTargets = @(foreach ($t in @($preset.Targets)) { ConvertTo-NroTarget -Item $t -DefaultGroup 'Gaming' })
  return @($presetTargets + $kept)
}

function Get-NroDnsResolvers {
  $config = Get-NroConfig
  foreach ($r in @($config.dnsResolvers)) {
    if ([string]::IsNullOrWhiteSpace([string]$r.Server)) { continue }
    [pscustomobject]@{
      Provider = if ($r.Provider) { [string]$r.Provider } else { [string]$r.Server }
      Server = ([string]$r.Server).Trim()
    }
  }
}

function Get-NroServiceTargetInfo {
  param([Parameter(Mandatory=$true)][AllowEmptyString()][string]$Target)
  $normalized = $Target.Trim().ToLowerInvariant()
  $match = Get-NroServiceTargets | Where-Object { $_.Target.ToLowerInvariant() -eq $normalized } | Select-Object -First 1
  if ($match) { return $match }

  if ($normalized -match 'pvp\.net|riot|valorant|discord|steamserver|faceit|battle\.net|blizzard|ea\.com') {
    return [pscustomobject]@{ ServiceGroup = 'Gaming'; Service = 'Inferred gaming route'; Target = $Target; Kind = 'Unknown' }
  }
  if ($normalized -match 'youtube|twitch|netflix') {
    return [pscustomobject]@{ ServiceGroup = 'Streaming'; Service = 'Inferred streaming route'; Target = $Target; Kind = 'Unknown' }
  }
  if ($normalized -match 'steam|epic') {
    return [pscustomobject]@{ ServiceGroup = 'Downloads/CDN'; Service = 'Inferred download/CDN route'; Target = $Target; Kind = 'Unknown' }
  }
  if ($normalized -match 'google|cloudflare') {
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
  $validRows = @($Rows | Where-Object { $null -ne $_.AvgDeltaMs -and $_.AvgDeltaMs -ne '' })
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

function Test-NroIsAdmin {
  try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch {
    return $false
  }
}

# ---------------------------------------------------------------------------
# Change journal
# Every script that changes a setting records the exact "before" state here
# BEFORE applying the change. Undo-NetRouteChanges.ps1 reads these records and
# restores them. Records live in results\changes\ (git-ignored).
# ---------------------------------------------------------------------------

function Get-NroChangesRoot {
  $root = Join-Path $script:NroResultsRoot 'changes'
  New-Item -ItemType Directory -Path $root -Force | Out-Null
  return $root
}

function New-NroChangeRecord {
  param(
    [Parameter(Mandatory=$true)][ValidateSet('DnsServers','AdapterPowerManagement','AdapterAdvancedProperty')][string]$Type,
    [Parameter(Mandatory=$true)][string]$AdapterName,
    [Parameter(Mandatory=$true)][string]$Description,
    [Parameter(Mandatory=$true)]$Before,
    $After = $null
  )
  $id = (Get-Date -Format 'yyyyMMdd_HHmmss_fff') + '_' + $Type
  $record = [ordered]@{
    Id = $id
    Type = $Type
    AdapterName = $AdapterName
    Description = $Description
    CreatedAt = (Get-Date).ToString('s')
    Before = $Before
    After = $After
    Status = 'Pending'
    UndoneAt = $null
  }
  $path = Join-Path (Get-NroChangesRoot) "$id.json"
  $record | ConvertTo-Json -Depth 8 | Out-File -LiteralPath $path -Encoding UTF8
  return $path
}

function Set-NroChangeRecordStatus {
  param(
    [Parameter(Mandatory=$true)][string]$Path,
    [Parameter(Mandatory=$true)][ValidateSet('Applied','Failed','Cancelled','Undone','UndoFailed')][string]$Status,
    $After = $null
  )
  $record = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
  $record.Status = $Status
  if ($null -ne $After) { $record.After = $After }
  if ($Status -eq 'Undone') { $record.UndoneAt = (Get-Date).ToString('s') }
  $record | ConvertTo-Json -Depth 8 | Out-File -LiteralPath $Path -Encoding UTF8
}

function Get-NroChangeRecords {
  $root = Get-NroChangesRoot
  foreach ($file in (Get-ChildItem -LiteralPath $root -Filter '*.json' -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
    try {
      $record = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
      $record | Add-Member -NotePropertyName Path -NotePropertyValue $file.FullName -Force
      $record
    } catch {}
  }
}

function Get-NroPlainSummary {
  <#
    Turns decision.json into short plain-English findings for people who don't
    want to read tables. Pure function: no I/O.
  #>
  param([Parameter(Mandatory=$true)]$Decision)
  $inv = [Globalization.CultureInfo]::InvariantCulture
  $fmt = { param($v) if ($null -eq $v -or [string]$v -eq '') { '?' } else { ([double]$v).ToString('0.#', $inv) } }
  # Windows reports sub-millisecond replies as 0 ms.
  $fmtMs = { param($v) if ($null -ne $v -and [string]$v -ne '' -and [double]$v -lt 1) { 'under 1 ms' } else { "$(& $fmt $v) ms" } }
  $lines = New-Object System.Collections.Generic.List[string]

  if ($Decision.LocalLooksClean) {
    $lines.Add("Your PC and router look fine: $(& $fmtMs $Decision.GatewayAvgMs) to the router, $(& $fmt $Decision.GatewayLossPercent)% loss.") | Out-Null
  } elseif ($Decision.LocalNeedsAttention) {
    $lines.Add("Your home network needs attention: $(& $fmt $Decision.GatewayAvgMs) ms to the router, $(& $fmt $Decision.GatewayLossPercent)% loss, $(& $fmt $Decision.GatewayJitterMs) ms jitter. A healthy wired connection is about 1 ms with 0% loss.") | Out-Null
  } elseif ($null -ne $Decision.GatewayAvgMs) {
    $lines.Add("Your router answers in $(& $fmt $Decision.GatewayAvgMs) ms. Not bad, not perfect - Wi-Fi often looks like this.") | Out-Null
  }

  $issues = @($Decision.RouteIssues | Where-Object { $_ })
  $rotation = @($Decision.HighRotationServices | Where-Object { $_ })
  if ($Decision.RoutingBottleneck) {
    if ($issues.Count -gt 0) {
      $more = if ($issues.Count -gt 1) { " (+$($issues.Count - 1) more in the report)" } else { '' }
      $lines.Add("A route outside your home looks unhealthy: $($issues[0])$more.") | Out-Null
    } elseif ($rotation.Count -gt 0) {
      $lines.Add("Some services are routed badly outside your home. Same service, different route, very different ping: $($rotation[0]).") | Out-Null
    } else {
      $lines.Add('Some routes outside your home look unhealthy. See the route section of the report.') | Out-Null
    }
  } elseif ($Decision.Runs.Route) {
    $lines.Add('Routes to the tested services look healthy: no packet loss, no big spikes, no bad alternates.') | Out-Null
  }

  $noReply = @($Decision.NoReplyTargets | Where-Object { $_ })
  if ($noReply.Count -gt 0) {
    $lines.Add("Could not measure $($noReply -join ', '): no reply to ping or TCP. Many game servers block this; it does not mean they are down.") | Out-Null
  }
  $tcp = @($Decision.TcpMeasuredServices | Where-Object { $_ })
  if ($tcp.Count -gt 0) {
    $lines.Add("$($tcp -join ', ') ignored ping, so it was measured with a TCP handshake instead (about the same as ping).") | Out-Null
  }

  if ($Decision.DnsMatters) {
    $lines.Add("$($Decision.BestDnsProvider) DNS answered faster ($(& $fmt $Decision.BestDnsAvgMs) ms vs $(& $fmt $Decision.CurrentDnsAvgMs) ms for your current DNS). That speeds up logins and page loads, not in-match ping.") | Out-Null
  } elseif ($null -ne $Decision.CurrentDnsAvgMs) {
    $lines.Add("Your current DNS is fine ($(& $fmt $Decision.CurrentDnsAvgMs) ms).") | Out-Null
  }

  if ($Decision.WarpTested) {
    $delta = $Decision.GamingWarpAvgDeltaMs
    if ($null -ne $delta -and [double]$delta -le -5) {
      $lines.Add("Cloudflare WARP made gaming routes $(& $fmt ([Math]::Abs([double]$delta))) ms faster on average.") | Out-Null
    } elseif ($null -ne $delta -and [double]$delta -ge 5) {
      $lines.Add("Cloudflare WARP made gaming routes $(& $fmt $delta) ms slower on average. Keep it off for gaming.") | Out-Null
    } else {
      $lines.Add('Cloudflare WARP made no real difference for gaming.') | Out-Null
    }
  } else {
    $lines.Add('WARP was not tested. If routes look bad, try the WARP comparison - it is free.') | Out-Null
  }

  if ($Decision.WireGuardTested) {
    if ($Decision.WireGuardHelped) { $lines.Add('Your WireGuard VPS route beat your ISP route for at least one group.') | Out-Null }
    else { $lines.Add('Your WireGuard VPS route did not beat your ISP route.') | Out-Null }
  }
  return $lines.ToArray()
}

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
  try {
    $adapterMatch = [bool](Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'WARP|Cloudflare' -and $_.Status -eq 'Up' })
  } catch {}
  try {
    $processMatch = [bool](Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'warp|cloudflare' })
  } catch {}
  [pscustomobject]@{
    AppearsActive = ($adapterMatch -or $processMatch)
    AdapterDetected = $adapterMatch
    ProcessDetected = $processMatch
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
    WarpProcessDetected = $warp.ProcessDetected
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
  $targets = @(
    [pscustomobject]@{ ServiceGroup = 'Gaming'; Service = 'Valorant/Riot'; Target = 'glz-eu-1.eu.a.pvp.net'; Kind = 'Hostname' },
    [pscustomobject]@{ ServiceGroup = 'Gaming'; Service = 'Valorant/Riot'; Target = 'pd.eu.a.pvp.net'; Kind = 'Hostname' },
    [pscustomobject]@{ ServiceGroup = 'Gaming'; Service = 'Valorant/Riot'; Target = 'shared.eu.a.pvp.net'; Kind = 'Hostname' },
    [pscustomobject]@{ ServiceGroup = 'Gaming'; Service = 'Riot account/API'; Target = 'riotgames.com'; Kind = 'Hostname' },
    [pscustomobject]@{ ServiceGroup = 'Gaming'; Service = 'Discord voice/app'; Target = 'discord.com'; Kind = 'Hostname' },
    [pscustomobject]@{ ServiceGroup = 'Gaming'; Service = 'Previous good Riot/Cloudflare route'; Target = '172.64.153.46'; Kind = 'IP' },
    [pscustomobject]@{ ServiceGroup = 'Gaming'; Service = 'Previous bad Riot/Cloudflare route'; Target = '104.18.34.210'; Kind = 'IP' },
    [pscustomobject]@{ ServiceGroup = 'Streaming'; Service = 'YouTube'; Target = 'youtube.com'; Kind = 'Hostname' },
    [pscustomobject]@{ ServiceGroup = 'Streaming'; Service = 'Twitch'; Target = 'twitch.tv'; Kind = 'Hostname' },
    [pscustomobject]@{ ServiceGroup = 'General'; Service = 'Google'; Target = 'google.com'; Kind = 'Hostname' },
    [pscustomobject]@{ ServiceGroup = 'General'; Service = 'Cloudflare'; Target = 'cloudflare.com'; Kind = 'Hostname' },
    [pscustomobject]@{ ServiceGroup = 'General'; Service = 'Cloudflare DNS'; Target = '1.1.1.1'; Kind = 'IP' },
    [pscustomobject]@{ ServiceGroup = 'General'; Service = 'Cloudflare DNS secondary'; Target = '1.0.0.1'; Kind = 'IP' },
    [pscustomobject]@{ ServiceGroup = 'General'; Service = 'Google DNS'; Target = '8.8.8.8'; Kind = 'IP' },
    [pscustomobject]@{ ServiceGroup = 'Downloads/CDN'; Service = 'Steam store/CDN'; Target = 'store.steampowered.com'; Kind = 'Hostname' },
    [pscustomobject]@{ ServiceGroup = 'Downloads/CDN'; Service = 'Steam community'; Target = 'steamcommunity.com'; Kind = 'Hostname' },
    [pscustomobject]@{ ServiceGroup = 'Downloads/CDN'; Service = 'Epic Games'; Target = 'epicgames.com'; Kind = 'Hostname' },
    [pscustomobject]@{ ServiceGroup = 'Downloads/CDN'; Service = 'Epic store'; Target = 'store.epicgames.com'; Kind = 'Hostname' }
  )
  return $targets
}

function Get-NroServiceTargetInfo {
  param([Parameter(Mandatory=$true)][string]$Target)
  $normalized = $Target.Trim().ToLowerInvariant()
  $match = Get-NroServiceTargets | Where-Object { $_.Target.ToLowerInvariant() -eq $normalized } | Select-Object -First 1
  if ($match) { return $match }

  if ($normalized -match 'pvp\.net|riot|valorant|discord|172\.64\.153\.46|104\.18\.34\.210') {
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

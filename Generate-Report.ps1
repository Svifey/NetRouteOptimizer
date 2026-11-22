param(
  [string]$OutputName = 'NET_ROUTE_REPORT.md',
  # Ignore test runs older than this many hours (0 = use the latest run of each kind, however old).
  [int]$MaxAgeHours = 0
)

. "$PSScriptRoot\NetRouteCommon.ps1"

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

function Get-LatestRun {
  param([string]$Prefix)
  $cutoff = if ($MaxAgeHours -gt 0) { (Get-Date).AddHours(-$MaxAgeHours) } else { [datetime]::MinValue }
  Get-ChildItem -LiteralPath $script:NroResultsRoot -Directory -Filter "$Prefix`_*" -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -ge $cutoff } |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 1
}

function Import-CsvIfExists {
  param([string]$Path)
  if (Test-Path -LiteralPath $Path) { Import-Csv -LiteralPath $Path } else { @() }
}

function Read-JsonIfExists {
  param([string]$Path)
  if (Test-Path -LiteralPath $Path) {
    Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
  } else {
    $null
  }
}

function ConvertTo-NroDoubleOrNull {
  param($Value)
  if ($null -eq $Value) { return $null }
  $text = [string]$Value
  if ([string]::IsNullOrWhiteSpace($text)) { return $null }
  $number = 0.0
  if ([double]::TryParse($text, [ref]$number)) { return $number }
  return $null
}

function Get-ComparisonGroupRow {
  param(
    $Rows,
    [string]$ServiceGroup
  )
  $Rows | Where-Object { $_.ServiceGroup -eq $ServiceGroup } | Select-Object -First 1
}

function Test-ComparisonGroupHelped {
  param($Row)
  if (-not $Row) { return $false }
  $delta = ConvertTo-NroDoubleOrNull $Row.AverageDeltaMs
  if ($null -eq $delta) { return $false }
  return ($delta -le -5 -and [int]$Row.HelpedTargets -ge [int]$Row.HurtTargets)
}

function Test-ComparisonGroupHurt {
  param($Row)
  if (-not $Row) { return $false }
  $delta = ConvertTo-NroDoubleOrNull $Row.AverageDeltaMs
  if ($null -eq $delta) { return $false }
  return ($delta -ge 5 -or [int]$Row.HurtTargets -gt [int]$Row.HelpedTargets)
}

function Get-BestSetupForGroup {
  param(
    [string]$ServiceGroup,
    $WarpGroups,
    $WireGuardGroups
  )
  $warp = Get-ComparisonGroupRow -Rows $WarpGroups -ServiceGroup $ServiceGroup
  $wireguard = Get-ComparisonGroupRow -Rows $WireGuardGroups -ServiceGroup $ServiceGroup
  $warpDelta = if ($warp) { ConvertTo-NroDoubleOrNull $warp.AverageDeltaMs } else { $null }
  $wireguardDelta = if ($wireguard) { ConvertTo-NroDoubleOrNull $wireguard.AverageDeltaMs } else { $null }

  if ((Test-ComparisonGroupHelped $wireguard) -and ($null -eq $warpDelta -or $wireguardDelta -lt $warpDelta)) {
    return 'WireGuard VPS tunnel'
  }
  if (Test-ComparisonGroupHelped $warp) {
    return 'Cloudflare WARP'
  }
  return 'Normal internet'
}

function Get-RouteRowsWithGroups {
  param($Rows)
  foreach ($row in $Rows) {
    $group = ''
    $service = ''
    if ($row.PSObject.Properties.Name -contains 'ServiceGroup' -and -not [string]::IsNullOrWhiteSpace($row.ServiceGroup)) {
      $group = $row.ServiceGroup
      $service = $row.Service
    } else {
      $info = Get-NroServiceTargetInfo -Target $row.Hostname
      $group = $info.ServiceGroup
      $service = $info.Service
    }
    [pscustomobject]@{
      ServiceGroup = $group
      Service = $service
      Hostname = $row.Hostname
      IP = $row.IP
      AvgMs = $row.AvgMs
      MaxMs = $row.MaxMs
      JitterMs = $row.JitterMs
      LossPercent = $row.LossPercent
      Source = $row.Source
    }
  }
}

function Get-ServiceRouteSummary {
  param($Rows)
  $withGroups = Get-RouteRowsWithGroups -Rows $Rows
  foreach ($group in ($withGroups | Group-Object ServiceGroup)) {
    $ok = @($group.Group | Where-Object { $null -ne $_.AvgMs -and $_.AvgMs -ne '' })
    if ($ok.Count -eq 0) { continue }
    $avgStats = $ok | Measure-Object AvgMs -Average
    $maxStats = $ok | Measure-Object MaxMs -Maximum
    $jitterStats = $ok | Measure-Object JitterMs -Average
    [pscustomobject]@{
      ServiceGroup = $group.Name
      RoutesTested = $ok.Count
      AvgMs = [Math]::Round($avgStats.Average, 2)
      WorstMaxMs = [Math]::Round($maxStats.Maximum, 2)
      AvgJitterMs = [Math]::Round($jitterStats.Average, 2)
    }
  }
}

function Get-OverlayGroups {
  param(
    [string]$RunPath,
    [string]$SummaryFile,
    [string]$CompareFile,
    [string]$OverlayName
  )
  if (-not $RunPath) { return @() }
  $summaryPath = Join-Path $RunPath $SummaryFile
  if (Test-Path -LiteralPath $summaryPath) {
    return Import-Csv -LiteralPath $summaryPath
  }
  $comparePath = Join-Path $RunPath $CompareFile
  $compare = Import-CsvIfExists $comparePath
  if ($compare.Count -eq 0) { return @() }
  return Get-NroServiceGroupComparison -Rows $compare -OverlayName $OverlayName
}

$runRoot = New-NroRunDirectory -Prefix 'final_report'
$baselineRun = Get-LatestRun 'baseline'
$dnsRun = Get-LatestRun 'dns_benchmark'
$routeRun = Get-LatestRun 'route_benchmark'
$warpRun = Get-LatestRun 'warp_comparison'
$wireguardRun = Get-LatestRun 'wireguard_vps_comparison'
$noTunnelRun = Get-LatestRun 'no_tunnel_ping_audit'

$baselineContext = if ($baselineRun) { Read-JsonIfExists (Join-Path $baselineRun.FullName 'network_context.json') } else { $null }
$baselinePing = if ($baselineRun) { Import-CsvIfExists (Join-Path $baselineRun.FullName 'baseline_ping.csv') } else { @() }
$dnsSummary = if ($dnsRun) { Import-CsvIfExists (Join-Path $dnsRun.FullName 'dns_benchmark_summary.csv') } else { @() }
$routePingRaw = if ($routeRun) { Import-CsvIfExists (Join-Path $routeRun.FullName 'route_ping_summary.csv') } else { @() }
$routeRotation = if ($routeRun) { Import-CsvIfExists (Join-Path $routeRun.FullName 'route_rotation_analysis.csv') } else { @() }
$warpCompare = if ($warpRun) { Import-CsvIfExists (Join-Path $warpRun.FullName 'warp_comparison.csv') } else { @() }
$wireguardCompare = if ($wireguardRun) { Import-CsvIfExists (Join-Path $wireguardRun.FullName 'wireguard_comparison.csv') } else { @() }
$noTunnelSummary = if ($noTunnelRun) { Read-JsonIfExists (Join-Path $noTunnelRun.FullName 'summary.json') } else { $null }
$noTunnelBackground = if ($noTunnelRun) { Import-CsvIfExists (Join-Path $noTunnelRun.FullName 'background_network_processes.csv') } else { @() }
$noTunnelAdapterProps = if ($noTunnelRun) { Import-CsvIfExists (Join-Path $noTunnelRun.FullName 'adapter_advanced_properties.csv') } else { @() }

$routePing = Get-RouteRowsWithGroups -Rows $routePingRaw
$routeServiceSummary = Get-ServiceRouteSummary -Rows $routePing
$warpGroups = Get-OverlayGroups -RunPath $(if ($warpRun) { $warpRun.FullName } else { '' }) -SummaryFile 'warp_service_group_summary.csv' -CompareFile 'warp_comparison.csv' -OverlayName 'WARP'
$wireguardGroups = Get-OverlayGroups -RunPath $(if ($wireguardRun) { $wireguardRun.FullName } else { '' }) -SummaryFile 'wireguard_service_group_summary.csv' -CompareFile 'wireguard_comparison.csv' -OverlayName 'WireGuard/VPS'

$bestDns = $dnsSummary | Where-Object { $_.SuccessfulQueries -gt 0 } | Sort-Object {[double]$_.AvgMs} | Select-Object -First 1
$worstDns = $dnsSummary | Where-Object { $_.SuccessfulQueries -gt 0 } | Sort-Object {[double]$_.AvgMs} -Descending | Select-Object -First 1
$currentDnsRows = @($dnsSummary | Where-Object { $_.Provider -match 'Current DNS' -and $_.SuccessfulQueries -gt 0 })
$bestCurrentDns = $currentDnsRows | Sort-Object {[double]$_.AvgMs} | Select-Object -First 1

$bestRoute = $routePing | Where-Object { $_.AvgMs -ne '' } | Sort-Object {[double]$_.AvgMs} | Select-Object -First 1
$worstRoute = $routePing | Where-Object { $_.MaxMs -ne '' } | Sort-Object {[double]$_.MaxMs} -Descending | Select-Object -First 1
$jitterRoute = $routePing | Where-Object { $_.JitterMs -ne '' } | Sort-Object {[double]$_.JitterMs} -Descending | Select-Object -First 1

$gateway = if ($baselineContext) { $baselineContext.DefaultGateway } else { '' }
$gatewayPing = if ($gateway) { $baselinePing | Where-Object Target -eq $gateway | Select-Object -First 1 } else { $null }
$gatewayAvg = if ($gatewayPing) { ConvertTo-NroDoubleOrNull $gatewayPing.AvgMs } else { $null }
$gatewayLoss = if ($gatewayPing) { ConvertTo-NroDoubleOrNull $gatewayPing.LossPercent } else { $null }
$gatewayJitter = if ($gatewayPing) { ConvertTo-NroDoubleOrNull $gatewayPing.JitterMs } else { $null }
$localLooksClean = ($null -ne $gatewayAvg -and $gatewayAvg -le 5 -and $null -ne $gatewayLoss -and $gatewayLoss -eq 0)
$localNeedsAttention = ($null -ne $gatewayAvg -and $gatewayAvg -gt 10) -or ($null -ne $gatewayLoss -and $gatewayLoss -gt 0) -or ($null -ne $gatewayJitter -and $gatewayJitter -gt 5)

# A routing problem means a route is bad compared with ITSELF (loss, big spikes) or
# with OTHER ROUTES TO THE SAME SERVICE (rotation). Comparing different services is
# not a routing problem: a server in Europe is simply farther away than a local CDN.
$routeIssues = New-Object System.Collections.Generic.List[string]
foreach ($r in ($routeRotation | Where-Object { $_.RouteRotationRisk -eq 'High' })) {
  $routeIssues.Add("$($r.Service) ($($r.Hostname)): routes range from $($r.BestAvgMs) to $($r.WorstAvgMs) ms") | Out-Null
}
foreach ($r in $routePing) {
  $avg = ConvertTo-NroDoubleOrNull $r.AvgMs
  $max = ConvertTo-NroDoubleOrNull $r.MaxMs
  $loss = ConvertTo-NroDoubleOrNull $r.LossPercent
  if ($null -eq $avg) { continue }   # never answered: reported separately, not a spike
  if ($null -ne $loss -and $loss -ge 5) {
    $routeIssues.Add("$($r.Service) via $($r.IP): $loss% packet loss") | Out-Null
  } elseif ($r.ServiceGroup -eq 'Gaming' -and $null -ne $max -and ($max - $avg) -gt 60) {
    $routeIssues.Add("$($r.Service) via $($r.IP): spikes to $max ms (average $avg ms)") | Out-Null
  }
}
$routingBottleneck = ($routeIssues.Count -gt 0)

$noReplyTargets = @(
  @($baselinePing) + @($routePing) |
    Where-Object { [string]$_.AvgMs -eq '' -and $_.ServiceGroup -ne 'Local Network' } |
    ForEach-Object { if ($_.Hostname) { "$($_.Service) ($($_.Hostname))" } else { "$($_.Service) ($($_.Target))" } } |
    Select-Object -Unique
)
$tcpMeasured = @(
  @($baselinePing) + @($routePing) |
    Where-Object { [string]$_.Method -like 'TCP*' } |
    ForEach-Object { $_.Service } | Select-Object -Unique
)

$dnsMatters = $false
if ($bestDns -and $bestCurrentDns) {
  $bestDnsAvg = ConvertTo-NroDoubleOrNull $bestDns.AvgMs
  $currentDnsAvg = ConvertTo-NroDoubleOrNull $bestCurrentDns.AvgMs
  if ($null -ne $bestDnsAvg -and $null -ne $currentDnsAvg -and ($currentDnsAvg - $bestDnsAvg) -ge 15) { $dnsMatters = $true }
}

$gamingWarp = Get-ComparisonGroupRow -Rows $warpGroups -ServiceGroup 'Gaming'
$generalWarp = Get-ComparisonGroupRow -Rows $warpGroups -ServiceGroup 'General'
$streamingWarp = Get-ComparisonGroupRow -Rows $warpGroups -ServiceGroup 'Streaming'
$gamingWireGuard = Get-ComparisonGroupRow -Rows $wireguardGroups -ServiceGroup 'Gaming'
$generalWireGuard = Get-ComparisonGroupRow -Rows $wireguardGroups -ServiceGroup 'General'
$streamingWireGuard = Get-ComparisonGroupRow -Rows $wireguardGroups -ServiceGroup 'Streaming'

$warpHelped = (Test-ComparisonGroupHelped $gamingWarp) -or (Test-ComparisonGroupHelped $generalWarp) -or (Test-ComparisonGroupHelped $streamingWarp)
$warpHurt = (Test-ComparisonGroupHurt $gamingWarp) -and (Test-ComparisonGroupHurt $generalWarp)
$wireguardHelped = (Test-ComparisonGroupHelped $gamingWireGuard) -or (Test-ComparisonGroupHelped $generalWireGuard) -or (Test-ComparisonGroupHelped $streamingWireGuard)
$wireguardHurt = (Test-ComparisonGroupHurt $gamingWireGuard) -and (Test-ComparisonGroupHurt $generalWireGuard)

$finalAnswer = 'Use normal internet'
$finalReason = 'Normal internet remains the safest default until an overlay proves it is better.'
if ($localNeedsAttention) {
  $finalAnswer = 'Fix bufferbloat with QoS/SQM'
  $finalReason = 'The latest gateway sample showed local latency, jitter, or loss. Run the no-tunnel audit to separate bufferbloat from router/LAN instability, then fix it locally before chasing routes.'
} elseif ($warpHelped -and -not $warpHurt) {
  $finalAnswer = 'Use WARP if it beats normal route'
  $finalReason = 'WARP improved at least one important service group without broadly hurting the others.'
} elseif ($wireguardHelped -and -not $wireguardHurt) {
  $finalAnswer = 'Local network is clean; only routing overlay/ISP/VPS can improve further'
  $finalReason = 'The tested WireGuard/VPS route improved at least one important service group.'
} elseif ($routingBottleneck -and $warpGroups.Count -gt 0 -and -not $warpHelped -and $wireguardGroups.Count -eq 0) {
  $finalAnswer = 'Local network is clean; only routing overlay/ISP/VPS can improve further'
  $finalReason = 'Routing looks like the issue, and WARP did not clearly solve it. A cheap VPS tunnel is the next realistic ExitLag-lite test.'
} elseif ($dnsMatters -and -not $routingBottleneck) {
  $finalAnswer = 'Changing DNS is enough'
  $finalReason = 'DNS lookup time was materially better on another resolver and route evidence did not show a major tunnel-only problem.'
} elseif ($warpGroups.Count -gt 0 -and $wireguardGroups.Count -gt 0 -and -not $warpHelped -and -not $wireguardHelped) {
  $finalAnswer = 'No no-tunnel fix found'
  $finalReason = 'Normal, WARP, and the tested WireGuard path did not show a reliable improvement.'
}

if ($noTunnelSummary) {
  if ($noTunnelSummary.BufferbloatLikely -eq $true -or $noTunnelSummary.BufferbloatPossible -eq $true) {
    $finalAnswer = 'Fix bufferbloat with QoS/SQM'
    $finalReason = 'The no-tunnel audit found idle-to-loaded ping growth. Router-level SQM/QoS is the real fix for that.'
  } elseif ($noTunnelSummary.BackgroundTrafficFound -eq $true) {
    $finalAnswer = 'Close/disable background traffic before gaming'
    $finalReason = 'The no-tunnel audit found active background traffic candidates that can add jitter or spikes.'
  } elseif ($noTunnelSummary.DnsWorthChanging -eq $true) {
    $finalAnswer = 'Change DNS based on benchmark'
    $finalReason = 'DNS benchmark evidence shows another resolver is meaningfully faster than the current DNS.'
  } elseif ($noTunnelSummary.AdapterPowerSavingConcern -eq $true -or $noTunnelSummary.EeeConcern -eq $true) {
    $finalAnswer = 'Disable adapter power saving / EEE and retest'
    $finalReason = 'The active Ethernet adapter has power-saving or EEE settings worth A/B testing for latency stability.'
  } elseif ($warpHelped -and -not $warpHurt) {
    $finalAnswer = 'Use WARP if it beats normal route'
    $finalReason = 'No stronger local no-tunnel fix was found, and WARP evidence beats the normal route for at least one important group.'
  } elseif ($noTunnelSummary.EthernetStable -eq $true -and ($routingBottleneck -or $noTunnelSummary.RoutingOverlayStillNeeded -eq $true)) {
    $finalAnswer = 'Local network is clean; only routing overlay/ISP/VPS can improve further'
    $finalReason = 'The no-tunnel audit did not find a local bottleneck, while route evidence points outside the house.'
  } elseif ($noTunnelSummary.LocalCanImprove -eq 'No') {
    $finalAnswer = 'No no-tunnel fix found'
    $finalReason = 'The no-tunnel audit did not find a local DNS, background traffic, bufferbloat, or adapter issue likely to improve ping.'
  }
}

$bestGaming = Get-BestSetupForGroup -ServiceGroup 'Gaming' -WarpGroups $warpGroups -WireGuardGroups $wireguardGroups
$bestGeneral = Get-BestSetupForGroup -ServiceGroup 'General' -WarpGroups $warpGroups -WireGuardGroups $wireguardGroups
$bestStreaming = Get-BestSetupForGroup -ServiceGroup 'Streaming' -WarpGroups $warpGroups -WireGuardGroups $wireguardGroups
$bestDownload = Get-BestSetupForGroup -ServiceGroup 'Downloads/CDN' -WarpGroups $warpGroups -WireGuardGroups $wireguardGroups

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('# NetRouteOptimizer Decision Report') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')") | Out-Null
$lines.Add('Report folder: `' + $runRoot + '`') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Final Answer') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("**$finalAnswer**") | Out-Null
$lines.Add('') | Out-Null
$lines.Add($finalReason) | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Best Setup By Use') | Out-Null
$lines.Add('') | Out-Null
$lines.Add("| Use case | Best current setup |") | Out-Null
$lines.Add("| --- | --- |") | Out-Null
$lines.Add("| Gaming | $bestGaming |") | Out-Null
$lines.Add("| General browsing: Google, Cloudflare | $bestGeneral |") | Out-Null
$lines.Add("| Streaming: YouTube, Twitch | $bestStreaming |") | Out-Null
$lines.Add("| Downloads/CDN: Steam, Epic checks | $bestDownload |") | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Summary') | Out-Null
$lines.Add('') | Out-Null
if ($bestDns) { $lines.Add('- Best DNS in latest benchmark: ' + $bestDns.Provider + ' `' + $bestDns.Server + '` at ' + $bestDns.AvgMs + ' ms average.') | Out-Null }
if ($bestCurrentDns) { $lines.Add('- Best current adapter DNS result: ' + $bestCurrentDns.Provider + ' `' + $bestCurrentDns.Server + '` at ' + $bestCurrentDns.AvgMs + ' ms average.') | Out-Null }
if ($bestRoute) { $lines.Add("- Best route/IP: $($bestRoute.IP) from $($bestRoute.Hostname), $($bestRoute.AvgMs) ms average.") | Out-Null }
if ($worstRoute) { $lines.Add("- Worst max spike: $($worstRoute.IP) from $($worstRoute.Hostname), max $($worstRoute.MaxMs) ms.") | Out-Null }
if ($jitterRoute) { $lines.Add("- Worst jitter: $($jitterRoute.IP) from $($jitterRoute.Hostname), jitter $($jitterRoute.JitterMs) ms.") | Out-Null }
$lines.Add("- Routing outside the house looks like a bottleneck: $routingBottleneck") | Out-Null
$lines.Add("- DNS alone looks sufficient: $dnsMatters") | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Local Network Health') | Out-Null
$lines.Add('') | Out-Null
if ($baselineContext) {
  $lines.Add("- Active adapter: $($baselineContext.ActiveAdapter)") | Out-Null
  $lines.Add("- Link speed: $($baselineContext.LinkSpeed)") | Out-Null
  $lines.Add("- Default gateway: $($baselineContext.DefaultGateway)") | Out-Null
  $lines.Add("- DNS servers: $($baselineContext.DnsServers)") | Out-Null
  $lines.Add("- WARP appeared active during baseline: $($baselineContext.WarpAppearsActive)") | Out-Null
}
if ($gatewayPing) {
  $lines.Add("- Gateway ping: avg $($gatewayPing.AvgMs) ms, max $($gatewayPing.MaxMs) ms, loss $($gatewayPing.LossPercent)%, jitter $($gatewayPing.JitterMs) ms.") | Out-Null
}
if ($localLooksClean) {
  $lines.Add('- Local gateway looks clean at idle. That points away from local Ethernet/PC as the main idle-latency issue.') | Out-Null
} elseif ($localNeedsAttention) {
  $lines.Add('- Local gateway needs attention. Run the manual bufferbloat/load test before judging tunnels.') | Out-Null
} else {
  $lines.Add('- Local network status is inconclusive until a baseline run exists.') | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('## No Tunnel Optimization') | Out-Null
$lines.Add('') | Out-Null
if ($noTunnelSummary) {
  $lines.Add("- Latest no-tunnel audit: $($noTunnelRun.FullName)") | Out-Null
  $lines.Add("- Can local changes improve ping: $($noTunnelSummary.LocalCanImprove)") | Out-Null
  $lines.Add("- No-tunnel recommendation: $($noTunnelSummary.NoTunnelRecommendation)") | Out-Null
  $lines.Add("- Bufferbloat likely: $($noTunnelSummary.BufferbloatLikely)") | Out-Null
  $lines.Add("- Bufferbloat possible: $($noTunnelSummary.BufferbloatPossible)") | Out-Null
  $lines.Add("- Background apps causing traffic: $($noTunnelSummary.BackgroundTrafficFound)") | Out-Null
  if (-not [string]::IsNullOrWhiteSpace($noTunnelSummary.BackgroundTrafficCandidates)) {
    $lines.Add("- Background candidates: $($noTunnelSummary.BackgroundTrafficCandidates)") | Out-Null
  }
  $lines.Add("- DNS worth changing: $($noTunnelSummary.DnsWorthChanging)") | Out-Null
  if (-not [string]::IsNullOrWhiteSpace($noTunnelSummary.BestDnsServer)) {
    $lines.Add('- Best DNS evidence: ' + $noTunnelSummary.BestDnsProvider + ' `' + $noTunnelSummary.BestDnsServer + '` at ' + $noTunnelSummary.BestDnsAvgMs + ' ms average.') | Out-Null
  }
  $lines.Add("- Ethernet stable: $($noTunnelSummary.EthernetStable)") | Out-Null
  $lines.Add("- Adapter power saving concern: $($noTunnelSummary.AdapterPowerSavingConcern)") | Out-Null
  $lines.Add("- EEE/Green Ethernet concern: $($noTunnelSummary.EeeConcern)") | Out-Null
  $lines.Add("- Router/QoS is best next fix: $($noTunnelSummary.RouterQosBestNextFix)") | Out-Null
  $lines.Add("- Routing overlays still needed: $($noTunnelSummary.RoutingOverlayStillNeeded)") | Out-Null
  if ($noTunnelBackground.Count -gt 0) {
    $lines.Add('') | Out-Null
    $lines.Add('| Process | PID | Connections | Caution |') | Out-Null
    $lines.Add('| --- | ---: | ---: | --- |') | Out-Null
    foreach ($row in ($noTunnelBackground | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Caution) } | Select-Object -First 10)) {
      $lines.Add("| $($row.ProcessName) | $($row.PID) | $($row.Connections) | $($row.Caution) |") | Out-Null
    }
  }
  if ($noTunnelAdapterProps.Count -gt 0) {
    $lines.Add('') | Out-Null
    $lines.Add('| Adapter setting | Value | Recommendation |') | Out-Null
    $lines.Add('| --- | --- | --- |') | Out-Null
    foreach ($row in ($noTunnelAdapterProps | Where-Object { $_.Recommendation -ne 'LEAVE ALONE' } | Select-Object -First 10)) {
      $lines.Add("| $($row.DisplayName) | $($row.DisplayValue) | $($row.Recommendation) |") | Out-Null
    }
  }
} else {
  $lines.Add('No no-tunnel audit data found yet. Run `.\Run-NoTunnelPingAudit.ps1` or menu option 8.') | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('## DNS Results') | Out-Null
$lines.Add('') | Out-Null
if ($dnsSummary.Count -gt 0) {
  $lines.Add('| Resolver | Server | Avg | Max | Failed |') | Out-Null
  $lines.Add('| --- | --- | ---: | ---: | ---: |') | Out-Null
  foreach ($row in ($dnsSummary | Where-Object { $_.SuccessfulQueries -gt 0 } | Sort-Object {[double]$_.AvgMs})) {
    $lines.Add("| $($row.Provider) | $($row.Server) | $($row.AvgMs) ms | $($row.MaxMs) ms | $($row.FailedQueries) |") | Out-Null
  }
  if ($dnsMatters) {
    $lines.Add('') | Out-Null
    $lines.Add('DNS had a meaningful lookup-time difference in this run. It may help browsing, app startup, and CDN edge selection, but it still does not force in-game route quality by itself.') | Out-Null
  }
} else {
  $lines.Add('No DNS benchmark data found yet.') | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('## Route Results') | Out-Null
$lines.Add('') | Out-Null
if ($routeServiceSummary.Count -gt 0) {
  $lines.Add('| Group | Routes tested | Avg | Worst max | Avg jitter |') | Out-Null
  $lines.Add('| --- | ---: | ---: | ---: | ---: |') | Out-Null
  foreach ($row in ($routeServiceSummary | Sort-Object ServiceGroup)) {
    $lines.Add("| $($row.ServiceGroup) | $($row.RoutesTested) | $($row.AvgMs) ms | $($row.WorstMaxMs) ms | $($row.AvgJitterMs) ms |") | Out-Null
  }
  $lines.Add('') | Out-Null
  $lines.Add('| Group | Hostname | IP | Avg | Max | Jitter | Loss |') | Out-Null
  $lines.Add('| --- | --- | --- | ---: | ---: | ---: | ---: |') | Out-Null
  foreach ($row in ($routePing | Where-Object { $_.AvgMs -ne '' } | Sort-Object {[double]$_.AvgMs})) {
    $lines.Add("| $($row.ServiceGroup) | $($row.Hostname) | $($row.IP) | $($row.AvgMs) ms | $($row.MaxMs) ms | $($row.JitterMs) ms | $($row.LossPercent)% |") | Out-Null
  }
} else {
  $lines.Add('No route benchmark data found yet.') | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('## WARP Result') | Out-Null
$lines.Add('') | Out-Null
if ($warpGroups.Count -gt 0) {
  $lines.Add('| Group | Compared | Helped | Hurt | Neutral | Avg delta | Verdict |') | Out-Null
  $lines.Add('| --- | ---: | ---: | ---: | ---: | ---: | --- |') | Out-Null
  foreach ($row in $warpGroups) {
    $lines.Add("| $($row.ServiceGroup) | $($row.ComparedTargets) | $($row.HelpedTargets) | $($row.HurtTargets) | $($row.NeutralTargets) | $($row.AverageDeltaMs) ms | $($row.Verdict) |") | Out-Null
  }
} else {
  $lines.Add('No WARP comparison data found yet. Run `.\Run-WarpComparison.ps1` after the normal route benchmark.') | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('## WireGuard VPS Result') | Out-Null
$lines.Add('') | Out-Null
if ($wireguardGroups.Count -gt 0) {
  $lines.Add('| Group | Compared | Helped | Hurt | Neutral | Avg delta | Verdict |') | Out-Null
  $lines.Add('| --- | ---: | ---: | ---: | ---: | ---: | --- |') | Out-Null
  foreach ($row in $wireguardGroups) {
    $lines.Add("| $($row.ServiceGroup) | $($row.ComparedTargets) | $($row.HelpedTargets) | $($row.HurtTargets) | $($row.NeutralTargets) | $($row.AverageDeltaMs) ms | $($row.Verdict) |") | Out-Null
  }
} else {
  $lines.Add('No WireGuard/VPS comparison data found yet. This is the DIY ExitLag-lite step after WARP testing.') | Out-Null
}
$lines.Add('') | Out-Null
$lines.Add('## Practical Recommendations') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('- No-tunnel first pass: run the no-tunnel audit before changing adapters or DNS. It looks for bufferbloat, background traffic, DNS evidence, and adapter power saving issues.') | Out-Null
$lines.Add('- WARP: use it only if the WARP comparison improves the service group you care about. If Gaming improves but Downloads/CDN does not, use it for gaming sessions instead of leaving it on forever.') | Out-Null
$lines.Add('- WireGuard VPS: worth trying when WARP is mixed or bad but route tests show large differences between similar service/CDN IPs. Test cheap nearby locations first: Frankfurt, Amsterdam, Paris, Milan, London, or another low-latency peering hub.') | Out-Null
$lines.Add('- DNS: useful for lookup speed and sometimes CDN edge choice, but it is not an ExitLag replacement.') | Out-Null
$lines.Add('- SQM/QoS: use router-level SQM/QoS only if ping spikes under upload/download load. The toolkit does not start heavy downloads automatically.') | Out-Null
$lines.Add('- Mostly outside your house: likely when gateway ping is clean but game, Cloudflare or CDN routes have large spread, high max spikes, or route rotation.') | Out-Null
$lines.Add('- Do not touch: hosts file, IPv6, MTU, registry networking tweaks, firewall, Defender, anti-cheat services, or random optimizer tools.') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('## Optional ISP Evidence') | Out-Null
$lines.Add('') | Out-Null
$lines.Add('ISP escalation is not the main path for this project. `ISP_MESSAGE_TEMPLATE.md` remains only as optional evidence if you later want to show stable local gateway ping plus bad upstream route differences.') | Out-Null

$reportPath = Join-Path $runRoot $OutputName
($lines -join [Environment]::NewLine) | Out-File -LiteralPath $reportPath -Encoding UTF8 -Width 260
Copy-Item -LiteralPath $reportPath -Destination (Join-Path $script:NroResultsRoot 'LATEST_NET_ROUTE_REPORT.md') -Force

$decision = [ordered]@{
  GeneratedAt = (Get-Date).ToString('s')
  FinalAnswer = $finalAnswer
  FinalReason = $finalReason
  LocalLooksClean = [bool]$localLooksClean
  LocalNeedsAttention = [bool]$localNeedsAttention
  RoutingBottleneck = [bool]$routingBottleneck
  DnsMatters = [bool]$dnsMatters
  WarpTested = ($warpGroups.Count -gt 0)
  WarpHelped = [bool]$warpHelped
  WarpHurt = [bool]$warpHurt
  GamingWarpAvgDeltaMs = if ($gamingWarp) { ConvertTo-NroDoubleOrNull $gamingWarp.AverageDeltaMs } else { $null }
  WireGuardTested = ($wireguardGroups.Count -gt 0)
  WireGuardHelped = [bool]$wireguardHelped
  GatewayAvgMs = $gatewayAvg
  GatewayLossPercent = $gatewayLoss
  GatewayJitterMs = $gatewayJitter
  BestDnsProvider = if ($bestDns) { $bestDns.Provider } else { '' }
  BestDnsAvgMs = if ($bestDns) { ConvertTo-NroDoubleOrNull $bestDns.AvgMs } else { $null }
  CurrentDnsAvgMs = if ($bestCurrentDns) { ConvertTo-NroDoubleOrNull $bestCurrentDns.AvgMs } else { $null }
  RouteIssues = @($routeIssues | Select-Object -First 5)
  NoReplyTargets = $noReplyTargets
  TcpMeasuredServices = $tcpMeasured
  HighRotationServices = @($routeRotation | Where-Object { $_.RouteRotationRisk -eq 'High' } | ForEach-Object { "$($_.Service) ($($_.Hostname)): $($_.BestAvgMs)-$($_.WorstAvgMs) ms" })
  BestSetup = [ordered]@{ Gaming = $bestGaming; General = $bestGeneral; Streaming = $bestStreaming; Downloads = $bestDownload }
  Runs = [ordered]@{
    Baseline = if ($baselineRun) { $baselineRun.Name } else { '' }
    Dns = if ($dnsRun) { $dnsRun.Name } else { '' }
    Route = if ($routeRun) { $routeRun.Name } else { '' }
    Warp = if ($warpRun) { $warpRun.Name } else { '' }
    WireGuard = if ($wireguardRun) { $wireguardRun.Name } else { '' }
    NoTunnel = if ($noTunnelRun) { $noTunnelRun.Name } else { '' }
  }
}
Save-NroJson -Data $decision -Path (Join-Path $runRoot 'decision.json')
Copy-Item -LiteralPath (Join-Path $runRoot 'decision.json') -Destination (Join-Path $script:NroResultsRoot 'LATEST_DECISION.json') -Force

Write-Host "Generated report: $reportPath"
Write-Host "Final answer: $finalAnswer"

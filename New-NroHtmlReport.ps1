param(
  # Folder with test results. Defaults to .\results.
  [string]$ResultsRoot,
  # Open the report in the default browser when done.
  [switch]$Open
)

. "$PSScriptRoot\NetRouteCommon.ps1"
. "$PSScriptRoot\NetRouteHtml.ps1"

$ErrorActionPreference = 'Stop'
if (-not $ResultsRoot) { $ResultsRoot = $script:NroResultsRoot }
if (-not (Test-Path -LiteralPath $ResultsRoot)) {
  Write-Host "No results folder found at $ResultsRoot. Run a test first."
  exit 1
}

function Get-RunFolder {
  param([string]$Prefix)
  Get-ChildItem -LiteralPath $ResultsRoot -Directory -Filter "$Prefix`_*" -ErrorAction SilentlyContinue |
    Sort-Object Name -Descending | Select-Object -First 1
}

function Read-Csv {
  param($Run, [string]$Name)
  if (-not $Run) { return @() }
  $path = Join-Path $Run.FullName $Name
  if (Test-Path -LiteralPath $path) { return @(Import-Csv -LiteralPath $path) }
  return @()
}

function Read-Json {
  param([string]$Path)
  if (Test-Path -LiteralPath $Path) { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) }
  return $null
}

# ---------------------------------------------------------------- load data
$baselineRun = Get-RunFolder 'baseline'
$dnsRun = Get-RunFolder 'dns_benchmark'
$routeRun = Get-RunFolder 'route_benchmark'
$warpRun = Get-RunFolder 'warp_comparison'

$decision = Read-Json (Join-Path $ResultsRoot 'LATEST_DECISION.json')
$context = $null
foreach ($run in @($baselineRun, $routeRun, $dnsRun)) {
  if ($run -and -not $context) { $context = Read-Json (Join-Path $run.FullName 'network_context.json') }
}

$baseline = Read-Csv $baselineRun 'baseline_ping.csv'
$dns = Read-Csv $dnsRun 'dns_benchmark_summary.csv'
$routePing = Read-Csv $routeRun 'route_ping_summary.csv'
$rotation = Read-Csv $routeRun 'route_rotation_analysis.csv'
$warp = Read-Csv $warpRun 'warp_comparison.csv'
$monitorPath = Join-Path (Join-Path $ResultsRoot 'monitor') 'monitor_samples.csv'
$monitor = if (Test-Path -LiteralPath $monitorPath) { @(Import-Csv -LiteralPath $monitorPath) } else { @() }

if (-not $decision -and $baseline.Count -eq 0 -and $routePing.Count -eq 0 -and $monitor.Count -eq 0) {
  Write-Host 'Nothing to report yet. Run the Diagnose mode or at least one benchmark first.'
  exit 1
}

$gateway = if ($context) { [string]$context.DefaultGateway } else { '' }
$sections = New-Object System.Collections.Generic.List[string]

# ---------------------------------------------------------------- verdict
$verdictHtml = ''
if ($decision) {
  $status = Get-NroVerdictStatus $decision.FinalAnswer
  $findings = (Get-NroPlainSummary -Decision $decision | ForEach-Object { "<li>$(ConvertTo-NroHtml $_)</li>" }) -join ''
  $tiles = New-Object System.Collections.Generic.List[string]
  if ($null -ne $decision.GatewayAvgMs) {
    $routerValue = if ([double]$decision.GatewayAvgMs -lt 1) { '&lt;1 ms' } else { "$(Format-NroNum $decision.GatewayAvgMs) ms" }
    $tiles.Add("<div class=""tile""><div class=""k"">Router ping</div><div class=""v"">$routerValue</div><div class=""n"">$(Format-NroNum $decision.GatewayLossPercent)% loss &middot; $(Format-NroNum $decision.GatewayJitterMs) ms jitter</div></div>") | Out-Null
  }
  $gamingRows = @($baseline | Where-Object { $_.ServiceGroup -eq 'Gaming' -and $_.Service -notmatch 'Discord' -and $_.Target -ne $gateway } | Where-Object { $null -ne (ConvertTo-NroNumber $_.AvgMs) })
  if ($gamingRows.Count -gt 0) {
    $best = $gamingRows | Sort-Object { ConvertTo-NroNumber $_.AvgMs } | Select-Object -First 1
    $tiles.Add("<div class=""tile""><div class=""k"">Best game route</div><div class=""v"">$(Format-NroNum (ConvertTo-NroNumber $best.AvgMs)) ms</div><div class=""n"">$(ConvertTo-NroHtml $best.Service)</div></div>") | Out-Null
  }
  if ($null -ne $decision.CurrentDnsAvgMs) {
    $tiles.Add("<div class=""tile""><div class=""k"">Your DNS</div><div class=""v"">$(Format-NroNum $decision.CurrentDnsAvgMs) ms</div><div class=""n"">best: $(ConvertTo-NroHtml $decision.BestDnsProvider) $(Format-NroNum $decision.BestDnsAvgMs) ms</div></div>") | Out-Null
  }
  if ($decision.WarpTested -and $null -ne $decision.GamingWarpAvgDeltaMs) {
    $d = [double]$decision.GamingWarpAvgDeltaMs
    $sign = if ($d -gt 0) { '+' } else { '' }
    $tiles.Add("<div class=""tile""><div class=""k"">WARP for gaming</div><div class=""v"">$sign$(Format-NroNum $d) ms</div><div class=""n"">negative = faster with WARP</div></div>") | Out-Null
  }
  $verdictHtml = @"
<section class="panel verdict">
  <span class="badge $($status.Level)"><span aria-hidden="true">$($status.Icon)</span>$($status.Text)</span>
  <div class="answer">$(ConvertTo-NroHtml $decision.FinalAnswer)</div>
  <div class="sub">$(ConvertTo-NroHtml $decision.FinalReason)</div>
  <ul class="findings">$findings</ul>
  <div class="tiles">$($tiles -join '')</div>
</section>
"@
}

# ---------------------------------------------------------------- baseline
if ($baseline.Count -gt 0) {
  $dupServices = @($baseline | Group-Object Service | Where-Object Count -gt 1 | ForEach-Object Name)
  $rows = foreach ($r in $baseline) {
    $isGateway = ($gateway -and $r.Target -eq $gateway)
    [pscustomobject]@{
      Label = if ($isGateway) { 'Router (gateway)' } elseif ($dupServices -contains $r.Service) { "$($r.Service) - $($r.Target)" } else { "$($r.Service)" }
      Value = ConvertTo-NroNumber $r.AvgMs
      Max = ConvertTo-NroNumber $r.MaxMs
      Group = if ($isGateway) { 'Local' } else { $r.ServiceGroup }
      Note = if ([string]$r.Method -like 'TCP*') { "measured with $($r.Method) handshake (no ping reply) ($($r.Target))" } else { "$($r.LossPercent)% loss, jitter $($r.JitterMs) ms ($($r.Target))" }
      Missing = 'no reply to ping or TCP'
    }
  }
  $rows = @($rows | Sort-Object @{ Expression = { if ($_.Group -eq 'Local') { 0 } elseif ($null -eq $_.Value) { 2 } else { 1 } } }, @{ Expression = { $_.Value } })
  $groups = @($rows | ForEach-Object { $_.Group } | Select-Object -Unique)
  $chart = New-NroHBarChart -Rows $rows -AriaLabel 'Average ping per service'
  $table = New-NroHtmlTable -Rows $baseline -Columns @('ServiceGroup','Service','Target','AvgMs','MinMs','MaxMs','JitterMs','LossPercent') -Summary 'Show baseline table'
  $sections.Add(@"
<section class="panel">
  <h2>Ping per service</h2>
  <p class="sub">Average ping on your normal connection. The dark tick is the worst sample. Start at the top: if the router is slow, fix that first. Servers that ignore ping are measured with a TCP handshake (marked TCP); ones that answer neither are listed at the bottom.</p>
  $(New-NroLegend $groups)
  $chart
  $table
</section>
"@) | Out-Null
}

# ---------------------------------------------------------------- route spread
if ($routePing.Count -gt 0) {
  $spreadRows = foreach ($g in ($routePing | Group-Object Hostname)) {
    $pts = @($g.Group | Where-Object { $null -ne (ConvertTo-NroNumber $_.AvgMs) } | ForEach-Object { [pscustomobject]@{ Name = $_.IP; Value = ConvertTo-NroNumber $_.AvgMs } })
    if ($pts.Count -ge 2) {
      $first = $g.Group[0]
      [pscustomobject]@{ Label = $g.Name; Group = $first.ServiceGroup; Points = $pts; Spread = (($pts.Value | Measure-Object -Maximum).Maximum - ($pts.Value | Measure-Object -Minimum).Minimum) }
    }
  }
  $spreadRows = @($spreadRows | Sort-Object Spread -Descending)
  $groups = @($spreadRows | ForEach-Object { $_.Group } | Select-Object -Unique)
  $sections.Add(@"
<section class="panel">
  <h2>Route spread</h2>
  <p class="sub">Some hostnames resolve to several servers. Each dot is one route to the same service. A wide gap (25 ms or more) means DNS sometimes sends you down a bad path - that is outside your home and no Windows tweak fixes it.</p>
  $(if ($groups.Count) { New-NroLegend $groups })
  $(New-NroRouteSpreadChart -Rows $spreadRows)
  $(New-NroHtmlTable -Rows $rotation -Columns @('ServiceGroup','Service','Hostname','UniqueIPs','BestAvgMs','WorstAvgMs','AvgSpreadMs','RouteRotationRisk') -Summary 'Show route table')
</section>
"@) | Out-Null
}

# ---------------------------------------------------------------- WARP + DNS side by side
$pair = New-Object System.Collections.Generic.List[string]
if ($warp.Count -gt 0) {
  $rows = foreach ($r in $warp) {
    $delta = ConvertTo-NroNumber $r.AvgDeltaMs
    if ($null -ne $delta) {
      [pscustomobject]@{ Label = $r.Service; Value = [Math]::Abs($delta); Group = $r.ServiceGroup; Note = if ($delta -lt 0) { "WARP faster by $(Format-NroNum ([Math]::Abs($delta))) ms" } else { "WARP slower by $(Format-NroNum $delta) ms" }; Faster = ($delta -lt 0) }
    }
  }
  $faster = @($rows | Where-Object Faster | Sort-Object Value -Descending)
  $slower = @($rows | Where-Object { -not $_.Faster } | Sort-Object Value -Descending)
  $warpBody = ''
  if ($faster.Count) { $warpBody += '<p class="sub">Faster with WARP</p>' + (New-NroHBarChart -Rows $faster -AriaLabel 'Services faster with WARP') }
  if ($slower.Count) { $warpBody += '<p class="sub">Slower with WARP</p>' + (New-NroHBarChart -Rows $slower -AriaLabel 'Services slower with WARP') }
  $pair.Add(@"
<section class="panel">
  <h2>Normal vs Cloudflare WARP</h2>
  <p class="sub">Difference in average ping per service. Bars show how many ms faster or slower.</p>
  $warpBody
  $(New-NroHtmlTable -Rows $warp -Columns @('ServiceGroup','Service','NormalAvgMs','WarpAvgMs','AvgDeltaMs','NormalLoss','WarpLoss') -Summary 'Show WARP table')
</section>
"@) | Out-Null
}
if ($dns.Count -gt 0) {
  $rows = foreach ($r in ($dns | Where-Object { [int]$_.SuccessfulQueries -gt 0 })) {
    $isCurrent = $r.Provider -match 'Current'
    [pscustomobject]@{ Label = if ($isCurrent) { "$($r.Provider) (yours)" } else { $r.Provider }; Value = ConvertTo-NroNumber $r.AvgMs; Max = ConvertTo-NroNumber $r.MaxMs; Group = if ($isCurrent) { 'Local' } else { 'General' }; Note = $r.Server }
  }
  $rows = @($rows | Sort-Object Value)
  $pair.Add(@"
<section class="panel">
  <h2>DNS lookup time</h2>
  <p class="sub">Lower is better. DNS affects logins and loading, not in-match ping.</p>
  $(New-NroLegend -Groups @('Local','General') -Labels @{ Local = 'Your current DNS'; General = 'Public resolvers' })
  $(New-NroHBarChart -Rows $rows -AriaLabel 'DNS lookup time per resolver')
  $(New-NroHtmlTable -Rows $dns -Columns @('Provider','Server','AvgMs','MinMs','MaxMs','SuccessfulQueries','FailedQueries') -Summary 'Show DNS table')
</section>
"@) | Out-Null
}
foreach ($p in $pair) { $sections.Add($p) | Out-Null }

# ---------------------------------------------------------------- monitoring
if ($monitor.Count -gt 0) {
  $samples = foreach ($m in $monitor) {
    $t = [datetime]::MinValue
    $v = ConvertTo-NroNumber $m.AvgMs
    if ($null -ne $v -and [datetime]::TryParse($m.Timestamp, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$t)) {
      [pscustomobject]@{ Time = $t; Group = $m.ServiceGroup; Value = $v }
    }
  }
  $samples = @($samples)
  # One point per sample time per group: the group's average across its targets.
  $series = foreach ($g in ($samples | Group-Object Group)) {
    $points = foreach ($tg in ($g.Group | Group-Object { $_.Time.Ticks })) {
      [pscustomobject]@{ Time = $tg.Group[0].Time; Value = ($tg.Group | Measure-Object Value -Average).Average }
    }
    $name = switch ($g.Name) { 'Local' { 'Router' } 'Gaming' { 'Game servers' } 'General' { '1.1.1.1' } default { $g.Name } }
    [pscustomobject]@{ Name = $name; Group = $g.Name; Points = @($points) }
  }
  $series = @($series)
  $gamingSamples = @($samples | Where-Object Group -eq 'Gaming')
  $hours = @{}
  foreach ($hg in ($gamingSamples | Group-Object { $_.Time.Hour })) {
    $hours[[int]$hg.Name] = Get-NroMedian -Values ([double[]]@($hg.Group | ForEach-Object Value))
  }
  $peakNote = ''
  if ($hours.Count -ge 3) {
    $bestHour = $hours.GetEnumerator() | Sort-Object Value | Select-Object -First 1
    $worstHour = $hours.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1
    $diff = $worstHour.Value - $bestHour.Value
    $peakNote = "Best hour: $($bestHour.Key.ToString('00')):00 ($(Format-NroNum $bestHour.Value) ms). Worst hour: $($worstHour.Key.ToString('00')):00 ($(Format-NroNum $worstHour.Value) ms)."
    if ($diff -ge 20) { $peakNote += " A $(Format-NroNum $diff) ms swing by time of day usually means your ISP's links get congested at peak hours - strong evidence for a support ticket." }
  }
  # Measure-Object with a script block needs PowerShell 6+; compute the ticks first for 5.1.
  $span = (@($samples | ForEach-Object { $_.Time.Ticks }) | Measure-Object -Minimum -Maximum)
  $spanHours = [TimeSpan]::FromTicks([long]($span.Maximum - $span.Minimum)).TotalHours
  $sections.Add(@"
<section class="panel">
  <h2>Ping over time</h2>
  <p class="sub">$($samples.Count) samples over $(Format-NroNum $spanHours) hours. If the router line stays flat while game servers climb in the evening, the problem is your ISP, not your home.</p>
  $(New-NroLegend -Groups @($series | ForEach-Object { $_.Group }) -Labels @{ Local = 'Router'; Gaming = 'Game servers'; General = '1.1.1.1' })
  $(New-NroLineChart -Series $series)
</section>
<section class="panel">
  <h2>Game ping by hour of day</h2>
  <p class="sub">Median game-server ping for each hour you monitored. $(ConvertTo-NroHtml $peakNote)</p>
  $(New-NroHourChart -HourValues $hours -Group 'Gaming')
</section>
"@) | Out-Null
}

# ---------------------------------------------------------------- assemble
function New-ReportDocument {
  param([bool]$ShareSafe)
  $notice = if ($ShareSafe) {
    '<p class="notice">Share-safe copy: your public IP, router, current DNS servers and every private IP address are hidden. Public service addresses are kept so others can see what was tested.</p>'
  } else {
    '<p class="notice">This copy contains your public IP, router and DNS addresses. Share the <b>_share</b> version instead.</p>'
  }
  $preset = Get-NroSelectedPreset
  $profileText = if ($preset) { "$($preset.Game) - $($preset.Region)" } else { 'Default targets' }
  $generated = (Get-Date).ToString('yyyy-MM-dd HH:mm', $script:NroInv)
  $title = if ($ShareSafe) { 'NetRouteOptimizer report (share-safe)' } else { 'NetRouteOptimizer report' }
  $doc = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$title</title>
<style>$(Get-NroReportCss)</style>
</head>
<body>
<div class="viz-root">
<div class="wrap">
<header>
  <div><h1>$title</h1><div class="muted">$generated &middot; $(ConvertTo-NroHtml $profileText)</div></div>
  <button class="theme" type="button" onclick="var r=document.documentElement;r.dataset.theme=(r.dataset.theme==='dark'||(!r.dataset.theme&&matchMedia('(prefers-color-scheme: dark)').matches))?'light':'dark'">Light / dark</button>
</header>
$notice
$verdictHtml
$($sections -join "`n")
<footer>Generated by NetRouteOptimizer. Ping measures ICMP to the closest testable endpoint; some game servers do not answer ping. Compare several runs before deciding.</footer>
</div>
</div>
</body>
</html>
"@
  if ($ShareSafe) {
    $secrets = @{}
    if ($context) {
      foreach ($ip in ([string]$context.DnsServers -split ',\s*')) { if ($ip) { $secrets[$ip] = '[current DNS]' } }
    }
    foreach ($r in ($dns | Where-Object { $_.Provider -match 'Current' })) { if ($r.Server) { $secrets[[string]$r.Server] = '[current DNS]' } }
    if ($context) {
      # Set last so they win when the router is also the DNS server.
      foreach ($ip in ([string]$context.LocalIPv4 -split ',\s*')) { if ($ip) { $secrets[$ip] = '[this PC]' } }
      if ($context.DefaultGateway) { $secrets[[string]$context.DefaultGateway] = '[router]' }
      if ($context.PublicIp) { $secrets[[string]$context.PublicIp] = '[your public IP]' }
    }
    $doc = Protect-NroText -Text $doc -Secrets $secrets
  }
  return $doc
}

$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$fullPath = Join-Path $ResultsRoot "report_$stamp.html"
$sharePath = Join-Path $ResultsRoot "report_$stamp`_share.html"
$utf8 = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($fullPath, (New-ReportDocument -ShareSafe $false), $utf8)
[System.IO.File]::WriteAllText($sharePath, (New-ReportDocument -ShareSafe $true), $utf8)
Copy-Item -LiteralPath $fullPath -Destination (Join-Path $ResultsRoot 'LATEST_REPORT.html') -Force
Copy-Item -LiteralPath $sharePath -Destination (Join-Path $ResultsRoot 'LATEST_REPORT_share.html') -Force

Write-Host "HTML report: $fullPath"
Write-Host "Share-safe copy (IP addresses hidden): $sharePath"
if ($Open) {
  try { Start-Process $fullPath } catch { Write-Host 'Open the file above in your browser.' }
}

# HTML report helpers for NetRouteOptimizer.
# Pure functions only (no network, no Windows-only cmdlets) so they can be unit tested.
# Charts are inline SVG: the report is one self-contained file that works offline.

$script:NroInv = [Globalization.CultureInfo]::InvariantCulture

function Format-NroNum {
  # Always invariant: SVG coordinates and displayed numbers must use '.' as the
  # decimal separator, even on locales that use ','.
  param($Value, [string]$Format = '0.#')
  if ($null -eq $Value -or [string]$Value -eq '') { return '' }
  return ([double]$Value).ToString($Format, $script:NroInv)
}

function ConvertTo-NroNumber {
  # CSV values are written in the current culture; read them back the same way,
  # then fall back to invariant.
  param($Value)
  if ($null -eq $Value) { return $null }
  if ($Value -is [double] -or $Value -is [int] -or $Value -is [decimal]) { return [double]$Value }
  $text = ([string]$Value).Trim()
  if ($text -eq '') { return $null }
  $n = 0.0
  if ([double]::TryParse($text, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::CurrentCulture, [ref]$n)) { return $n }
  if ([double]::TryParse($text, [Globalization.NumberStyles]::Float, $script:NroInv, [ref]$n)) { return $n }
  return $null
}

function ConvertTo-NroHtml {
  param([AllowNull()][AllowEmptyString()]$Text)
  if ($null -eq $Text) { return '' }
  return [System.Net.WebUtility]::HtmlEncode([string]$Text)
}

function Get-NroShortLabel {
  param([string]$Text, [int]$Max = 30)
  if ($null -eq $Text) { return '' }
  if ($Text.Length -le $Max) { return $Text }
  return $Text.Substring(0, $Max - 1) + [char]0x2026
}

function Get-NroGroupClass {
  param([string]$Group)
  switch -Regex ($Group) {
    '^Gaming' { return 's1' }
    '^Streaming' { return 's2' }
    '^General' { return 's3' }
    '^Downloads' { return 's4' }
    '^(Local|Router|Gateway)' { return 's5' }
    default { return 's6' }
  }
}

function Test-NroPrivateIPv4 {
  param([string]$Address)
  $parsed = $null
  if (-not [System.Net.IPAddress]::TryParse($Address, [ref]$parsed)) { return $false }
  if ($parsed.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { return $false }
  $b = $parsed.GetAddressBytes()
  return ($b[0] -eq 10) -or
         ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) -or
         ($b[0] -eq 192 -and $b[1] -eq 168) -or
         ($b[0] -eq 100 -and $b[1] -ge 64 -and $b[1] -le 127) -or
         ($b[0] -eq 169 -and $b[1] -eq 254)
}

function Protect-NroText {
  <#
    Share-safe redaction. Replaces:
      - every exact secret passed in -Secrets (public IP, gateway, current DNS ...) with its label
      - every private / CGNAT / link-local IPv4 address with [local IP]
    Public service IPs (1.1.1.1, game servers) are left alone: they identify the
    service being tested, not the person.
  #>
  param(
    [Parameter(Mandatory=$true)][AllowEmptyString()][string]$Text,
    [hashtable]$Secrets = @{}
  )
  $result = $Text
  # Longest first so 10.0.0.10 is not partially replaced by 10.0.0.1.
  foreach ($key in ($Secrets.Keys | Where-Object { $_ } | Sort-Object { $_.Length } -Descending)) {
    $pattern = '(?<![\d.])' + [regex]::Escape([string]$key) + '(?![\d.])'
    $result = [regex]::Replace($result, $pattern, [string]$Secrets[$key])
  }
  $ipv4 = '(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])'
  $result = [regex]::Replace($result, $ipv4, {
    param($m)
    if (Test-NroPrivateIPv4 $m.Value) { '[local IP]' } else { $m.Value }
  })
  return $result
}

function Get-NroMedian {
  param([double[]]$Values)
  $sorted = @($Values | Sort-Object)
  if ($sorted.Count -eq 0) { return $null }
  $mid = [int][Math]::Floor($sorted.Count / 2)
  if ($sorted.Count % 2 -eq 1) { return $sorted[$mid] }
  return ($sorted[$mid - 1] + $sorted[$mid]) / 2
}

function Get-NroNiceMax {
  param([double]$Max)
  if ($Max -le 0) { return 10 }
  $exp = [Math]::Pow(10, [Math]::Floor([Math]::Log10($Max)))
  foreach ($m in 1, 2, 2.5, 5, 10) {
    if ($m * $exp -ge $Max) { return $m * $exp }
  }
  return 10 * $exp
}

function New-NroHBarChart {
  <#
    Horizontal bar chart. Rows: objects with Label, Value, Group, and optional Max and Note.
    One bar per row, a thin tick for Max (worst sample), value label at the bar end.
  #>
  param(
    [Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$Rows,
    [string]$Unit = 'ms',
    [string]$AriaLabel = 'Bar chart'
  )
  # Rows without a value are drawn as a labelled "no reply" line instead of disappearing.
  $rows = @($Rows | Where-Object { $null -ne $_.Value -or $_.Missing })
  $valued = @($rows | Where-Object { $null -ne $_.Value })
  if ($valued.Count -eq 0 -and $rows.Count -eq 0) { return '<p class="muted">No data.</p>' }
  $labelW = 230; $plotW = 500; $valueW = 90; $rowH = 26; $barH = 14; $top = 8; $axisH = 24
  $width = $labelW + $plotW + $valueW
  $height = $top + $rows.Count * $rowH + $axisH
  $maxValue = if ($valued.Count) { ($valued | ForEach-Object { if ($null -ne $_.Max) { [double]$_.Max } else { [double]$_.Value } } | Measure-Object -Maximum).Maximum } else { 10 }
  $scaleMax = Get-NroNiceMax $maxValue
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append("<svg class=""chart"" viewBox=""0 0 $width $height"" role=""img"" aria-label=""$(ConvertTo-NroHtml $AriaLabel)"">")
  foreach ($i in 0..4) {
    $x = $labelW + $plotW * $i / 4
    $tickValue = $scaleMax * $i / 4
    [void]$sb.Append("<line class=""grid"" x1=""$(Format-NroNum $x '0.#')"" x2=""$(Format-NroNum $x '0.#')"" y1=""$top"" y2=""$($height - $axisH)""/>")
    [void]$sb.Append("<text class=""axis"" x=""$(Format-NroNum $x '0.#')"" y=""$($height - 6)"" text-anchor=""middle"">$(Format-NroNum $tickValue '0.#')</text>")
  }
  [void]$sb.Append("<text class=""axis"" x=""$($labelW + $plotW)"" y=""$($height - 6)"" text-anchor=""end"" dx=""$valueW"">$Unit</text>")
  $i = 0
  foreach ($row in $rows) {
    $y = $top + $i * $rowH
    if ($null -eq $row.Value) {
      [void]$sb.Append("<g class=""mark""><title>$(ConvertTo-NroHtml "$($row.Label): $($row.Missing)")</title>")
      [void]$sb.Append("<rect class=""hit"" x=""0"" y=""$y"" width=""$width"" height=""$rowH""/>")
      [void]$sb.Append("<text class=""label"" x=""$($labelW - 10)"" y=""$($y + $rowH / 2 + 4)"" text-anchor=""end"">$(ConvertTo-NroHtml (Get-NroShortLabel $row.Label))</text>")
      [void]$sb.Append("<text class=""axis"" x=""$($labelW + 6)"" y=""$($y + $rowH / 2 + 4)"">$(ConvertTo-NroHtml $row.Missing)</text></g>")
      $i++
      continue
    }
    $value = [double]$row.Value
    $w = [Math]::Max(2, $plotW * $value / $scaleMax)
    $cls = Get-NroGroupClass $row.Group
    $tip = "$($row.Label): $(Format-NroNum $value) $Unit"
    if ($null -ne $row.Max) { $tip += ", worst $(Format-NroNum $row.Max) $Unit" }
    if ($row.Note) { $tip += " - $($row.Note)" }
    [void]$sb.Append("<g class=""mark""><title>$(ConvertTo-NroHtml $tip)</title>")
    [void]$sb.Append("<rect class=""hit"" x=""0"" y=""$y"" width=""$width"" height=""$rowH""/>")
    [void]$sb.Append("<text class=""label"" x=""$($labelW - 10)"" y=""$($y + $rowH / 2 + 4)"" text-anchor=""end"">$(ConvertTo-NroHtml (Get-NroShortLabel $row.Label))</text>")
    [void]$sb.Append("<rect class=""bar $cls"" x=""$labelW"" y=""$($y + ($rowH - $barH) / 2)"" width=""$(Format-NroNum $w '0.#')"" height=""$barH"" rx=""4""/>")
    if ($null -ne $row.Max -and [double]$row.Max -gt $value) {
      $mx = $labelW + $plotW * [double]$row.Max / $scaleMax
      [void]$sb.Append("<line class=""tick"" x1=""$(Format-NroNum $mx '0.#')"" x2=""$(Format-NroNum $mx '0.#')"" y1=""$($y + 5)"" y2=""$($y + $rowH - 5)""/>")
    }
    $valueText = if ($value -lt 1 -and $Unit -eq 'ms') { '&lt;1 ms' } else { "$(Format-NroNum $value) $Unit" }
    if ($row.Note -match 'TCP') { $valueText += ' TCP' }
    [void]$sb.Append("<text class=""value"" x=""$($labelW + $plotW + 8)"" y=""$($y + $rowH / 2 + 4)"">$valueText</text>")
    [void]$sb.Append('</g>')
    $i++
  }
  [void]$sb.Append('</svg>')
  return $sb.ToString()
}

function New-NroRouteSpreadChart {
  <#
    Dot-range chart: one row per hostname, one dot per resolved IP at its average ping.
    A long line between dots means the same service is sometimes routed badly.
    Rows: objects with Label, Group, Points (array of @{ Name; Value }).
  #>
  param([Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$Rows)
  $rows = @($Rows | Where-Object { @($_.Points).Count -gt 0 })
  if ($rows.Count -eq 0) { return '<p class="muted">No hostnames resolved to more than one route.</p>' }
  $labelW = 230; $plotW = 520; $valueW = 90; $rowH = 30; $top = 8; $axisH = 24
  $width = $labelW + $plotW + $valueW
  $height = $top + $rows.Count * $rowH + $axisH
  $maxValue = ($rows | ForEach-Object { $_.Points | ForEach-Object { [double]$_.Value } } | Measure-Object -Maximum).Maximum
  $scaleMax = Get-NroNiceMax $maxValue
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append("<svg class=""chart"" viewBox=""0 0 $width $height"" role=""img"" aria-label=""Route spread per hostname"">")
  foreach ($i in 0..4) {
    $x = $labelW + $plotW * $i / 4
    [void]$sb.Append("<line class=""grid"" x1=""$(Format-NroNum $x)"" x2=""$(Format-NroNum $x)"" y1=""$top"" y2=""$($height - $axisH)""/>")
    [void]$sb.Append("<text class=""axis"" x=""$(Format-NroNum $x)"" y=""$($height - 6)"" text-anchor=""middle"">$(Format-NroNum ($scaleMax * $i / 4))</text>")
  }
  $i = 0
  foreach ($row in $rows) {
    $y = $top + $i * $rowH + $rowH / 2
    $cls = Get-NroGroupClass $row.Group
    $values = @($row.Points | ForEach-Object { [double]$_.Value } | Sort-Object)
    $x1 = $labelW + $plotW * $values[0] / $scaleMax
    $x2 = $labelW + $plotW * $values[-1] / $scaleMax
    $spread = $values[-1] - $values[0]
    [void]$sb.Append("<text class=""label"" x=""$($labelW - 10)"" y=""$($y + 4)"" text-anchor=""end"">$(ConvertTo-NroHtml (Get-NroShortLabel $row.Label))</text>")
    [void]$sb.Append("<line class=""range"" x1=""$(Format-NroNum $x1)"" x2=""$(Format-NroNum $x2)"" y1=""$y"" y2=""$y""/>")
    foreach ($p in $row.Points) {
      $px = $labelW + $plotW * [double]$p.Value / $scaleMax
      [void]$sb.Append("<g class=""mark""><title>$(ConvertTo-NroHtml "$($row.Label) via $($p.Name): $(Format-NroNum $p.Value) ms")</title>")
      [void]$sb.Append("<circle class=""hit"" cx=""$(Format-NroNum $px)"" cy=""$y"" r=""10""/>")
      [void]$sb.Append("<circle class=""dot $cls"" cx=""$(Format-NroNum $px)"" cy=""$y"" r=""5""/></g>")
    }
    $spreadClass = if ($spread -ge 25) { 'value warn-text' } else { 'value' }
    [void]$sb.Append("<text class=""$spreadClass"" x=""$($labelW + $plotW + 8)"" y=""$($y + 4)"">+$(Format-NroNum $spread) ms</text>")
    $i++
  }
  [void]$sb.Append('</svg>')
  return $sb.ToString()
}

function New-NroLineChart {
  <#
    Time series chart. Series: objects with Name, Group, Points (array of @{ Time = [datetime]; Value }).
    One y axis (ms). Direct labels at the end of each line plus a legend.
  #>
  param([Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$Series)
  $series = @($Series | Where-Object { @($_.Points).Count -gt 0 })
  if ($series.Count -eq 0) { return '<p class="muted">No monitoring samples yet.</p>' }
  $left = 48; $right = 130; $plotW = 660; $plotH = 220; $top = 22; $axisH = 26
  $width = $left + $plotW + $right
  $height = $top + $plotH + $axisH
  $allPoints = @($series | ForEach-Object { $_.Points })
  $tMin = ($allPoints | ForEach-Object { $_.Time.Ticks } | Measure-Object -Minimum).Minimum
  $tMax = ($allPoints | ForEach-Object { $_.Time.Ticks } | Measure-Object -Maximum).Maximum
  if ($tMax -le $tMin) { $tMax = $tMin + [TimeSpan]::FromMinutes(1).Ticks }
  $vMax = Get-NroNiceMax (($allPoints | ForEach-Object { [double]$_.Value } | Measure-Object -Maximum).Maximum)
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append("<svg class=""chart"" viewBox=""0 0 $width $height"" role=""img"" aria-label=""Ping over time"">")
  foreach ($i in 0..4) {
    $y = $top + $plotH - $plotH * $i / 4
    [void]$sb.Append("<line class=""grid"" x1=""$left"" x2=""$($left + $plotW)"" y1=""$(Format-NroNum $y)"" y2=""$(Format-NroNum $y)""/>")
    [void]$sb.Append("<text class=""axis"" x=""$($left - 6)"" y=""$(Format-NroNum ($y + 4))"" text-anchor=""end"">$(Format-NroNum ($vMax * $i / 4))</text>")
  }
  foreach ($i in 0..4) {
    $t = [datetime]::new([long]($tMin + ($tMax - $tMin) * $i / 4))
    $x = $left + $plotW * $i / 4
    [void]$sb.Append("<text class=""axis"" x=""$(Format-NroNum $x)"" y=""$($height - 6)"" text-anchor=""middle"">$($t.ToString('ddd HH:mm', $script:NroInv))</text>")
  }
  [void]$sb.Append("<text class=""axis"" x=""$($left - 6)"" y=""10"" text-anchor=""end"">ms</text>")
  foreach ($s in $series) {
    $cls = Get-NroGroupClass $s.Group
    $pts = @($s.Points | Sort-Object { $_.Time })
    $coords = foreach ($p in $pts) {
      $x = $left + $plotW * ($p.Time.Ticks - $tMin) / ($tMax - $tMin)
      $y = $top + $plotH - $plotH * [double]$p.Value / $vMax
      "$(Format-NroNum $x '0.#'),$(Format-NroNum $y '0.#')"
    }
    [void]$sb.Append("<polyline class=""line $cls"" points=""$($coords -join ' ')""/>")
    foreach ($p in $pts) {
      $x = $left + $plotW * ($p.Time.Ticks - $tMin) / ($tMax - $tMin)
      $y = $top + $plotH - $plotH * [double]$p.Value / $vMax
      [void]$sb.Append("<g class=""mark""><title>$(ConvertTo-NroHtml "$($s.Name) at $($p.Time.ToString('ddd HH:mm', $script:NroInv)): $(Format-NroNum $p.Value) ms")</title><circle class=""hit"" cx=""$(Format-NroNum $x)"" cy=""$(Format-NroNum $y)"" r=""8""/><circle class=""pt $cls"" cx=""$(Format-NroNum $x)"" cy=""$(Format-NroNum $y)"" r=""3""/></g>")
    }
    $last = $pts[-1]
    $ly = $top + $plotH - $plotH * [double]$last.Value / $vMax
    [void]$sb.Append("<text class=""label"" x=""$($left + $plotW + 8)"" y=""$(Format-NroNum ($ly + 4))"">$(ConvertTo-NroHtml $s.Name)</text>")
  }
  [void]$sb.Append('</svg>')
  return $sb.ToString()
}

function New-NroHourChart {
  <#
    24 columns, one per hour of day: the median gaming ping in that hour.
    Hours with no samples are left empty (no bar), not drawn as zero.
    HourValues: hashtable hour(0-23) -> median ms.
  #>
  param([Parameter(Mandatory=$true)][hashtable]$HourValues, [string]$Group = 'Gaming')
  if ($HourValues.Count -eq 0) { return '<p class="muted">No monitoring samples yet.</p>' }
  $left = 48; $plotW = 720; $plotH = 160; $top = 10; $axisH = 26
  $width = $left + $plotW + 20
  $height = $top + $plotH + $axisH
  $vMax = Get-NroNiceMax (($HourValues.Values | Measure-Object -Maximum).Maximum)
  $colW = $plotW / 24
  $cls = Get-NroGroupClass $Group
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append("<svg class=""chart"" viewBox=""0 0 $width $height"" role=""img"" aria-label=""Median ping by hour of day"">")
  foreach ($i in 0..4) {
    $y = $top + $plotH - $plotH * $i / 4
    [void]$sb.Append("<line class=""grid"" x1=""$left"" x2=""$($left + $plotW)"" y1=""$(Format-NroNum $y)"" y2=""$(Format-NroNum $y)""/>")
    [void]$sb.Append("<text class=""axis"" x=""$($left - 6)"" y=""$(Format-NroNum ($y + 4))"" text-anchor=""end"">$(Format-NroNum ($vMax * $i / 4))</text>")
  }
  for ($h = 0; $h -lt 24; $h++) {
    $x = $left + $h * $colW
    if ($h % 3 -eq 0) {
      [void]$sb.Append("<text class=""axis"" x=""$(Format-NroNum ($x + $colW / 2))"" y=""$($height - 6)"" text-anchor=""middle"">$($h.ToString('00')):00</text>")
    }
    if ($HourValues.ContainsKey($h)) {
      $v = [double]$HourValues[$h]
      $bh = [Math]::Max(2, $plotH * $v / $vMax)
      [void]$sb.Append("<g class=""mark""><title>$($h.ToString('00')):00-$($h.ToString('00')):59 median $(Format-NroNum $v) ms</title>")
      [void]$sb.Append("<rect class=""hit"" x=""$(Format-NroNum $x)"" y=""$top"" width=""$(Format-NroNum $colW)"" height=""$plotH""/>")
      [void]$sb.Append("<rect class=""bar $cls"" x=""$(Format-NroNum ($x + 2))"" y=""$(Format-NroNum ($top + $plotH - $bh))"" width=""$(Format-NroNum ($colW - 4))"" height=""$(Format-NroNum $bh)"" rx=""4""/></g>")
    }
  }
  [void]$sb.Append('</svg>')
  return $sb.ToString()
}

function New-NroLegend {
  param([string[]]$Groups, [hashtable]$Labels = @{})
  $default = @{ Local = 'Router / your setup'; 'Downloads/CDN' = 'Downloads/CDN' }
  $items = foreach ($g in $Groups) {
    $text = if ($Labels.ContainsKey($g)) { $Labels[$g] } elseif ($default.ContainsKey($g)) { $default[$g] } else { $g }
    "<span class=""key""><span class=""swatch $(Get-NroGroupClass $g)""></span>$(ConvertTo-NroHtml $text)</span>"
  }
  return "<div class=""legend"">$($items -join '')</div>"
}

function New-NroHtmlTable {
  param(
    [Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$Rows,
    [Parameter(Mandatory=$true)][string[]]$Columns,
    [string]$Summary = 'Show table'
  )
  if (@($Rows).Count -eq 0) { return '' }
  $head = ($Columns | ForEach-Object { "<th>$(ConvertTo-NroHtml $_)</th>" }) -join ''
  $body = foreach ($r in $Rows) {
    $cells = foreach ($c in $Columns) { "<td>$(ConvertTo-NroHtml $r.$c)</td>" }
    "<tr>$($cells -join '')</tr>"
  }
  return "<details><summary>$(ConvertTo-NroHtml $Summary)</summary><div class=""tablewrap""><table><thead><tr>$head</tr></thead><tbody>$($body -join '')</tbody></table></div></details>"
}

function Get-NroVerdictStatus {
  # Maps the report's final answer to a status level for the header badge.
  param([string]$FinalAnswer)
  switch -Regex ($FinalAnswer) {
    'bufferbloat|background|power saving' { return @{ Level = 'serious'; Icon = '!'; Text = 'Fixable at home' } }
    'Use WARP|Changing DNS|Change DNS' { return @{ Level = 'good'; Icon = '&#10003;'; Text = 'Free fix found' } }
    'routing overlay|No no-tunnel fix' { return @{ Level = 'warning'; Icon = '&#9888;'; Text = 'Problem is outside your home' } }
    default { return @{ Level = 'good'; Icon = '&#10003;'; Text = 'No change needed' } }
  }
}

function Get-NroReportCss {
  return @'
.viz-root{color-scheme:light;--surface-0:#f4f4f2;--surface-1:#fcfcfb;--border:#dcdbd6;--text-primary:#0b0b0b;--text-secondary:#52514e;--text-muted:#77766f;--grid:#e6e5e0;
--s1:#2a78d6;--s2:#eb6834;--s3:#1baf7a;--s4:#eda100;--s5:#e87ba4;--s6:#6250d6;
--good:#0ca30c;--warning:#fab219;--serious:#ec835a;--critical:#d03b3b;}
@media (prefers-color-scheme:dark){:root:where(:not([data-theme="light"])) .viz-root{color-scheme:dark;--surface-0:#121211;--surface-1:#1a1a19;--border:#33332f;--text-primary:#f0efec;--text-secondary:#c3c2b7;--text-muted:#94938a;--grid:#2c2c29;
--s1:#3987e5;--s2:#d95926;--s3:#199e70;--s4:#c98500;--s5:#d55181;--s6:#9085e9;}}
:root[data-theme="dark"] .viz-root{color-scheme:dark;--surface-0:#121211;--surface-1:#1a1a19;--border:#33332f;--text-primary:#f0efec;--text-secondary:#c3c2b7;--text-muted:#94938a;--grid:#2c2c29;
--s1:#3987e5;--s2:#d95926;--s3:#199e70;--s4:#c98500;--s5:#d55181;--s6:#9085e9;}
*{box-sizing:border-box}
body{margin:0;background:var(--surface-0);}
.viz-root{background:var(--surface-0);color:var(--text-primary);font:14px/1.5 "Segoe UI",system-ui,sans-serif;padding:24px;min-height:100vh}
.wrap{max-width:1040px;margin:0 auto}
header{display:flex;justify-content:space-between;align-items:baseline;gap:16px;flex-wrap:wrap;margin-bottom:16px}
h1{font-size:20px;margin:0}h2{font-size:15px;margin:0 0 4px}
.muted{color:var(--text-muted)}.sub{color:var(--text-secondary);margin:0 0 12px;font-size:13px}
.panel{background:var(--surface-1);border:1px solid var(--border);border-radius:10px;padding:16px 18px;margin-bottom:14px}
.verdict{display:grid;grid-template-columns:1fr;gap:6px}
.badge{display:inline-flex;align-items:center;gap:6px;font-size:12px;font-weight:600;padding:2px 10px;border-radius:99px;border:1px solid currentColor;width:max-content}
.badge.good{color:var(--good)}.badge.warning{color:var(--warning)}.badge.serious{color:var(--serious)}.badge.critical{color:var(--critical)}
.answer{font-size:22px;font-weight:650;margin:2px 0}
.findings{margin:6px 0 0;padding-left:18px;color:var(--text-secondary)}
.tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:10px;margin-top:12px}
.tile{border:1px solid var(--border);border-radius:8px;padding:10px 12px}
.tile .k{font-size:12px;color:var(--text-muted)}.tile .v{font-size:20px;font-weight:650}.tile .n{font-size:12px;color:var(--text-secondary)}
.grid2{display:grid;grid-template-columns:1fr 1fr;gap:14px}@media(max-width:900px){.grid2{grid-template-columns:1fr}}
svg.chart{width:100%;height:auto;display:block;font-size:12px}
.grid{stroke:var(--grid);stroke-width:1}.axis{fill:var(--text-muted);font-size:11px}
.label{fill:var(--text-secondary)}.value{fill:var(--text-primary);font-variant-numeric:tabular-nums}.warn-text{fill:var(--text-primary);font-weight:700}
.bar.s1,.dot.s1,.pt.s1,.swatch.s1{fill:var(--s1);background:var(--s1)}.bar.s2,.dot.s2,.pt.s2,.swatch.s2{fill:var(--s2);background:var(--s2)}
.bar.s3,.dot.s3,.pt.s3,.swatch.s3{fill:var(--s3);background:var(--s3)}.bar.s4,.dot.s4,.pt.s4,.swatch.s4{fill:var(--s4);background:var(--s4)}
.bar.s5,.dot.s5,.pt.s5,.swatch.s5{fill:var(--s5);background:var(--s5)}.bar.s6,.dot.s6,.pt.s6,.swatch.s6{fill:var(--s6);background:var(--s6)}
.line{fill:none;stroke-width:2}.line.s1{stroke:var(--s1)}.line.s2{stroke:var(--s2)}.line.s3{stroke:var(--s3)}.line.s4{stroke:var(--s4)}.line.s5{stroke:var(--s5)}.line.s6{stroke:var(--s6)}
.dot,.pt{stroke:var(--surface-1);stroke-width:2}
.tick{stroke:var(--text-primary);stroke-width:2;stroke-linecap:round}.range{stroke:var(--text-muted);stroke-width:2;stroke-linecap:round}
.hit{fill:transparent}.mark:hover .bar,.mark:hover .dot,.mark:hover .pt{filter:brightness(1.15)}.mark:hover .hit{fill:var(--grid);fill-opacity:.5}
.legend{display:flex;gap:14px;flex-wrap:wrap;margin:0 0 8px;font-size:12px;color:var(--text-secondary)}
.key{display:inline-flex;align-items:center;gap:6px}.swatch{width:10px;height:10px;border-radius:3px;display:inline-block}
details{margin-top:8px}summary{cursor:pointer;color:var(--text-secondary);font-size:12px}
.tablewrap{overflow-x:auto}table{border-collapse:collapse;width:100%;font-size:12px;margin-top:6px;font-variant-numeric:tabular-nums}
th,td{text-align:left;padding:4px 8px;border-bottom:1px solid var(--border)}th{color:var(--text-muted);font-weight:600}
.notice{font-size:12px;color:var(--text-secondary);border-left:3px solid var(--border);padding-left:10px}
footer{font-size:12px;color:var(--text-muted);margin-top:18px}
button.theme{background:none;border:1px solid var(--border);color:var(--text-secondary);border-radius:6px;padding:3px 10px;cursor:pointer;font:inherit;font-size:12px}
'@
}

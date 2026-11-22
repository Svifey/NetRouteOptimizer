# Unit tests for shared logic: targets, presets, change journal, plain summary, redaction.
# Each test works on a temporary copy of the project so it never touches real config or results.

Describe 'Targets and presets' {
  BeforeAll {
    $source = Split-Path -Parent $PSScriptRoot
    $work = Join-Path ([System.IO.Path]::GetTempPath()) ("nro_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work | Out-Null
    Copy-Item -Path (Join-Path $source '*.ps1') -Destination $work
    Copy-Item -Path (Join-Path $source 'config') -Destination $work -Recurse
    Remove-Item -LiteralPath (Join-Path $work 'config/settings.local.json') -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $work 'config/targets.local.json') -ErrorAction SilentlyContinue
    . (Join-Path $work 'NetRouteCommon.ps1')
  }
  AfterAll {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
  }

  It 'loads the default targets' {
    $t = @(Get-NroServiceTargets)
    $t.Count | Should -BeGreaterThan 5
    @($t | Where-Object { $_.Target -eq '1.1.1.1' })[0].Kind | Should -Be 'IP'
    @($t | Where-Object { $_.Target -eq 'google.com' })[0].Kind | Should -Be 'Hostname'
  }

  It 'a preset replaces the gaming targets but keeps Discord' {
    Set-NroSelectedPresetId -PresetId 'fortnite-na'
    $gaming = @(Get-NroServiceTargets | Where-Object ServiceGroup -eq 'Gaming')
    @($gaming | Where-Object Target -like '*epicgames.com').Count | Should -Be 3
    @($gaming | Where-Object Service -match 'Discord').Count | Should -Be 1
    @($gaming | Where-Object Target -like '*pvp.net').Count | Should -Be 0
  }

  It 'an unknown preset id falls back to defaults' {
    Set-NroSelectedPresetId -PresetId 'does-not-exist'
    @(Get-NroServiceTargets | Where-Object Target -like '*pvp.net').Count | Should -BeGreaterThan 0
    Set-NroSelectedPresetId -PresetId ''
  }

  It 'infers service groups for unknown hostnames' {
    (Get-NroServiceTargetInfo -Target 'xyz.eu.a.pvp.net').ServiceGroup | Should -Be 'Gaming'
    (Get-NroServiceTargetInfo -Target 'something.example').ServiceGroup | Should -Be 'Other'
  }
}

Describe 'Change journal' {
  BeforeAll {
    $source = Split-Path -Parent $PSScriptRoot
    $work = Join-Path ([System.IO.Path]::GetTempPath()) ("nro_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work | Out-Null
    Copy-Item -Path (Join-Path $source '*.ps1') -Destination $work
    Copy-Item -Path (Join-Path $source 'config') -Destination $work -Recurse
    . (Join-Path $work 'NetRouteCommon.ps1')
  }
  AfterAll {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
  }

  It 'records the before state and tracks status' {
    $path = New-NroChangeRecord -Type 'DnsServers' -AdapterName 'Ethernet' -Description 'test' -Before ([ordered]@{ ServerAddresses = @('192.0.2.1', '192.0.2.2') })
    Test-Path -LiteralPath $path | Should -Be $true
    $r = @(Get-NroChangeRecords)[0]
    $r.Status | Should -Be 'Pending'
    @($r.Before.ServerAddresses).Count | Should -Be 2
    Set-NroChangeRecordStatus -Path $path -Status 'Applied'
    @(Get-NroChangeRecords)[0].Status | Should -Be 'Applied'
    Set-NroChangeRecordStatus -Path $path -Status 'Undone'
    $done = @(Get-NroChangeRecords)[0]
    $done.Status | Should -Be 'Undone'
    $done.UndoneAt | Should -Not -BeNullOrEmpty
  }

  It 'keeps a single DNS server as a list' {
    $path = New-NroChangeRecord -Type 'DnsServers' -AdapterName 'Ethernet' -Description 'one' -Before ([ordered]@{ ServerAddresses = @('192.0.2.9') })
    $r = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    @($r.Before.ServerAddresses)[0] | Should -Be '192.0.2.9'
  }
}

Describe 'Plain summary' {
  BeforeAll {
    $source = Split-Path -Parent $PSScriptRoot
    . (Join-Path $source 'NetRouteCommon.ps1')
    $decision = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures/results/LATEST_DECISION.json') -Raw | ConvertFrom-Json
  }

  It 'explains the fixture verdict in plain words' {
    $lines = @(Get-NroPlainSummary -Decision $decision)
    ($lines -join ' ') | Should -Match 'router look fine'
    ($lines -join ' ') | Should -Match 'routed badly'
    ($lines -join ' ') | Should -Match 'WARP made gaming routes 27.2 ms faster'
  }

  It 'says when WARP was not tested' {
    $copy = $decision | ConvertTo-Json -Depth 5 | ConvertFrom-Json
    $copy.WarpTested = $false
    (@(Get-NroPlainSummary -Decision $copy) -join ' ') | Should -Match 'WARP was not tested'
  }
}

Describe 'HTML helpers' {
  BeforeAll {
    $source = Split-Path -Parent $PSScriptRoot
    . (Join-Path $source 'NetRouteCommon.ps1')
    . (Join-Path $source 'NetRouteHtml.ps1')
  }

  It 'redacts private addresses and secrets but keeps public service IPs' {
    $text = 'gw 192.168.1.1, pc 10.0.0.15, cgnat 100.70.1.2, pub 203.0.113.77, dns 1.1.1.1, game 104.160.141.3'
    $out = Protect-NroText -Text $text -Secrets @{ '203.0.113.77' = '[your public IP]' }
    $out | Should -Not -Match '192\.168|10\.0\.0\.15|100\.70|203\.0\.113\.77'
    $out | Should -Match '1\.1\.1\.1'
    $out | Should -Match '104\.160\.141\.3'
    $out | Should -Match '\[your public IP\]'
  }

  It 'does not partially replace a longer address' {
    $out = Protect-NroText -Text 'a 8.8.8.80 b 8.8.8.8' -Secrets @{ '8.8.8.8' = '[x]' }
    $out | Should -Be 'a 8.8.8.80 b [x]'
  }

  It 'formats numbers with a dot even on comma-decimal cultures' -Skip:($PSVersionTable.PSVersion.Major -lt 6) {
    $old = [System.Globalization.CultureInfo]::CurrentCulture
    try {
      [System.Globalization.CultureInfo]::CurrentCulture = 'de-DE'
      Format-NroNum 1234.5 | Should -Be '1234.5'
      ConvertTo-NroNumber '12,5' | Should -Be 12.5
    } finally {
      [System.Globalization.CultureInfo]::CurrentCulture = $old
    }
  }

  It 'builds an SVG bar chart and escapes labels' {
    $svg = New-NroHBarChart -Rows @([pscustomobject]@{ Label = '<b>x</b>'; Value = 10; Group = 'Gaming' })
    $svg | Should -Match '^<svg'
    $svg | Should -Match '&lt;b&gt;'
  }

  It 'computes medians' {
    Get-NroMedian -Values @(5, 1, 3) | Should -Be 3
    Get-NroMedian -Values @(4, 1, 3, 2) | Should -Be 2.5
  }
}

Describe 'Report pipeline on sample data' {
  BeforeAll {
    $source = Split-Path -Parent $PSScriptRoot
    $work = Join-Path ([System.IO.Path]::GetTempPath()) ("nro_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work | Out-Null
    Copy-Item -Path (Join-Path $source '*.ps1') -Destination $work
    Copy-Item -Path (Join-Path $source 'config') -Destination $work -Recurse
    Copy-Item -Path (Join-Path $PSScriptRoot 'fixtures/results') -Destination (Join-Path $work 'results') -Recurse
    Remove-Item -LiteralPath (Join-Path $work 'results/LATEST_DECISION.json')
    & (Join-Path $work 'Generate-Report.ps1') *> $null
    & (Join-Path $work 'New-NroHtmlReport.ps1') *> $null
    $decision = Get-Content -LiteralPath (Join-Path $work 'results/LATEST_DECISION.json') -Raw | ConvertFrom-Json
    $full = Get-Content -LiteralPath (Join-Path $work 'results/LATEST_REPORT.html') -Raw
    $share = Get-Content -LiteralPath (Join-Path $work 'results/LATEST_REPORT_share.html') -Raw
  }
  AfterAll {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
  }

  It 'reaches the expected verdict' {
    $decision.FinalAnswer | Should -Be 'Use WARP if it beats normal route'
    $decision.RoutingBottleneck | Should -Be $true
    $decision.LocalLooksClean | Should -Be $true
  }

  It 'renders every section' {
    foreach ($h in 'Ping per service', 'Route spread', 'Normal vs Cloudflare WARP', 'DNS lookup time', 'Ping over time', 'Game ping by hour of day') {
      $full | Should -Match ([regex]::Escape($h))
    }
  }

  It 'hides personal addresses in the share-safe copy' {
    $full | Should -Match '192\.168\.1\.1'
    $share | Should -Not -Match '192\.168\.'
    $share | Should -Not -Match '203\.0\.113\.53'
    $share | Should -Match '\[current DNS\]'
  }
}

Describe 'Fast pinger' {
  BeforeAll {
    $source = Split-Path -Parent $PSScriptRoot
    . (Join-Path $source 'NetRouteCommon.ps1')
  }

  It 'summarises reply times' {
    $s = Get-NroPingStats -Times @(10, 12, 11, 30) -Sent 5
    $s.Received | Should -Be 4
    $s.LossPercent | Should -Be 20
    $s.AvgMs | Should -Be 15.75
    $s.MaxMs | Should -Be 30
    $s.JitterMs | Should -Be 7.33
  }

  It 'stops early when a server never answers, then falls back to TCP' {
    # Count calls ourselves: Assert-MockCalled can resolve to the Pester 3 that ships with Windows.
    $script:pings = 0
    Mock Send-NroIcmpEcho { $script:pings++; $null }
    Mock Measure-NroTcpConnect { if ($Port -eq 443) { 20.0, 22.0, 21.0, 23.0, 24.0 } }
    $r = Invoke-NroPingSummary -Target 'game.example' -Count 30
    $script:pings | Should -Be 4
    $r.Method | Should -Be 'TCP 443'
    $r.AvgMs | Should -Be 22
    $r.Status | Should -Match 'no ping reply'
  }

  It 'reports NoReply when neither ping nor TCP answers' {
    Mock Send-NroIcmpEcho { $null }
    Mock Measure-NroTcpConnect { }
    $r = Invoke-NroPingSummary -Target 'silent.example' -Count 30
    $r.Status | Should -Be 'NoReply'
    $r.Method | Should -Be 'none'
    $r.LossPercent | Should -Be 100
    $r.AvgMs | Should -BeNullOrEmpty
  }

  It 'does not stop early once a server has answered' {
    $script:n = 0
    Mock Send-NroIcmpEcho { $script:n++; if ($script:n -le 2) { 5.0 } else { $null } }
    $r = Invoke-NroPingSummary -Target 'flaky.example' -Count 8 -IntervalMs 0
    $script:n | Should -Be 8
    $r.Received | Should -Be 2
    $r.LossPercent | Should -Be 75
  }

  It 'gives a readable error for an unknown hostname' {
    Mock Send-NroIcmpEcho { throw (New-Object System.Management.Automation.MethodInvocationException 'outer', (New-Object System.Net.Sockets.SocketException 11001)) }
    $r = Invoke-NroPingSummary -Target 'nope.invalid' -Count 5 -NoTcpFallback
    $r.Status | Should -Match '^Error: '
    $r.Status | Should -Not -Match 'outer'
  }
}

Describe 'Report on a healthy connection (anonymised real run)' {
  BeforeAll {
    $source = Split-Path -Parent $PSScriptRoot
    $work = Join-Path ([System.IO.Path]::GetTempPath()) ("nro_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work | Out-Null
    Copy-Item -Path (Join-Path $source '*.ps1') -Destination $work
    Copy-Item -Path (Join-Path $source 'config') -Destination $work -Recurse
    Copy-Item -Path (Join-Path $PSScriptRoot 'fixtures/healthy') -Destination (Join-Path $work 'results') -Recurse
    & (Join-Path $work 'Generate-Report.ps1') *> $null
    & (Join-Path $work 'New-NroHtmlReport.ps1') *> $null
    . (Join-Path $work 'NetRouteCommon.ps1')
    $decision = Get-Content -LiteralPath (Join-Path $work 'results/LATEST_DECISION.json') -Raw | ConvertFrom-Json
    $summary = (@(Get-NroPlainSummary -Decision $decision) -join ' ')
    $full = Get-Content -LiteralPath (Join-Path $work 'results/LATEST_REPORT.html') -Raw
    $share = Get-Content -LiteralPath (Join-Path $work 'results/LATEST_REPORT_share.html') -Raw
  }
  AfterAll {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
  }

  It 'does not raise a false routing alarm just because Twitch is farther than Steam' {
    $decision.RoutingBottleneck | Should -Be $false
    $summary | Should -Match 'Routes to the tested services look healthy'
  }

  It 'says "under 1 ms" instead of "0 ms" for the router' {
    $summary | Should -Match 'under 1 ms to the router'
    $full | Should -Match '&lt;1 ms'
  }

  It 'names servers that could not be measured instead of dropping them' {
    @($decision.NoReplyTargets) -join ' ' | Should -Match 'Fortnite Middle East'
    $summary | Should -Match 'Could not measure'
    $full | Should -Match 'no reply to ping or TCP'
  }

  It 'labels the router as [router] even when it is also the DNS server' {
    $share | Should -Match '\[router\]'
    $share | Should -Not -Match '192\.168\.'
  }
}

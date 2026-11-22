# Changelog

## 1.1.0 - unreleased

### Added
- **Diagnose mode** (`Run-Diagnose.ps1`, menu option D): runs baseline, DNS, routes and optionally WARP in order, then prints one plain-English answer and opens the HTML report. `-Quick` for a faster, less precise run.
- **HTML report** (`New-NroHtmlReport.ps1`, option 14): one self-contained offline file with charts for ping per service, route spread, WARP vs normal, DNS and monitoring. Light and dark mode, hover tooltips, and a table under every chart.
- **Share-safe report copy**: `_share.html` hides your public IP, router, current DNS and every private/CGNAT address, and keeps public service addresses.
- **Time-of-day monitor** (`Start-NroMonitor.ps1`, option 13): a light sample every N minutes; the report shows ping over time and median game ping per hour. `-Once` for scheduled tasks.
- **Game presets** (`Set-NroGamePreset.ps1`, option 12): Valorant (EU/NA/AP/KR), League of Legends (EUW/EUNE/NA/OCE) and Fortnite (EU/NA/ME/Asia/OCE/BR), each with a documented source.
- `decision.json` / `LATEST_DECISION.json`: the report's verdict as data.
- `Generate-Report.ps1 -MaxAgeHours` to ignore stale runs.
- **CI**: PSScriptAnalyzer plus Pester tests on Windows PowerShell 5.1 and PowerShell 7, including regression tests for the `$pid` and `break`-in-`switch` bugs and a full report run on sample data.
- **Release workflow**: tag `vX.Y.Z` to build the zip, publish a GitHub release with its SHA256, and update the Scoop manifest.
- **Scoop manifest** (`scoop/netrouteoptimizer.json`) with `netrouteoptimizer` and `nro-diagnose` commands.

### Fixed (from the first real-world run)
- **Diagnose took over an hour instead of a few minutes.** Pinging now uses .NET directly: 1 s timeout, ~5 pings per second, and servers that don't answer the first 4 pings are skipped instead of waiting out every timeout. Traceroutes use 500 ms waits and only cover the best and worst answering route per gaming hostname (or any hostname with a 25 ms+ spread).
- **Servers that ignore ping are measured with a TCP handshake** (port 443, then 80) instead of disappearing from the report. Ones that answer neither are listed as "no reply" in the chart and named in the summary.
- **False "big ping spikes" alarm**: the report compared the worst spike on one service (e.g. Twitch in Europe) with the best average on another (a local CDN). A routing problem now means loss or spikes on the same route, or very different routes to the same service; the summary names the route.
- Sub-millisecond router replies show as "under 1 ms" instead of "0 ms".
- Share-safe reports label the router as `[router]` even when it is also the DNS server.
- Unknown hostnames give a readable error ("No such host is known").

### Changed
- The menu is grouped into tests, results and settings, and shows the selected game.
- The export-zip option warns that raw results contain IP addresses.
- `$x -ne $null` comparisons rewritten as `$null -ne $x` (correct with arrays).

## 1.0.0 - unreleased

First public release.

### Added
- `config/targets.json`: every benchmark target and public DNS resolver is now configurable. Put personal changes in `config/targets.local.json` (git-ignored).
- `Undo-NetRouteChanges.ps1` and menu option 11: every setting change is recorded in `results/changes/` before it is applied and can be reverted with one command.
- WARP detection uses `warp-cli status` when available instead of guessing from running processes.
- Admin checks before any setting change, with a clear message instead of a half-applied change.

### Fixed
- "0. Exit" did nothing in the main menu and the safe-fixes menu (`break` inside `switch` only left the switch).
- "Show network-heavy apps" crashed: the script assigned to `$pid`, which is read-only in PowerShell.
- DNS change input is validated as IP addresses before anything is applied.

### Changed
- Removed hard-coded personal values (ISP DNS servers, investigation-specific IPs, local paths).
- The DNS benchmark tests your current DNS servers, detected automatically, plus the public resolvers in the config.
- Safety wording now matches what the tool does: read-only by default, changes only after you type YES, and every change can be undone.

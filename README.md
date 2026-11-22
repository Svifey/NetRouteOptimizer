# NetRouteOptimizer

[![CI](https://github.com/Svifey/NetRouteOptimizer/actions/workflows/ci.yml/badge.svg)](https://github.com/Svifey/NetRouteOptimizer/actions/workflows/ci.yml)
![Windows 10/11](https://img.shields.io/badge/Windows-10%20%7C%2011-blue)
![PowerShell 5.1+](https://img.shields.io/badge/PowerShell-5.1%2B-blue)
![License: MIT](https://img.shields.io/badge/license-MIT-green)

**Find out why your ping is bad before you pay to fix it.**

NetRouteOptimizer is a free PowerShell toolkit for Windows that measures your connection instead of applying "magic" tweaks. In about five minutes it tells you whether your lag comes from your PC, your home network, DNS, or the route your ISP takes to the game server, and whether a free fix (Cloudflare WARP) or a cheap one (your own WireGuard VPS) actually helps.

Think of it as the "should I buy ExitLag?" test you run first.

![Sample report](docs/report-preview.png)

<sub>Sample report from test data. Every report also comes as a share-safe copy with your IP addresses hidden.</sub>

## Highlights

- **One-click Diagnose.** Runs every test in the right order and ends with one plain-English answer.
- **HTML report with charts.** Ping per service, route spread, WARP vs normal, DNS, and time-of-day charts in one offline file, in light and dark mode.
- **Share-safe by default.** Every report has a `_share` copy with your public IP, router, DNS and local addresses removed, ready to post on Reddit or Discord.
- **Time-of-day monitor.** Samples your ping every 15 minutes for a day and shows when it gets worse. "Fine at 2 pm, +40 ms at 9 pm" is the evidence ISPs can't argue with.
- **Game presets.** Valorant, League of Legends and Fortnite, by region, using official or long-published ping endpoints.
- **Safe.** Read-only by default. The two optional setting changes are recorded first and can be undone with one command.

## Install

**Option A - Scoop**
```powershell
scoop install https://raw.githubusercontent.com/Svifey/NetRouteOptimizer/master/scoop/netrouteoptimizer.json
nro-diagnose            # one-click check
netrouteoptimizer       # full menu
```

**Option B - zip**
1. Download the latest zip from [Releases](https://github.com/Svifey/NetRouteOptimizer/releases) and extract it.
2. Open PowerShell in that folder (Shift + right-click the folder, then "Open PowerShell window here").
3. Windows blocks downloaded scripts by default. Unblock them for this folder only:
   ```powershell
   Get-ChildItem -Recurse -Filter *.ps1 | Unblock-File
   ```
4. Start:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\Start-NetRouteOptimizer.ps1
   ```
   `-ExecutionPolicy Bypass` applies only to this one run. It does not change your system policy.

## Quick start

1. Choose **12** and pick your game and region (or skip it to use the defaults).
2. Choose **D** (Diagnose). Pause downloads and streams while it runs.
3. Read the answer in the console. The HTML report opens automatically.
4. If it says routes are bad, run **13** (time-of-day monitor) for a day, then **14** to see when it's worst.

Sample Diagnose output:

```text
======================================================
 RESULT: Use WARP if it beats normal route
======================================================
 - Your PC and router look fine: 1.1 ms to the router, 0% loss.
 - Some services are routed badly outside your home. Same service, different route,
   very different ping: Valorant/Riot (EU) (glz-eu-1.eu.a.pvp.net): 22.4-79.1 ms.
 - Cloudflare primary DNS answered faster (14.6 ms vs 31 ms for your current DNS).
 - Cloudflare WARP made gaming routes 27.2 ms faster on average.
```

## Menu

```text
 D. Diagnose - run everything and get one answer (recommended, ~5 min)

 Individual tests (measure only)
  1. Normal baseline           4. Compare WARP on/off
  2. DNS benchmark             5. Compare WireGuard on/off
  3. Route benchmark           8. No-tunnel ping audit (bufferbloat, background apps)

 Results
  6. Generate report          14. HTML report with charts (+ share-safe copy)
  7. Export results zip       13. Time-of-day monitor (runs for hours)

 Settings and fixes
 12. Choose game and region
  9. Apply safe fixes (each one asks YES; DNS and adapter changes are recorded)
 11. Undo changes made by NetRouteOptimizer
 10. Open no-tunnel ping guide
```

Every script can also be run directly, for example `.\Run-Diagnose.ps1 -Quick` or `.\Start-NroMonitor.ps1 -IntervalMinutes 10 -DurationHours 12`.

## What each test answers

| Test | Question |
| --- | --- |
| Baseline | Is your home network (PC to router) clean? Any loss or jitter? |
| DNS benchmark | Is your current DNS slow compared with Cloudflare, Google and Quad9? |
| Route benchmark | Does the same service resolve to good and bad routes? |
| WARP comparison | Is Cloudflare WARP faster or slower than your normal connection, per use case? |
| WireGuard comparison | Does a tunnel through your own VPS beat your ISP's route? |
| No-tunnel audit | Bufferbloat under load, background traffic, adapter power settings |
| Monitor | Does your ping change with the time of day? |

Results are grouped by use case: **Gaming**, **Streaming**, **General** and **Downloads/CDN**.

## Safety

- **Read-only by default.** Every test, report and the monitor only measure. Nothing is installed, and no heavy downloads start on their own.
- **Changes only when you type `YES`.** Only two optional actions change persistent settings: DNS servers and network adapter power saving. Each needs admin and an explicit `YES`. The other optional actions are temporary: flushing the DNS cache, releasing/renewing your IP, pausing Delivery Optimization for the session, and closing apps you pick yourself.
- **Every change can be undone.** Before a setting is changed, its current value is saved to `results/changes/`. Run option 11 (or `Undo-NetRouteChanges.ps1`) to restore it.
- **Never touched:** hosts file, IPv6, MTU, firewall, Windows Defender, anti-cheat services, registry networking tweaks.
- WARP and WireGuard are never installed or toggled by the scripts. You switch them yourself when a comparison asks.

## Game presets

| Game | Regions | Source of the ping targets |
| --- | --- | --- |
| Valorant | EU, NA, AP, KR | Riot's client endpoints for each shard (front-door hosts, not the match server) |
| League of Legends | EUW, EUNE, NA, OCE | Long-standing Riot ping addresses, widely published for ping tests |
| Fortnite | EU, NA (East/Central/West), Middle East, Asia, Oceania, Brazil | Epic Games' official latency troubleshooting article |

CS2 isn't included: it runs over Valve's relay network, which a normal ping doesn't measure reliably, so the numbers would be misleading.

**Your game isn't listed?** Copy `config/targets.json` to `config/targets.local.json` (git-ignored, used automatically) and add its servers:
```json
{ "ServiceGroup": "Gaming", "Service": "My game (EU)", "Target": "eu.example-game.com", "Kind": "Hostname" }
```
Presets live in `config/presets.json`. Pull requests with new presets are welcome if they include a source.

## Reading the results

- **Router clean, routes bad** means the problem is outside your house. Local tweaks won't fix it; a different route (WARP, VPS) or your ISP might. See [docs/WHY_ROUTES_MATTER.md](docs/WHY_ROUTES_MATTER.md).
- **Ping spikes under load** means bufferbloat. Fix it on the router with SQM/QoS ([guide](docs/BUFFERBLOAT_AND_QOS_GUIDE.md)).
- **DNS much slower than alternatives** means a DNS change can speed up logins and loading. It rarely changes in-match ping.
- **Worse in the evening** (monitor) means peak-hour congestion at your ISP. Send the share-safe report with [docs/ISP_MESSAGE_TEMPLATE.md](docs/ISP_MESSAGE_TEMPLATE.md).

Run comparisons more than once, at different times of day. A single run can be noisy.

> **Privacy:** the `results/` folder and the full HTML report contain your local IP, router, public IP and traceroutes. Share only the `_share.html` report. `results/` is excluded from git.

## Running the monitor unattended

The monitor runs in a normal PowerShell window (minimized is fine). To sample even when no window is open, you can create a scheduled task yourself. This one takes a sample every 15 minutes for one day and then stops:

```powershell
$script  = Join-Path $PWD 'Start-NroMonitor.ps1'
$action  = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`" -Once"
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 15) -RepetitionDuration (New-TimeSpan -Days 1)
Register-ScheduledTask -TaskName 'NetRouteOptimizer monitor' -Action $action -Trigger $trigger

# remove it later:
Unregister-ScheduledTask -TaskName 'NetRouteOptimizer monitor' -Confirm:$false
```

## Undoing changes

```powershell
# Run as administrator
.\Undo-NetRouteChanges.ps1        # pick one change or all
.\Undo-NetRouteChanges.ps1 -All   # undo everything (still asks YES)
```

For DNS, you can restore either the exact previous servers or switch back to automatic (DHCP). If your old DNS came from your router, choose automatic.

## Requirements

- Windows 10 or 11
- Windows PowerShell 5.1 (built in) or PowerShell 7+
- Admin only for the optional setting changes and the undo script
- Optional: [Cloudflare WARP](https://one.one.one.one/) for the WARP comparison, or a WireGuard VPS for the tunnel comparison

## Development

```powershell
Install-Module Pester -MinimumVersion 5.5 -Scope CurrentUser -SkipPublisherCheck
Invoke-Pester ./tests
Install-Module PSScriptAnalyzer -Scope CurrentUser
Invoke-ScriptAnalyzer -Path . -Recurse -Settings ./PSScriptAnalyzerSettings.psd1
```

CI runs the analyzer and the tests on Windows PowerShell 5.1 and PowerShell 7 for every push. The tests include regression checks for classic PowerShell traps (assigning to `$pid`, a bare `break` inside `switch`) and a full report run on sample data in `tests/fixtures`, which uses documentation-only IP addresses.

Releasing: bump `$script:NroVersion` in `NetRouteCommon.ps1`, update `CHANGELOG.md`, then push a tag like `v1.1.0`. The release workflow builds the zip, publishes the GitHub release, and updates the Scoop manifest.

## Limitations

- It measures ICMP ping and traceroute. Some game servers block ping, so the closest testable endpoint is measured instead of the match server itself.
- It can't make your ISP route better. It shows whether a different path exists and whether it's faster.
- Results depend on time of day and server load. Use the monitor before drawing big conclusions.

## License

MIT. See [LICENSE](LICENSE).

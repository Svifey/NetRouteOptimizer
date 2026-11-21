# NetRouteOptimizer

NetRouteOptimizer is a safe Windows PowerShell toolkit for comparing normal ISP routing against free/cheap overlay routes.

The goal is not magic Windows tweaking. The goal is to measure:

- Normal route baseline.
- DNS performance.
- Route/IP latency, jitter, packet loss, and spikes.
- Cloudflare WARP on/off.
- Optional self-hosted WireGuard VPS tunnel.
- Whether local router SQM/QoS is needed.

This is the practical ExitLag-lite path: prove whether WARP or a cheap VPS tunnel gives you a better route before paying for anything.

## Safety

NetRouteOptimizer is read-only by default. Network and adapter settings change only after you type `YES`. Before a persistent DNS or adapter change, it saves a machine-readable snapshot. Run `.Undo-NetRouteChanges.ps1` to restore the most recent saved change set, or pass a specific `network_changes_before.json` path with `-SnapshotPath`.

The benchmarks do not change DNS or adapter settings. The confirmation-based fixes can change DNS, adapter power management, or adapter power-saving properties. They do not edit the hosts file, disable IPv6, change MTU, firewall, Defender, registry settings, or Riot Vanguard, and they do not start downloads.

The normal benchmarks do not require administrator rights. Applying adapter or DNS changes and restoring them may require an elevated PowerShell window. `Apply-EthernetPowerSavingTest.ps1` requires administrator rights.

## Quick Start Menu

Open PowerShell in this folder:

```powershell
cd .\NetRouteOptimizer
```

Run:

```powershell
.\Start-NetRouteOptimizer.ps1
```

Menu options:

```text
1. Run normal baseline
2. Run DNS benchmark
3. Run route benchmark
4. Compare WARP on/off
5. Compare WireGuard on/off
6. Generate report
7. Export latest results zip
8. Run no-tunnel ping audit
9. Apply safe no-tunnel fixes
10. Open no-tunnel ping guide
11. Undo latest network changes
```

For options 1–5 and 8, the menu asks which game preset to benchmark. Presets and targets are stored in `config\netrouteoptimizer.json`; change `defaultGamePreset` there or choose `All`, `Valorant`, `CS2`, or `Fortnite` at the prompt. The preset hostnames are representative service checks; they do not identify or ping the game server for a particular match.

## Recommended Test Order

1. Run normal baseline.
2. Run DNS benchmark.
3. Run route benchmark.
4. Compare WARP on/off.
5. Generate report.
6. If WARP is mixed or bad and routing still looks bad, try the WireGuard VPS experiment.

## Direct Commands

```powershell
.\Run-BaselineTest.ps1
.\Run-DnsBenchmark.ps1
.\Run-RouteBenchmark.ps1
.\Run-WarpComparison.ps1
.\optional-wireguard-vps\Test-NormalVsWireGuard.ps1
.\Run-NoTunnelPingAudit.ps1
.\Apply-SafeNoTunnelFixes.ps1
.\Undo-NetRouteChanges.ps1
.\Generate-Report.ps1
```

To choose a preset in a direct command, pass `-Preset CS2`, `-Preset Fortnite`, `-Preset Valorant`, or `-Preset All`.

## Service Groups

The scripts group results by use case:

- Gaming: selected game-preset hostnames and Discord.
- Streaming: YouTube, Twitch.
- General: Google, Cloudflare, public DNS ping targets.
- Downloads/CDN: Steam and Epic hostnames without downloading anything.

## What Each Script Does

### Run-BaselineTest.ps1

Detects the active adapter, link speed, local IP, gateway, DNS servers, public IP if reachable, WARP status, and ping stability across the service groups.

### Run-DnsBenchmark.ps1

Detects DNS servers configured on the active adapter and benchmarks them alongside the resolver options in `config\netrouteoptimizer.json`.

It recommends DNS based on measured lookup time and failures only. It does not change DNS.

### Run-RouteBenchmark.ps1

Repeatedly resolves service hostnames, pings each resolved IP, records min/avg/max/loss/jitter, and saves traceroute logs.

It tests the service hostnames and addresses configured for the selected game preset.

### Run-WarpComparison.ps1

Runs normal tests, asks you to manually turn Cloudflare WARP on, reruns the same tests, asks you to turn WARP off, and compares results by service group.

It does not install WARP.

### optional-wireguard-vps/Test-NormalVsWireGuard.ps1

Runs normal tests, asks you to manually connect WireGuard, reruns the same tests through the tunnel, asks you to disconnect, and compares results.

This is the DIY ExitLag-lite experiment. It only helps if the VPS has better routing than your ISP path.

### Generate-Report.ps1

Generates a decision report with a clear answer:

- Use normal internet
- Use WARP if it beats normal route
- Local network is clean; only routing overlay/ISP/VPS can improve further
- Fix bufferbloat with QoS/SQM
- Close/disable background traffic before gaming
- Changing DNS is enough
- Disable adapter power saving / EEE and retest
- No no-tunnel fix found

It also gives best setup by use case: gaming, general browsing, streaming, and downloads/CDN. WARP detection uses `warp-cli status` when the CLI is installed, and otherwise checks for an active WARP adapter.

### Run-NoTunnelPingAudit.ps1

Checks what can realistically improve ping without tunnels: gateway stability, idle vs loaded ping, bufferbloat, background traffic, DNS evidence, Ethernet adapter settings, power plan, proxy/VPN indicators, and Game Mode.

It does not start heavy downloads and does not change settings.

### Apply-SafeNoTunnelFixes.ps1

Offers a confirmation-based menu for local actions such as flushing DNS cache, clearing Delivery Optimization cache, reviewing background network apps, disabling adapter power management, and changing DNS after benchmark review.

Each persistent adapter or DNS change writes a `network_changes_before.json` restore snapshot. Use `Undo-NetRouteChanges.ps1` to restore it. It does not edit hosts, disable IPv6, change MTU, disable firewall/Defender, touch Vanguard, or install tools.

### Apply-EthernetPowerSavingTest.ps1

Requires an elevated PowerShell window. It saves the original matching adapter properties in a restore snapshot before changing them. Use `Undo-NetRouteChanges.ps1` to restore them.

### Undo-NetRouteChanges.ps1

Restores the newest saved adapter/DNS change set. To restore a particular run, pass its `network_changes_before.json` path with `-SnapshotPath`. It asks you to type `YES` before applying the saved values.

## Interpreting Results

Use WARP if it improves average ping, max spikes, and jitter for Gaming or the service group you care about.

Try WireGuard VPS if WARP is mixed or bad, but route benchmarks show big differences between similar Riot/Cloudflare or CDN routes.

Changing DNS is enough only when DNS lookup time is the main measurable issue and route benchmarks do not show a major routing problem.

Your local network needs SQM/QoS if gateway ping or internet ping spikes under load. See:

```powershell
.\docs\BUFFERBLOAT_MANUAL_TEST.md
```

No free fix found means normal, WARP, and the tested WireGuard route did not reliably improve results.

## Optional ISP Evidence

ISP support is not the main solution path for this project. `ISP_MESSAGE_TEMPLATE.md` is kept only as optional evidence if you later want to show stable local gateway ping plus bad upstream route differences.

## Output Location

All results go into:

```text
.\results\
```

Each run creates a timestamped folder, plus latest report copies for convenience.

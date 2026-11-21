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

NetRouteOptimizer does not:

- Edit the hosts file.
- Disable IPv6.
- Change MTU permanently.
- Change registry.
- Disable Windows Defender.
- Disable firewall.
- Touch Riot Vanguard.
- Install random optimizer tools.
- Make permanent DNS or routing changes.
- Start heavy downloads automatically.

Admin is not required for the normal benchmarks. If a future step would need admin, do it manually only after understanding it.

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
```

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
.\Generate-Report.ps1
```

## Service Groups

The scripts group results by use case:

- Gaming: Riot/Valorant endpoints, Riot account/API, Discord.
- Streaming: YouTube, Twitch.
- General: Google, Cloudflare, public DNS ping targets.
- Downloads/CDN: Steam and Epic hostnames without downloading anything.

## What Each Script Does

### Run-BaselineTest.ps1

Detects the active adapter, link speed, local IP, gateway, DNS servers, public IP if reachable, WARP status, and ping stability across the service groups.

### Run-DnsBenchmark.ps1

Tests current DNS plus several public resolver options.

It recommends DNS based on measured lookup time and failures only. It does not change DNS.

### Run-RouteBenchmark.ps1

Repeatedly resolves service hostnames, pings each resolved IP, records min/avg/max/loss/jitter, and saves traceroute logs.

It tests the configured Riot and Cloudflare service routes.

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

It also gives best setup by use case: gaming, general browsing, streaming, and downloads/CDN.

### Run-NoTunnelPingAudit.ps1

Checks what can realistically improve ping without tunnels: gateway stability, idle vs loaded ping, bufferbloat, background traffic, DNS evidence, Ethernet adapter settings, power plan, proxy/VPN indicators, and Game Mode.

It does not start heavy downloads and does not change settings.

### Apply-SafeNoTunnelFixes.ps1

Offers a confirmation-based menu for safe local actions such as flushing DNS cache, clearing Delivery Optimization cache, reviewing background network apps, disabling adapter power saving after a restore note, and changing DNS only after benchmark review.

It does not edit hosts, disable IPv6, change MTU, touch registry, disable firewall/Defender, touch Vanguard, or install tools.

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

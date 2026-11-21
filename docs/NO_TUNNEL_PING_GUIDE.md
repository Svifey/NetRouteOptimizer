# No Tunnel Ping Guide

NoTunnelPingOptimizer is for improving ping, jitter, and stability without ExitLag, WARP, WireGuard, VPS tunnels, paid routing tools, or risky permanent tweaks.

It cannot force your ISP to use a better route. If Riot/Cloudflare or another service has a bad upstream path, the honest answer may be that local no-tunnel fixes are already exhausted.

## What Can Realistically Help

Local fixes can help when the problem is:

- Router or LAN instability.
- Bufferbloat under upload/download load.
- Background downloads or sync apps.
- Bad DNS lookup performance.
- Network adapter power saving causing latency spikes.
- Wi-Fi interference, if you are on Wi-Fi.
- Browser/game launcher/cloud traffic competing while gaming.

Local fixes usually cannot help when:

- Gateway ping is clean.
- Packet loss is 0%.
- Jitter is low at idle and under load.
- Only specific Riot/Cloudflare/CDN routes are bad.
- Different IPs for the same service have very different latency.

That pattern points to routing/peering outside your house.

## Recommended Order

1. Run `.\Run-NoTunnelPingAudit.ps1`.
2. If bufferbloat is flagged, fix router SQM/QoS first.
3. If background apps are flagged, pause/close them before gaming.
4. If DNS benchmark clearly favors another resolver, consider changing DNS.
5. If adapter power saving or EEE is flagged, test disabling it and retest.
6. If local network is clean but game routes remain bad, use route comparison/WARP/WireGuard testing instead.

## Before Gaming Checklist

- Pause Steam, Epic, EA App, Xbox app, Battle.net, and Riot Client downloads.
- Pause OneDrive, Google Drive, Dropbox, MEGA, or other sync apps if active.
- Close torrent clients.
- Stop browser downloads and heavy streaming tabs.
- Avoid Discord screen share while testing ping.
- Make sure no Windows Store or Delivery Optimization downloads are active.
- Use Ethernet when possible.
- Run a quick gateway ping if the connection feels wrong.

## What Not To Do

- Do not edit the hosts file.
- Do not disable IPv6.
- Do not change MTU permanently as a guess.
- Do not apply registry network tweaks.
- Do not disable firewall or Defender.
- Do not touch Riot Vanguard.
- Do not install optimizer tools.

## How To Interpret Results

Gateway ping bad:

- This is local LAN/router/adapter territory.
- Fix this before looking at Riot or Cloudflare routing.

Idle ping good but loaded ping bad:

- This is likely bufferbloat.
- The real fix is router SQM/QoS.

Background traffic detected:

- Pause/close those apps before gaming.
- This can improve jitter more than average ping.

DNS benchmark shows a clear winner:

- DNS can improve lookup time and sometimes CDN edge choice.
- It usually does not fix in-match game routing by itself.

Everything local is clean but game ping is still high:

- No-tunnel local fixes are probably not enough.
- Compare normal route vs WARP and optional WireGuard VPS.


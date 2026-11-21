# Optional ISP Message Template

This is optional evidence only. NetRouteOptimizer is primarily focused on comparing normal routing, Cloudflare WARP, and DIY WireGuard VPS tunneling. Use this template only if you later decide to ask the ISP about upstream routing/peering.

Subject: Routing/peering latency issue to Cloudflare/Riot and EU routes

Hello,

I am troubleshooting high latency in online games and some internet routes. My local network appears stable, but some external routes are much worse than others.

Local evidence:

- My PC is connected by Ethernet.
- My default gateway ping is stable: `<gateway_avg_ms>` average, `<gateway_loss_percent>%` packet loss.
- Local packet loss does not appear to be the issue.
- DNS and route tests were saved with timestamps.

Routing evidence:

- Some Riot/Cloudflare routes are good, while others are much worse.
- Example good route/IP: `<good_ip>` at about `<good_avg_ms>` average.
- Example bad route/IP: `<bad_ip>` at about `<bad_avg_ms>` average.
- These IPs are associated with Riot/Cloudflare hostnames such as:
  - `glz-eu-1.eu.a.pvp.net`
  - `pd.eu.a.pvp.net`
  - `shared.eu.a.pvp.net`

Observed behavior:

- One route can be around `<good_avg_ms>` ms.
- Another route for similar Riot/Cloudflare service can be around `<bad_avg_ms>` ms.
- This causes game latency to appear around `<game_ping_ms>` ms even though my local network is stable.

Could you please investigate routing/peering from my connection to Cloudflare/Riot and general EU routes, especially paths similar to:

- `<bad_ip>`
- `<bad_traceroute_hop_or_upstream>`

I am not asking for local Wi-Fi help; I am asking specifically about upstream routing/peering differences because the same service/CDN can resolve to both good and bad latency paths.

Thank you.

Attached/available evidence:

- Baseline ping results.
- DNS benchmark.
- Route benchmark.
- Traceroute logs.

# Why routes matter more than Windows tweaks

This is the situation NetRouteOptimizer was originally built to diagnose. The IP addresses below are documentation examples (RFC 5737), not real servers.

- Ping to the home router (default gateway) was stable: about 1 ms, no loss.
- Ping to general sites like Google was low.
- In-game ping was much higher than everything else.
- The game's hostnames resolved to more than one CDN address over time:
  - `192.0.2.10` averaged about 22 ms.
  - `198.51.100.20` averaged about 79 ms.

Same service, same PC, same cable, but a 57 ms difference depending on which address DNS handed out. That points to routing/peering between the ISP and the CDN edge, not to the PC or the local network. No registry tweak, MTU change or "game booster" can fix that.

What actually helps in that situation, in order:

1. **Prove it.** Run the route benchmark. The route rotation table shows hostnames that resolve to several IPs with a big spread.
2. **Try a different path.** Compare Cloudflare WARP on and off. If WARP's route to the CDN is better, use it for gaming.
3. **Try your own path.** A cheap VPS near the game servers with WireGuard (see `optional-wireguard-vps/`) can bypass a bad ISP route. Test before paying long term.
4. **Show the ISP.** If nothing else helps, `ISP_MESSAGE_TEMPLATE.md` turns the evidence into a support ticket.

The tool deliberately avoids risky placebo changes such as hosts-file pinning, disabling IPv6, registry networking tweaks or permanent MTU changes.

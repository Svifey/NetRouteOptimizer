# VPS Selection Guide

The VPS is only useful if the combined path is better than your normal route:

```text
Your PC -> VPS -> game/service
```

You are looking for a provider/location where:

- Your ping to the VPS is low and stable.
- The VPS has better peering to Riot/Cloudflare, Discord, YouTube, Twitch, Steam, or Epic.
- The tunnel adds less latency than it saves.
- Packet loss stays at 0%.
- Max ping spikes and jitter drop, not just average ping.

## Good First Locations To Test

For your region and EU gaming, start with nearby major peering hubs:

- Frankfurt
- Amsterdam
- Paris
- Milan
- London

Tel Aviv can also be worth testing if a provider has excellent peering, but a local VPS is not automatically better. Sometimes Frankfurt or Amsterdam has better upstream routes.

## Provider Criteria

Prefer:

- Hourly billing or very cheap monthly plans.
- Easy cancellation.
- WireGuard-friendly Linux VPS.
- Datacenters in the locations above.
- Providers with looking glass or test IPs.
- Enough bandwidth for gaming and normal browsing.

Avoid:

- Long contracts before testing.
- Very cheap overloaded providers with packet loss.
- Locations that add too much base latency.
- Providers that block or rate-limit UDP.

## What To Measure

Run normal vs WireGuard comparisons and compare:

- Gaming group average ping.
- Gaming group max spike.
- Gaming group jitter.
- Discord stability.
- General browsing group.
- Streaming group.
- Downloads/CDN group.

Use the VPS only if it clearly improves the service group you care about. A VPS that helps Valorant but hurts streaming can still be useful if you connect it only for gaming.

## Cheap Test Strategy

1. Test WARP first because it is free.
2. Pick one VPS location, preferably Frankfurt or Amsterdam.
3. Rent the smallest useful VPS for the shortest billing period.
4. Configure WireGuard manually.
5. Run `Test-NormalVsWireGuard.ps1`.
6. Keep the VPS only if the report shows lower average, lower max spikes, and lower jitter for the target service group.
7. If one location fails, test a different peering hub before assuming the idea does not work.

## What A Good Result Looks Like

Good:

- Gaming average ping improves by at least 5-10 ms.
- Max spikes drop meaningfully.
- Jitter drops.
- Packet loss stays at 0%.
- Discord voice also stays stable.

Bad:

- Average ping improves but max spikes get worse.
- Jitter increases.
- Packet loss appears.
- Game routes you to the wrong region.
- Streaming or downloads become unstable when the tunnel is left on.


# Optional WireGuard VPS Experiment

This is the DIY ExitLag-lite part of NetRouteOptimizer.

The idea is simple:

```text
PC -> WireGuard tunnel -> VPS -> internet/game servers
```

This can improve latency or stability only when the VPS has a better path to the game/service than your normal ISP route. It can also make things worse if the VPS location, provider, or peering is bad.

## What This Module Does

- Runs the normal route tests.
- Asks you to manually connect WireGuard.
- Runs the same tests through the tunnel.
- Compares average ping, max spikes, jitter, packet loss, and DNS behavior.
- Says whether WireGuard helped, hurt, helped only some services, or is not worth using.

## What It Does Not Do

- It does not install WireGuard.
- It does not rent or configure a VPS.
- It does not change DNS permanently.
- It does not change routes permanently.
- It does not touch firewall, Defender, IPv6, MTU, registry, hosts file, anti-cheat services, or game files.

## When This Is Worth Trying

Try this after:

1. Normal route benchmark shows big route differences or high max spikes.
2. Cloudflare WARP is mixed, worse, or not enough.
3. You can test a cheap VPS for a short period instead of committing long term.

Example first test regions for EU game servers (pick regions near the servers you actually play on):

- Frankfurt
- Amsterdam
- Paris
- Milan
- London

Use the scripts to prove a location helps before keeping it.

## Commands

From the main `NetRouteOptimizer` folder:

```powershell
.\optional-wireguard-vps\Test-NormalVsWireGuard.ps1
```

Or use the menu:

```powershell
.\Start-NetRouteOptimizer.ps1
```

Then choose option `5`.

## Read Before Renting Anything

- `WIREGUARD_SAFETY_NOTES.md`


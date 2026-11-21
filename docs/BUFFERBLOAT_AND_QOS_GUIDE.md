# Bufferbloat And QoS Guide

Bufferbloat means your router or modem queues too much traffic during upload/download load. The result is simple: ping is fine when idle, then spikes hard when someone uploads, downloads, streams, updates games, syncs files, or runs a speed test.

## How It Looks

Idle:

- Gateway ping is low.
- 1.1.1.1 or google.com ping is stable.
- Games feel normal.

Under load:

- Ping jumps by 30 ms, 50 ms, 100 ms, or more.
- Discord voice gets robotic or delayed.
- Games show jitter, packet loss, or rubber-banding.
- Browsing feels delayed even though speed is high.

That is usually not fixed by Windows tweaks.

## Real Fix

The real fix is router-level SQM/QoS.

Good SQM/QoS controls the queue before it gets bloated. It may slightly reduce maximum speed, but it can massively improve latency under load.

If your router supports it:

- Enable SQM/QoS.
- Set upload limit slightly below real upload speed.
- Set download limit slightly below real download speed.
- Start around 90-95% of measured real bandwidth.
- Retest loaded ping.

## SQM Algorithms

Good options where supported:

- `cake`
- `fq_codel`

These are common on OpenWrt and some advanced routers/firewalls.

## Router Platforms That Can Help

Depending on hardware and comfort level:

- OpenWrt
- OPNsense
- UniFi
- Routers with real SQM/QoS support

This is a router decision, not a Windows registry tweak.

## What It Improves

SQM/QoS can improve:

- Gaming while someone uploads/downloads.
- Discord voice stability.
- Browsing responsiveness under load.
- Streaming and video calls.
- Overall home internet stability.

## What It Does Not Fix

SQM/QoS does not fix bad ISP routing or peering by itself.

If your gateway ping is clean and loaded ping is stable, but one Riot/Cloudflare route is 22 ms and another is 79 ms, that is not bufferbloat. That is route/peering behavior, and WARP or a WireGuard VPS experiment may be the realistic workaround.


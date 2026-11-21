# Bufferbloat Manual Test

NetRouteOptimizer does not start heavy downloads automatically.

Bufferbloat means your latency spikes when your connection is saturated, often especially during upload. It is usually fixed at the router with SQM/QoS, not by Windows registry tweaks.

## No-Load Test

Run:

```powershell
.\Run-BaselineTest.ps1
```

Look at gateway and internet ping. If gateway is stable and internet ping is stable, the idle path is healthy.

## Under-Load Test

Only run this when you choose to create load manually:

1. Start a large upload or speed test in your browser.
2. While it is running, open another PowerShell window.
3. Run:

```powershell
ping -n 60 192.168.1.1
ping -n 60 1.1.1.1
ping -n 60 google.com
```

Replace `192.168.1.1` with your actual default gateway if different.

## Interpretation

- Gateway ping spikes under load: local/router/Wi-Fi/Ethernet side may be congested.
- Gateway stays stable but internet ping spikes: WAN/router queueing or ISP side is likely.
- Upload causes huge spikes: SQM/QoS is likely useful.

## Fix Direction

If confirmed, consider router-level SQM/QoS:

- OpenWrt SQM/cake.
- OPNsense traffic shaper.
- UniFi Smart Queues.
- Limit upload/download slightly below real measured bandwidth.

Do not disable firewall, Defender, IPv6, or use random optimizer tools for bufferbloat.


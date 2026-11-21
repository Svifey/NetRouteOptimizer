# Ethernet Adapter Safe Settings

Ethernet adapter settings can affect latency, but they should be tested carefully. Do not blindly flip every low-latency-looking option.

## Safe Testing Rule

Change one thing at a time, retest, and keep the generated restore snapshot. `Undo-NetRouteChanges.ps1` can restore the latest saved adapter change set.

Use:

```powershell
.\Run-NoTunnelPingAudit.ps1
```

Before and after any adapter change.

## Speed & Duplex

Keep Speed & Duplex on Auto Negotiation unless there is a proven issue.

Manual speed/duplex settings can cause mismatch problems with the router or switch. A mismatch can create packet loss, retransmits, and unstable ping.

Recommendation:

- Usually: LEAVE ALONE.
- Change only if you have a specific link negotiation issue.

## Energy Efficient Ethernet / EEE

Energy Efficient Ethernet can save power by putting the link into lower-power states. On some adapters or switches, it can add latency spikes or wake delay.

Recommendation:

- SAFE TO CONSIDER disabling if latency spikes are observed.
- Test before and after.
- Re-enable if there is no measurable improvement.

## Green Ethernet

Green Ethernet is similar in spirit to EEE. It can be fine, but on some hardware it may introduce instability.

Recommendation:

- SAFE TO CONSIDER disabling if gateway ping spikes or idle latency is inconsistent.
- Test before and after.

## Network Adapter Power Saving

Windows may allow the computer to turn off the adapter to save power.

Recommendation:

- SAFE TO CONSIDER disabling for gaming stability.
- This is not a magic ping reducer, but it can prevent sleep/wake related issues.

## Interrupt Moderation

Interrupt Moderation reduces CPU overhead by batching network interrupts. That can be good for throughput and CPU usage, but it can add a little latency on some systems.

Recommendation:

- NEEDS TESTING.
- Do not blindly disable.
- Test gaming ping, jitter, and CPU behavior before and after.

## Receive Side Scaling

Receive Side Scaling spreads network processing across CPU cores.

Recommendation:

- Usually LEAVE ALONE.
- On a modern Ryzen CPU, it normally should stay enabled.

## Flow Control

Flow Control can help prevent packet drops in some local network conditions, but it can also interact poorly with some setups.

Recommendation:

- Usually LEAVE ALONE.
- Change only as an A/B test if you have evidence.

## What Not To Change As A Guess

- Do not change MTU permanently without evidence.
- Do not disable IPv6.
- Do not disable firewall or Defender.
- Do not touch Riot Vanguard.
- Do not apply registry network tweaks.


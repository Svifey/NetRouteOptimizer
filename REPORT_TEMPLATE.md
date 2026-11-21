# NetRouteOptimizer Decision Report Template

Generated: `<date>`

## Final Answer

One of:

- Use normal internet
- Use WARP if it beats normal route
- Local network is clean; only routing overlay/ISP/VPS can improve further
- Fix bufferbloat with QoS/SQM
- Close/disable background traffic before gaming
- Changing DNS is enough
- Disable adapter power saving / EEE and retest
- No no-tunnel fix found

Reason:

`<short evidence-based explanation>`

## Best Setup By Use

| Use case | Best current setup |
| --- | --- |
| Gaming: Riot/Valorant, Discord voice | `<normal/WARP/WireGuard>` |
| General browsing: Google, Cloudflare | `<normal/WARP/WireGuard>` |
| Streaming: YouTube, Twitch | `<normal/WARP/WireGuard>` |
| Downloads/CDN: Steam, Epic checks | `<normal/WARP/WireGuard>` |

## Local Network Health

- Active adapter:
- Link speed:
- Default gateway:
- Gateway average ping:
- Gateway packet loss:
- Gateway jitter:
- Local network clean at idle:
- Under-load test needed:

## No Tunnel Optimization

- Can local changes improve ping:
- Bufferbloat likely:
- Background apps causing traffic:
- DNS worth changing:
- Ethernet stable:
- Adapter power saving / EEE concern:
- Router/QoS is best next fix:
- Routing overlays still needed:

## DNS Results

| Resolver | Server | Avg | Max | Failed |
| --- | --- | ---: | ---: | ---: |
| `<resolver>` | `<server>` | `<avg>` | `<max>` | `<failed>` |

- Best DNS:
- Current DNS:
- DNS likely matters:
- DNS likely does not fix:

## Route Results

| Group | Routes tested | Avg | Worst max | Avg jitter |
| --- | ---: | ---: | ---: | ---: |
| Gaming | `<n>` | `<avg>` | `<max>` | `<jitter>` |
| Streaming | `<n>` | `<avg>` | `<max>` | `<jitter>` |
| General | `<n>` | `<avg>` | `<max>` | `<jitter>` |
| Downloads/CDN | `<n>` | `<avg>` | `<max>` | `<jitter>` |

- Best route/IP:
- Worst route/IP:
- Most unstable route:
- Route rotation risk:
- Problem mostly outside the house:

## WARP Result

| Group | Compared | Helped | Hurt | Neutral | Avg delta | Verdict |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| `<group>` | `<n>` | `<n>` | `<n>` | `<n>` | `<delta>` | `<verdict>` |

- Use WARP:
- Use WARP only for:
- Leave WARP off for:

## WireGuard VPS Result

| Group | Compared | Helped | Hurt | Neutral | Avg delta | Verdict |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| `<group>` | `<n>` | `<n>` | `<n>` | `<n>` | `<delta>` | `<verdict>` |

- VPS location:
- WireGuard helped:
- WireGuard hurt:
- Worth keeping:

## Bufferbloat / SQM

- Idle gateway ping:
- Idle internet ping:
- Under-load gateway ping:
- Under-load internet ping:
- Bufferbloat likely:
- Router-level SQM/QoS needed:

## What Not To Touch

- Hosts file:
- IPv6:
- MTU:
- Registry tweaks:
- Firewall/Defender:
- Riot Vanguard:
- Random optimizer tools:

## Optional ISP Evidence

ISP contact is optional evidence only, not the main solution path.

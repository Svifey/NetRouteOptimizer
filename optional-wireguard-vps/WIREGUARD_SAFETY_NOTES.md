# WireGuard Safety Notes

NetRouteOptimizer does not install or configure WireGuard. These notes are here so you know what to check before manually testing a tunnel.

## Full Tunnel Vs Split Tunnel

Full tunnel:

- Sends most or all internet traffic through the VPS.
- Easier to test.
- Can improve or hurt everything at once.
- More likely to affect browsing, streaming, downloads, and DNS.

Split tunnel:

- Sends only selected traffic through the VPS.
- Harder to configure safely.
- Can reduce side effects.
- Needs careful route rules and should not be guessed.

Start with a simple manual full-tunnel test only if you understand how to disconnect it quickly.

## DNS

Some WireGuard profiles set DNS while connected. That can be fine, but it changes the test:

- A better result might be from DNS, routing, or both.
- A worse result might be from the tunnel DNS.
- Record the DNS servers shown in each test run.

NetRouteOptimizer records DNS context but does not permanently change it.

## Firewall And Defender

Do not disable Windows Firewall or Defender to make a tunnel work. If a WireGuard config requires that, treat it as a bad setup.

## Riot Vanguard And Anti-Cheat

Do not modify Riot Vanguard, FACEIT, or anti-cheat services for routing tests. A normal VPN/tunnel can be tested manually, but anti-cheat components should be left alone.

## Kill Switches

Some VPN clients add kill-switch firewall rules. They can be useful, but they can also break connectivity after disconnecting if misconfigured.

Before enabling a kill switch:

- Know how to turn it off.
- Save the original config.
- Test normal internet after disconnecting.

## MTU

WireGuard often works best with an MTU below standard Ethernet MTU, but do not change Windows MTU globally as a guess.

If a tunnel has fragmentation or packet loss, fix the tunnel config intentionally. Do not apply permanent system-wide MTU changes without evidence.

## Stop Conditions

Stop using a VPS/tunnel if:

- Packet loss appears.
- Jitter gets worse.
- Max spikes get worse.
- Games select a worse region.
- Voice chat becomes unstable.
- Normal internet does not return cleanly after disconnecting.


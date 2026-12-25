# 0006: Bind the download client to a VPN container's network

**Status:** Accepted

## Context

The download client should only ever reach the internet through a commercial VPN. If the tunnel drops, it must stop rather than fall back to my home connection. It also needs an incoming port for good peer connectivity, which most VPN setups block.

## Decision

- Run **[gluetun](https://github.com/qdm12/gluetun)** as a VPN client container (ProtonVPN over WireGuard).
- Run qBittorrent with **`network_mode: "service:gluetun"`**, so it shares gluetun's network namespace and has no network interface of its own.
- Turn on **ProtonVPN port forwarding** through gluetun and use only servers that support it (`PORT_FORWARD_ONLY=on`).
- Allow LAN access to the WebUI with `FIREWALL_OUTBOUND_SUBNETS`. Everything else is forced through the tunnel by gluetun's firewall.
- The other apps (Sonarr, Radarr, Prowlarr, Seerr) stay on the normal Docker network.

The compose file is in [compose/media-stack](../../compose/media-stack/).

## Alternatives considered

| Option | Why not |
|---|---|
| VPN on the whole LXC or the router | Forces every app (and its update checks) through the VPN, and a dropped tunnel fails open unless separate firewall rules are added |
| A download-client image with a VPN built in | Ties the client and the VPN together; gluetun is maintained independently and supports many providers |
| Killswitch scripts with iptables | Fragile; gluetun's firewall is designed for exactly this |

## Consequences

- **Kill switch by design:** qBittorrent has no route except the tunnel, so if gluetun stops, so does its connectivity.
- One VPN container could serve other apps later by joining the same namespace.
- The WebUI port is published on gluetun, not on qBittorrent, which looks odd until you know why.
- **Cost:** restarting gluetun means restarting qBittorrent too, since the namespace is recreated.
- **Cost:** the forwarded port can change when the VPN reconnects, so the client's listening port has to follow it.

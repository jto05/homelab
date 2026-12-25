# Network

## Addressing

| | |
|---|---|
| LAN | `192.168.68.0/22`, flat, no VLANs yet |
| Gateway | `192.168.68.1` |
| WireGuard tunnel | `10.0.0.0/24` (server `10.0.0.1`) |
| Internal domains | `homelab.internal` (direct host names), `jtolab.com` (everything behind the reverse proxy) |

BIND, the reverse proxy, WireGuard, OMV and Suwayomi have static addresses. Pi-hole, Jellyfin and the arr-stack get theirs from DHCP (moving Pi-hole to a static address is on the [roadmap](roadmap.md)).

| Address | Host |
|---|---|
| .1 | Router |
| .53 | wireguard |
| .56 | nginxproxymanager |
| .57 | dev |
| .60 | jellyfin |
| .61 | pihole |
| .65 | arr-stack |
| .68 | suwayomi |
| .74 | pve2 |
| .120 | dns (BIND) |
| .124 | omv |
| .150 | pve1 |

## DNS

Two DNS servers with different jobs, chained together:

```mermaid
flowchart LR
    client["LAN or VPN client"] --> pihole["Pi-hole<br/>filtering"]
    pihole -- "*.homelab.internal<br/>*.jtolab.com" --> bind["BIND9<br/>authoritative"]
    pihole -- "everything else" --> unbound["Unbound<br/>recursive"]
    unbound --> roots["Root and TLD servers"]
```

**Pi-hole** (`.61`) is the front door:

- Blocks ads and trackers (StevenBlack hosts and OISD big lists).
- Resolves public names recursively through **Unbound** on the same container (`127.0.0.1#5335`), so queries go straight to authoritative servers instead of a third-party resolver.
- Conditionally forwards `*.internal` and `jtolab.com` to BIND.

**BIND9** (`.120`) owns the internal zones as plain zone files:

| Zone | Contents |
|---|---|
| `homelab.internal` | One A record per host, pointing at its real IP (direct access, debugging) |
| `68.168.192.in-addr.arpa` | Reverse records for the above |
| `jtolab.com` | `@` and `*` both point at the reverse proxy (`.56`) |

BIND only answers queries from the LAN and the WireGuard subnet and refuses zone transfers.

Why two servers instead of one: [ADR 0003](decisions/0003-pihole-in-front-of-bind.md).

## Split-horizon DNS and TLS

`jtolab.com` is a real, registered domain, but it has **no public records** for any service. Inside the LAN and VPN, BIND answers for it; outside, the names don't resolve at all.

Certificates come from Let's Encrypt using the **DNS-01** challenge through Cloudflare. That proves ownership with a temporary TXT record, so it works for names that are never publicly reachable. One wildcard certificate (`jtolab.com` + `*.jtolab.com`) covers every service and renews automatically.

The full reasoning, including the options I rejected (`.internal` TLD, a private CA, plain HTTP): [ADR 0002](decisions/0002-real-domain-split-horizon-dns.md).

## Reverse proxy

[Nginx Proxy Manager](https://nginxproxymanager.com/) (`.56`) is the single entry point for every web UI. Because `*.jtolab.com` already points at it, adding a service only takes a new proxy host, with no DNS change ([runbook](runbooks/add-a-service.md)).

```mermaid
sequenceDiagram
    participant B as Browser
    participant D as Pi-hole / BIND
    participant N as NPM (.56)
    participant J as Jellyfin (.60:8096)
    B->>D: jellyfin.jtolab.com?
    D-->>B: 192.168.68.56
    B->>N: HTTPS, Host: jellyfin.jtolab.com
    N->>J: HTTP to 192.168.68.60:8096
    J-->>N: response
    N-->>B: response over TLS (wildcard cert)
```

| Hostname | Backend |
|---|---|
| `jellyfin.jtolab.com` | `192.168.68.60:8096` |
| `seerr.jtolab.com` | `192.168.68.65:5055` |
| `qbittorrent.jtolab.com` | `192.168.68.65:8080` |
| `suwayomi.jtolab.com` | `192.168.68.68:4567` |
| `omv.jtolab.com` | `192.168.68.124:80` |
| `nginx.jtolab.com` | `192.168.68.56:81` (NPM's own admin UI) |
| `wg.jtolab.com` | `192.168.68.53:10086` (WireGuard dashboard) |

Next steps: proxy the remaining UIs, force HTTPS, firewall each backend so it only accepts traffic from the proxy, then put Authentik SSO in front. Each step only makes sense once the one before it is done, so they're sequenced in the [roadmap](roadmap.md).

## Remote access: WireGuard

- WireGuard server in an LXC on pve2, listening on UDP 51820.
- Peers get addresses in `10.0.0.0/24`. Traffic leaving the tunnel is NATed onto the LAN.
- Peers are managed with [WGDashboard](https://github.com/donaldzou/WGDashboard), reachable internally at `wg.jtolab.com`.
- BIND allows recursion from `10.0.0.0/24`, so VPN clients that use internal DNS resolve `*.jtolab.com` exactly as they would at home.

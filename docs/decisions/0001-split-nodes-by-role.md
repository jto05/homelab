# 0001: Split the two nodes by role

**Status:** Accepted

## Context

The lab has two very different machines: a 16-core Ryzen 9 with a GPU, and a 4-core Intel N150 mini PC.

pve2 (the N150) is a low-power device that I intend to never turn off. pve1 (the Ryzen 9) is my experimental server: I install different hardware in it and shut it down often. Some services, like DNS, the reverse proxy and the VPN, need to stay up no matter what I'm doing to pve1.

## Decision

- **pve1 (Ryzen 9)** is the experimental machine and runs compute- and storage-heavy guests: OpenMediaVault, Jellyfin, media automation, Suwayomi, dev and game servers.
- **pve2 (N150)** runs the essential, always-on network services: Pi-hole, BIND, Nginx Proxy Manager and WireGuard.

Both are joined in one Proxmox cluster for a single management UI.

## Alternatives considered

- **Everything on pve1.** Simpler, but every time I shut pve1 down to change hardware, DNS, the reverse proxy and the VPN would go down with it.

## Consequences

- Shutting pve1 down for hardware work doesn't touch DNS or the VPN.
- The N150 idles at low power, which suits services that run 24/7.
- **Cost:** a two-node cluster loses quorum when either node is down. Running guests keep running, but nothing can be started, stopped or changed until both are back or quorum is forced. A QDevice is planned ([roadmap](../roadmap.md)); in the meantime there's a [runbook](../runbooks/node-down.md).
- **Cost:** all DNS is on pve2, so pve2 is a single point of failure for name resolution. A secondary resolver on pve1 is planned.

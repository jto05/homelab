# Architecture decision records

Short records of the significant choices in this homelab: the context, what I chose, what I rejected and why, and what it costs.

| # | Decision | Status |
|---|---|---|
| [0001](0001-split-nodes-by-role.md) | Split the two nodes by role: compute vs network services | Accepted |
| [0002](0002-real-domain-split-horizon-dns.md) | Use a real domain with split-horizon DNS and a DNS-01 wildcard certificate | Accepted |
| [0003](0003-pihole-in-front-of-bind.md) | Pi-hole for filtering and recursion, BIND for internal zones | Accepted |
| [0004](0004-omv-vm-with-mergerfs.md) | Run the NAS as a VM and pool disks with mergerfs instead of RAID | Accepted, parity pending |
| [0005](0005-host-mount-bind-into-lxc.md) | Mount the NAS share on the host and bind-mount it into containers | Accepted |
| [0006](0006-vpn-bound-download-client.md) | Bind the download client to a VPN container's network | Accepted |

Template: **Context** (what forced a decision), **Decision**, **Alternatives considered**, **Consequences** (good and bad).

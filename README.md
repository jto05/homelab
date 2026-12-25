# Homelab

A two-node Proxmox VE cluster running my media stack, network-wide DNS filtering, internal TLS, and remote access over WireGuard. This repo documents how it's built, why it's built that way, and what I'm improving next.

```mermaid
flowchart TB
    clients(["LAN and VPN clients"])
    subgraph pve2["pve2 · AZW Mini S · Intel N150"]
        direction LR
        wg["WireGuard<br/>remote access"]
        pihole["Pi-hole + Unbound<br/>filtering resolver"]
        bind["BIND9<br/>internal zones"]
        npm["Nginx Proxy Manager<br/>*.jtolab.com · wildcard TLS"]
    end
    subgraph pve1["pve1 · Minisforum MS-A2 · Ryzen 9 7945HX"]
        direction LR
        jf["Jellyfin<br/>NVENC transcoding"]
        media["Media automation<br/>qBittorrent via VPN"]
        suwa["Suwayomi"]
        dev["Dev VM"]
        omv["OpenMediaVault<br/>SMB + NFS"]
    end
    disks[("USB enclosure<br/>2 × 6 TB + 2 × 1 TB")]
    clients -- "DNS" --> pihole
    pihole -- "internal names" --> bind
    clients -- "HTTPS" --> npm
    npm -- "reverse proxy" --> pve1
    omv -- "SMB" --> jf
    omv -- "SMB" --> media
    omv -- "NFS" --> dev
    disks --> omv
```

## At a glance

| | |
|---|---|
| **Hypervisor** | Proxmox VE 9, two-node cluster |
| **Compute** | 20 cores / 36 threads, 44 GiB RAM across both nodes |
| **Guests** | 7 LXC containers, 3 VMs |
| **Storage** | ~14 TB raw HDD in two mergerfs pools, served by OpenMediaVault |
| **Network** | Flat `192.168.68.0/22`, split-horizon DNS, one reverse proxy for every web UI |
| **Remote access** | WireGuard, with internal DNS pushed to clients |

## Highlights

- **Split-horizon DNS with a real domain.** `*.jtolab.com` resolves only inside the LAN and VPN, all to the reverse proxy. A wildcard Let's Encrypt certificate is issued through Cloudflare DNS-01, so internal services get trusted HTTPS without any public DNS records or a private CA. See [ADR 0002](docs/decisions/0002-real-domain-split-horizon-dns.md).
- **Layered DNS.** Pi-hole filters every query and resolves recursively through Unbound, then hands internal zones to BIND, which owns the zone files. See [network.md](docs/network.md).
- **GPU transcoding in an unprivileged container.** An NVIDIA RTX A1000 is shared into the Jellyfin LXC through device passthrough rather than dedicated to a VM.
- **VPN-bound download client with a built-in kill switch.** qBittorrent runs inside gluetun's network namespace, so it has no route to the internet except through the tunnel. See [ADR 0006](docs/decisions/0006-vpn-bound-download-client.md).
- **NAS in a VM, storage on the host.** Disks are passed through to OpenMediaVault and pooled with mergerfs. The Proxmox host mounts the share once and bind-mounts it into unprivileged containers. See [storage.md](docs/storage.md).
- **Documented from data, not memory.** [`homelab-collect.sh`](scripts/homelab-collect.sh) is a read-only inventory script I wrote that walks the cluster, every guest, and the NAS, and redacts secrets. These docs were written from its output.

## Services

| Service | Where | URL |
|---|---|---|
| Jellyfin | LXC on pve1 | `jellyfin.jtolab.com` |
| Seerr (requests) | Docker on pve1 | `seerr.jtolab.com` |
| qBittorrent | Docker on pve1, via VPN | `qbittorrent.jtolab.com` |
| Sonarr, Radarr, Prowlarr | Docker on pve1 | direct (not proxied yet) |
| Suwayomi | Docker LXC on pve1 | `suwayomi.jtolab.com` |
| OpenMediaVault | VM on pve1 | `omv.jtolab.com` |
| Nginx Proxy Manager | LXC on pve2 | `nginx.jtolab.com` |
| WireGuard dashboard | LXC on pve2 | `wg.jtolab.com` |
| Pi-hole | LXC on pve2 | direct (not proxied yet) |
| BIND9 | LXC on pve2 | DNS only |

Full catalog: [docs/services.md](docs/services.md).

## Repository map

| Path | What's there |
|---|---|
| [docs/architecture.md](docs/architecture.md) | Nodes, guests, placement, start order |
| [docs/hardware.md](docs/hardware.md) | Both machines and the drive enclosure |
| [docs/network.md](docs/network.md) | Addressing, DNS chain, reverse proxy, WireGuard |
| [docs/storage.md](docs/storage.md) | Drives, passthrough, mergerfs pools, shares, media flow |
| [docs/services.md](docs/services.md) | Every service, how it's deployed, where its data lives |
| [docs/decisions/](docs/decisions/) | Architecture decision records: the why behind the setup |
| [docs/runbooks/](docs/runbooks/) | Step-by-step procedures for common and failure scenarios |
| [docs/roadmap.md](docs/roadmap.md) | Known gaps and what I'm doing about them |
| [compose/](compose/) | Docker Compose files, with secrets moved to `.env` |
| [scripts/](scripts/) | The inventory collector |

## Roadmap

Top items: scheduled backups, parity for the media pool, a QDevice for quorum, then firewall lockdown and Authentik SSO. Full list in [docs/roadmap.md](docs/roadmap.md).

---

*Addresses shown are private LAN ranges. Keys, passwords, public IPs and device identifiers have been removed.*

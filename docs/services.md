# Services

Every service, how it's deployed, and where its configuration and data live.

## Media

### Jellyfin — LXC 100 (pve1)

| | |
|---|---|
| Deployed as | Unprivileged Ubuntu 24.04 LXC (community script), native Jellyfin packages |
| URL | `jellyfin.jtolab.com` → `192.168.68.60:8096` |
| Libraries | Movies: `/library/media/movies` · Shows: `/library/media/tv` |
| Transcoding | NVIDIA NVENC on the RTX A1000, tone mapping on |
| Config / data | `/etc/jellyfin`, `/var/lib/jellyfin` (container root disk) |

The GPU is shared into the container rather than passed to a VM. Proxmox device entries hand the container the NVIDIA device nodes:

```
dev0: /dev/nvidia0
dev1: /dev/nvidiactl
dev2: /dev/nvidia-uvm
dev3: /dev/nvidia-uvm-tools
```

The host runs the NVIDIA driver; the container only needs matching user-space libraries. The GPU stays available to other containers too.

### Media automation — LXC 103 (pve1)

| | |
|---|---|
| Deployed as | Unprivileged Debian 13 LXC with Docker (community script) |
| Compose file | `/opt/torrents/docker-compose.yml` ([sanitized copy](../compose/media-stack/)) |
| Storage | NAS `library` share at `/data` |

| Container | Role | Port |
|---|---|---|
| gluetun | WireGuard VPN client (ProtonVPN) with port forwarding and a firewall | 8000 (control) |
| qBittorrent | Download client, runs inside gluetun's network namespace | 8080 (via gluetun) |
| Sonarr | TV library management | 8989 |
| Radarr | Movie library management | 7878 |
| Prowlarr | Indexer management for Sonarr and Radarr | 9696 |
| Seerr | Request portal (users ask for movies and shows) | 5055 |
| Portainer agent | Remote container management | 9001 |

How the VPN binding works: [ADR 0006](decisions/0006-vpn-bound-download-client.md).

### Suwayomi — LXC 109 (pve1)

| | |
|---|---|
| Deployed as | Unprivileged Debian 13 LXC with Docker |
| Compose file | `/opt/suwayomi/compose.yaml` ([copy](../compose/suwayomi/)) |
| URL | `suwayomi.jtolab.com` → `192.168.68.68:4567` |
| Data | `/srv/suwayomi/` on the container's root disk (not on the NAS yet) |

## Storage

### OpenMediaVault — VM 110 (pve1)

| | |
|---|---|
| Deployed as | VM, OpenMediaVault 8 on Debian 13, 2 vCPU / 4 GiB |
| URL | `omv.jtolab.com` → `192.168.68.124:80` |
| Plugins | mergerfs, SnapRAID, omv-extras, sharerootfs |
| Shares | SMB `library`, NFS `files` |

Full detail in [storage.md](storage.md).

## Network services

### Pi-hole + Unbound — LXC 101 (pve2)

| | |
|---|---|
| Deployed as | Unprivileged Debian 13 LXC (community script), Pi-hole v6 |
| Address | `192.168.68.61`, DNS on 53, admin UI on 80/443 |
| Upstream | Unbound on `127.0.0.1#5335` (recursive), Google as a fallback |
| Forwards to BIND | `*.internal` and `jtolab.com` |
| Blocklists | StevenBlack unified hosts, OISD big |

### BIND9 — LXC 107 (pve2)

| | |
|---|---|
| Deployed as | Unprivileged Debian 13 LXC, BIND 9.20 |
| Address | `192.168.68.120:53` |
| Zones | `homelab.internal`, `jtolab.com`, `68.168.192.in-addr.arpa` (files in `/etc/bind/zones/`) |
| Access | Queries and recursion from the LAN and WireGuard subnet only, no zone transfers |

### Nginx Proxy Manager — LXC 106 (pve2)

| | |
|---|---|
| Deployed as | Unprivileged Debian 13 LXC (community script), native install (OpenResty + Node) |
| Address | `192.168.68.56`: 80/443 for proxied traffic, 81 for the admin UI |
| Certificate | Let's Encrypt wildcard for `jtolab.com` + `*.jtolab.com` via Cloudflare DNS-01 |
| Data | `/data` (SQLite database and generated nginx configs) |

### WireGuard — LXC 102 (pve2)

| | |
|---|---|
| Deployed as | Unprivileged Debian 13 LXC (community script) |
| Address | `192.168.68.53`, UDP 51820 |
| Tunnel | `10.0.0.0/24`, NAT to the LAN |
| Management | WGDashboard at `wg.jtolab.com` |

## Other

| Guest | What it is |
|---|---|
| dev — VM 105 (pve1) | Debian 13 with Docker. Mounts the NAS `files` share over NFS at `/srv/files` (automount, `soft`) |
| minecraft — VM 108 (pve1) | Debian 13 game server, started on demand |

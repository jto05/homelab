# Architecture

## Cluster

Two Proxmox VE 9 nodes in one cluster (`pve`). Each node has one corosync vote, so quorum needs both. A QDevice to break ties is on the [roadmap](roadmap.md).

| Node | Role | IP | Hardware |
|---|---|---|---|
| **pve1** | Compute and storage: NAS, media, development | `192.168.68.150` | Minisforum MS-A2, Ryzen 9 7945HX, 29 GiB, RTX A1000 |
| **pve2** | Always-on network services: DNS, reverse proxy, VPN | `192.168.68.74` | AZW Mini S, Intel N150, 15 GiB |

The split is deliberate: the services the rest of the network depends on run on the small, low-power box, and the heavy workloads run on the big one. Reasoning and trade-offs are in [ADR 0001](decisions/0001-split-nodes-by-role.md).

There is no shared storage between nodes. Guest disks live on each node's local NVMe (`local-lvm`, LVM-thin), so guests don't live-migrate. With two nodes and no shared storage, HA isn't a goal.

## Guests

```mermaid
flowchart LR
    subgraph pve1
        direction TB
        g110["110 · omv · VM"]
        g100["100 · jellyfin · LXC"]
        g103["103 · arr-stack · LXC + Docker"]
        g109["109 · suwayomi · LXC + Docker"]
        g105["105 · dev · VM"]
        g108["108 · minecraft · VM (stopped)"]
    end
    subgraph pve2
        direction TB
        g101["101 · pihole · LXC"]
        g107["107 · dns · LXC"]
        g106["106 · nginxproxymanager · LXC"]
        g102["102 · wireguard · LXC"]
    end
```

| ID | Name | Type | Node | IP | OS | vCPU / RAM | Purpose |
|---|---|---|---|---|---|---|---|
| 100 | jellyfin | LXC, unprivileged | pve1 | .60 | Ubuntu 24.04 | 2 / 2 GiB | Media server, NVENC |
| 103 | arr-stack | LXC, unprivileged, Docker | pve1 | .65 | Debian 13 | 2 / 2 GiB | Media automation |
| 105 | dev | VM | pve1 | .57 | Debian 13 | 4 / 8 GiB | Docker playground |
| 108 | minecraft | VM | pve1 | — | Debian 13 | 4 / 12 GiB | Game server (on demand) |
| 109 | suwayomi | LXC, unprivileged, Docker | pve1 | .68 | Debian 13 | 2 / 2 GiB | Manga server |
| 110 | omv | VM | pve1 | .124 | OpenMediaVault 8 | 2 / 4 GiB | NAS |
| 101 | pihole | LXC, unprivileged | pve2 | .61 | Debian 13 | 1 / 512 MiB | Filtering DNS resolver |
| 102 | wireguard | LXC, unprivileged | pve2 | .53 | Debian 13 | 1 / 512 MiB | Remote access VPN |
| 106 | nginxproxymanager | LXC, unprivileged | pve2 | .56 | Debian 13 | 2 / 2 GiB | Reverse proxy, TLS |
| 107 | dns | LXC, unprivileged | pve2 | .120 | Debian 13 | 1 / 512 MiB | Authoritative internal DNS |

Most containers were bootstrapped with the [Proxmox VE community scripts](https://community-scripts.org/) and configured by hand afterwards.

### Why LXC for most things, VMs for a few

- **LXC** for single-purpose Linux services. They boot in seconds, share the host kernel, and cost almost nothing in RAM. That's why pve2 runs four services on an N150 with 15 GiB.
- **VMs** where isolation or a full OS matters:
  - **OMV** wants to own its disks and runs its own kernel-level services (NFS server, Samba).
  - **dev** is a sandbox where I can break things.
  - **minecraft** gets a fixed resource budget and doesn't touch anything else.

## Start order

On pve1, guests start in dependency order after a host reboot:

| Order | Guest | Why |
|---|---|---|
| 1 | omv | Everything that reads media depends on its SMB share |
| 3 | arr-stack | Needs the share mounted |
| 4 | jellyfin | Needs the share mounted |

The share itself is a systemd automount on pve1, so it connects on first access even if OMV comes up a little late. See [storage.md](storage.md#how-containers-reach-the-share).

## Dependencies at a glance

| If this goes down… | …this breaks |
|---|---|
| OMV (110) | Jellyfin and media automation lose their library (I/O errors, then auto-reconnect when OMV returns) |
| pve2 | All internal DNS (Pi-hole and BIND), the reverse proxy and the VPN. pve1 also loses quorum |
| pve1 | Media, NAS and dev. pve2 also loses quorum |
| Pi-hole (101) | Clients using it as their only resolver lose DNS |
| NPM (106) | All `*.jtolab.com` URLs. Services stay reachable on their direct IP:port |

These single points of failure are tracked in the [roadmap](roadmap.md).

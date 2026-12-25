# Storage

## Overview

```mermaid
flowchart TB
    subgraph host["pve1 (Proxmox host)"]
        usb[("USB enclosure<br/>4 HDDs")]
        mount["/mnt/lxc_shares/library<br/>CIFS automount"]
    end
    subgraph omv["OMV VM"]
        mpool["mergerfs: media<br/>2 × 6 TB"]
        dpool["mergerfs: data<br/>2 × 1 TB"]
        smb["SMB: library"]
        nfs["NFS: files"]
    end
    usb -- "disk passthrough" --> mpool
    usb -- "disk passthrough" --> dpool
    mpool --> smb
    dpool --> nfs
    smb --> mount
    mount -- "bind mount /library" --> jf["Jellyfin LXC"]
    mount -- "bind mount /data" --> arr["arr-stack LXC"]
    nfs --> dev["dev VM /srv/files"]
```

Guest root disks live on each node's NVMe (`local-lvm`, LVM-thin). Everything bulky lives on the HDDs behind OpenMediaVault.

## Disks and passthrough

The four HDDs sit in a USB enclosure on pve1. Each drive's data partition is passed straight through to the OMV VM by its stable `by-partuuid` path, so it survives device renumbering on the host:

| VM slot | Drive | Size | OMV filesystem | Pool |
|---|---|---|---|---|
| sata1 | Seagate Exos 7E8 | 6 TB | ext4 | media |
| sata2 | Seagate Exos 7E8 | 6 TB | ext4 | media |
| sata3 | Seagate BarraCuda | 1 TB | ext4 | data |
| sata4 | WD RE2-GP | 1 TB | ext4 | data |

OMV's own system disk is a 16 GB virtual disk on `local-lvm`.

**Trade-off:** because OMV receives virtual SATA devices rather than the physical drives, it can't read real SMART data. Drive health can only be checked from the Proxmox host, and automated monitoring there is on the [roadmap](roadmap.md). Passing a whole controller through (or moving to SATA) would fix that; see [hardware.md](hardware.md#room-for-growth).

## Pools

Two [mergerfs](https://github.com/trapexit/mergerfs) pools, managed by OMV's mergerfs plugin:

| Pool | Members | Size | Create policy | Used for |
|---|---|---|---|---|
| `media` | 2 × 6 TB | 11 TB | `mspmfs` (keep files next to their folder) | Movies, TV, downloads |
| `data` | 2 × 1 TB | 1.8 TB | `pfrd` (spread by free space) | General file share |

mergerfs joins whole filesystems into one directory tree without striping. Each drive stays a normal ext4 filesystem that can be read on its own, drives of different sizes can be mixed, and new drives can be added one at a time. The cost is that there is **no redundancy yet**. [SnapRAID](https://www.snapraid.it/) parity is the planned fix: the plugin is installed and the second 6 TB drive is the parity candidate. Reasoning in [ADR 0004](decisions/0004-omv-vm-with-mergerfs.md).

## Shares

| Share | Protocol | Path in OMV | Access | Consumers |
|---|---|---|---|---|
| `library` | SMB 3 | `/srv/mergerfs/media/library/` | One user (`jellyfin`), read/write | Proxmox host → Jellyfin and arr-stack |
| `files` | NFS v3/v4 | `/srv/mergerfs/data/files/` (exported as `/export/files`) | LAN subnet, all users squashed to one UID | dev VM, other LAN clients |

Layout inside `library`:

```
library/
├── media/
│   ├── movies/     ← Radarr root folder, Jellyfin "Movies" library
│   └── tv/         ← Sonarr root folder, Jellyfin "Shows" library
└── torrents/       ← qBittorrent download location
```

qBittorrent, Sonarr and Radarr all see this share at the same path (`/data`), so a completed download has the same path in every app and no remote path mappings are needed.

## How containers reach the share

Unprivileged LXC containers can't mount network filesystems themselves. Instead:

1. **The Proxmox host mounts the share once**, from `/etc/fstab`:

   ```fstab
   //192.168.68.124/library  /mnt/lxc_shares/library  cifs  _netdev,x-systemd.automount,noatime,uid=101000,gid=101000,file_mode=0664,dir_mode=0775,credentials=<path-to-credentials-file>  0  0
   ```

   - The credentials file keeps the SMB password out of `fstab`.
   - `x-systemd.automount` connects on first access, so boot order between pve1 and the OMV VM doesn't matter.
   - `uid=101000` / `gid=101000` is UID/GID 1000 inside an unprivileged container (container IDs are shifted by 100000 on the host). That matches `PUID=1000` in the Docker containers, so files are owned by the apps that write them.
   - The mount is `soft` (the CIFS default), so if OMV goes away, readers get I/O errors instead of hanging forever.

2. **Each container gets a bind mount** of that folder:

   ```
   pct set 100 --mp0 /mnt/lxc_shares/library/,mp=/library    # Jellyfin
   pct set 103 --mp0 /mnt/lxc_shares/library,mp=/data        # arr-stack
   ```

Why this approach over mounting inside each guest or using NFS: [ADR 0005](decisions/0005-host-mount-bind-into-lxc.md).

## Backups

None yet. Guest configs and data live only on each node's NVMe, and the media pool has no parity. Fixing this is the first item on the [roadmap](roadmap.md).

# 0004: NAS as a VM, disks pooled with mergerfs

**Status:** Accepted. Parity (SnapRAID) still to be configured.

## Context

Bulk storage is four mismatched HDDs (two 6 TB, two 1 TB) in a USB enclosure on pve1. I wanted a very simple way to pool my hard drives together, with a web UI for shares and users.

## Decision

- Run **OpenMediaVault in a VM** on pve1 and pass each drive's partition through to it by stable `by-partuuid` path.
- Format each drive as **ext4** on its own and join them into two **mergerfs** pools: `media` (the two 6 TB drives) and `data` (the two 1 TB drives).
- Add **SnapRAID** parity using one 6 TB drive (planned).

## Alternatives considered

| Option | Why not |
|---|---|
| RAID (mdadm or ZFS) | I didn't have enough drives for it, and nothing on these drives is important enough to need it |

## Consequences

- Drives of any size can be mixed and added one at a time.
- Each drive is a normal ext4 filesystem, readable on any Linux machine if the pool or VM is lost.
- Only the drive being read spins up, not the whole array.
- **Cost:** no redundancy. A dead drive means losing whatever was on it, and with the `mspmfs` create policy, that's currently the entire media library on one disk. That's an accepted trade-off because the data is replaceable; SnapRAID parity is on the [roadmap](../roadmap.md) as a cheap improvement.
- **Cost:** SnapRAID parity is computed on a schedule, not in real time, so once it's set up, files added since the last `sync` aren't protected.
- **Cost:** OMV sees virtual disks, so SMART monitoring has to run on the Proxmox host.

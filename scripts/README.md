# Scripts

## homelab-collect.sh

A read-only inventory of a Proxmox VE cluster, its guests, and the NAS. These docs were written from its output.

**What it collects**

| Scope | Details |
|---|---|
| Cluster | Quorum, corosync config, storage definitions, backup jobs, HA, firewall, users and ACLs |
| Each node | Hardware, a disk-usage map (which physical disk is used for what), LVM/ZFS, mounts, network, repositories |
| Each guest | Proxmox config with mounts and passthrough resolved on the host (so a bind mount is traced back to, say, the NFS or SMB share behind it) |
| Inside each running guest | OS, IPs, listening ports, services, mounts, Docker containers and compose files |
| Service-aware sections | Jellyfin libraries and transcoding, *arr root folders, Pi-hole, WireGuard, Nginx Proxy Manager proxy hosts and certificates, BIND zones, Suwayomi |
| OpenMediaVault | Filesystem → physical disk map, shared folders → SMB/NFS exports, mergerfs/SnapRAID/RAID, SMART, live client connections |

**How it works**

- One run from either node covers the whole cluster: it reaches the other node using the same SSH host-key pinning Proxmox uses internally.
- Runs inside LXC containers with `pct push` / `pct exec`, and inside VMs through the QEMU guest agent (`qm guest exec --pass-stdin`).
- The in-guest collector is POSIX `sh`, so it also works in BusyBox/Alpine containers.

**Safety**

- Read-only: it never changes configuration. The only writes are a temporary copy of itself in `/tmp` on the other node and inside each container, removed afterwards.
- SMART queries use `-n standby`, so sleeping disks aren't spun up. It avoids crawling data disks and skips network filesystems when searching for config files.
- Values that look like passwords, keys or tokens are replaced with `<REDACTED>` before anything is written.

**Usage**

```bash
bash homelab-collect.sh              # whole cluster + inside every running guest
bash homelab-collect.sh --no-ssh     # this node only
bash homelab-collect.sh --no-guests  # Proxmox level only
sudo bash homelab-collect.sh --guest # inside a single guest (e.g. a VM without the guest agent)
GUEST_TIMEOUT=1200 bash homelab-collect.sh   # allow slow guests more time
```

**Testing**

Before running it on real hardware, I tested it against a mocked two-node cluster (fake `pvesh`, `pct`, `qm`, `ssh`), with secrets planted in every service's config to confirm none leaked. I also fuzzed the redaction with lines that must and mustn't be redacted, checked it under BusyBox, and linted it with `shellcheck`.

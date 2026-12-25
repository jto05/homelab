# 0005: Mount the NAS share on the host, bind-mount it into containers

**Status:** Accepted

## Context

Jellyfin and the media-automation stack both run in **unprivileged** LXC containers and both need read/write access to the same media library on the NAS. Unprivileged containers can't mount CIFS or NFS themselves, and their user IDs are shifted by 100000 on the host.

## Decision

- The **Proxmox host mounts** the NAS's SMB share once at `/mnt/lxc_shares/library` (`/etc/fstab`, systemd automount, credentials file).
- The mount maps ownership to `uid=101000,gid=101000`, which appears as UID/GID **1000** inside the containers, matching the `PUID=1000` the Docker images run as.
- Each container gets a **bind mount** of that folder (`/library` in Jellyfin, `/data` in the arr-stack).

## Alternatives considered

| Option | Why not |
|---|---|
| NFS instead of SMB from OMV | SMB was easier to integrate with Jellyfin and the arr stack |

## Consequences

- Containers stay unprivileged and have no network-filesystem config of their own.
- One mount, one set of credentials, on the host.
- `x-systemd.automount` means the share connects on first access, so boot order between the host and the NAS VM isn't critical.
- The CIFS mount is `soft`: if OMV goes away, apps get I/O errors instead of hanging, and the mount recovers on its own. The [restart runbook](../runbooks/restart-nas.md) stops the media apps first so a library scan doesn't run against a missing share.
- **Cost:** the container setup depends on host configuration that isn't visible from inside the container, so it has to be documented (this page).

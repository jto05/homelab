# Roadmap

Known gaps, found by running the [inventory script](../scripts/) against the whole cluster, and what I'm doing about them. Ordered by risk.

## Resilience

- [ ] **Scheduled backups.** There are no vzdump jobs today, so every service config lives only on one NVMe. Plan: a weekly vzdump job for all containers and VMs, written to a dedicated share on the NAS, then Proxmox Backup Server for deduplication and an off-site copy.
- [ ] **Parity for the media pool.** All media currently sits on one 6 TB drive, with no redundancy. Plan: take the second 6 TB drive out of the pool and make it the SnapRAID parity disk, with a scheduled `sync` and `scrub`.
- [ ] **QDevice for quorum.** With two votes, losing either node freezes management of the other. A QDevice on a small always-on device adds a third vote.
- [ ] **Static address for Pi-hole.** The main DNS server gets its address from DHCP. Move it to a static address (or confirm a reservation) so it can't move.
- [ ] **DNS redundancy.** Pi-hole and BIND both live on pve2. A second resolver on pve1 would keep name resolution working when pve2 is down.

## Maintenance

- [ ] **QEMU guest agent in the NAS VM.** It's enabled in Proxmox but not installed in OMV, so host-initiated shutdowns can hang.
- [ ] **Matching Proxmox versions.** pve2 is a minor release behind pve1.
- [ ] **SMART monitoring on the host.** OMV only sees virtual disks, so drive health alerts need `smartd` on pve1.
- [ ] **Replace the oldest drive.** The WD RE2-GP has ~57,000 power-on hours.
- [ ] **Grow the reverse proxy's disk.** The NPM container is 72% full.
- [ ] **Pin container image versions** instead of `latest`/`stable`, and update deliberately.
- [ ] **Move Suwayomi's data to the NAS** so it's covered by NAS-level protection.
- [ ] **DNS tidy-up:**
  - Remove stale records.
  - Fix one mismatched reverse record.
  - Give every guest the same resolver, with no public fallbacks that can't see internal names.

## Security (sequenced: each step depends on the one before)

- [x] Wildcard TLS certificate for internal services via DNS-01
- [x] Split-horizon DNS: `*.jtolab.com` resolves only on the LAN and VPN
- [ ] Put the remaining web UIs behind the proxy (Sonarr, Radarr, Prowlarr, Pi-hole, Proxmox)
- [ ] Force HTTPS on every proxy host
- [ ] Firewall each backend so it only accepts connections from the proxy
- [ ] Authentik SSO: native OIDC for Jellyfin, forward-auth at the proxy for apps without OIDC

## Automation

- [x] Read-only inventory script for the whole cluster ([scripts/](../scripts/))
- [ ] Rebuild at least one service from code (Ansible playbook or Terraform with the Proxmox provider)
- [ ] Run the inventory on a schedule and diff it against the last run to catch drift

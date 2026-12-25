# Restart the NAS (OMV, VM 110)

Jellyfin (LXC 100) and media automation (LXC 103) read and write the NAS's `library` share through a mount on pve1. While OMV is down, that share isn't there.

**Why stop the apps first:** the mount is `soft`, so apps get I/O errors rather than hanging. That's safe for the system, but a Jellyfin library scan running against a missing share can mark every item as gone, and the arr apps will flag their root folders as missing and downloads will fail mid-write.

## Steps (on pve1)

1. **Stop the consumers:**

   ```bash
   pct shutdown 100   # Jellyfin
   pct shutdown 103   # media automation
   ```

2. **Restart OMV** from its own web UI (`omv.jtolab.com` → Power → Reboot), or over SSH with `sudo reboot`.

   > Don't use `qm shutdown 110` / `qm reboot 110` until the QEMU guest agent is installed inside OMV. The agent option is enabled on the VM, so Proxmox waits for an agent that isn't there, and the shutdown hangs or fails. Tracked in the [roadmap](../roadmap.md).

3. **Wait for the share to come back**, then check it from the host:

   ```bash
   ls /mnt/lxc_shares/library          # should list media/ and torrents/
   findmnt /mnt/lxc_shares/library     # should show //192.168.68.124/library  cifs
   ```

   The mount is a systemd automount, so the `ls` itself triggers the reconnect. If it fails, restart it:

   ```bash
   systemctl restart mnt-lxc_shares-library.automount
   ```

4. **Start the consumers:**

   ```bash
   pct start 103
   pct start 100
   ```

5. **Spot-check:** play something in Jellyfin, and confirm Sonarr and Radarr show no root-folder warnings. Don't trigger a full library scan until files are visible.

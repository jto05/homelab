# Re-run the inventory

These docs were written from the output of [`scripts/homelab-collect.sh`](../../scripts/homelab-collect.sh). Re-run it after significant changes and update the docs from what it finds.

## Run it

On either Proxmox node, as root:

```bash
bash homelab-collect.sh
```

It covers both nodes (over the cluster's own root SSH) and looks inside every running guest. Output goes to `/root/homelab-inventory-<timestamp>/` plus a `.tar.gz`.

Inside the OMV VM (until its guest agent is installed):

```bash
sudo bash homelab-collect.sh --guest > omv-inside.txt
```

## Review before using it anywhere

The script redacts lines that look like secrets, but redaction is pattern-based. Before sharing any of the output:

```bash
grep -rniE 'pass|secret|token|key' /root/homelab-inventory-*/ | grep -v REDACTED | less
```

**Never commit the raw output to this repo.** It contains public IP addresses of VPN peers, MAC addresses, drive serials and other details these docs deliberately leave out. `.gitignore` blocks the default output names as a safety net.

## Turn findings into docs

Update the matching page in [`docs/`](../), and anything that's a problem goes into the [roadmap](../roadmap.md).

# One node is down

With two nodes and one vote each, the cluster needs **both** nodes for quorum. When one goes offline:

- Guests already running on the surviving node **keep running**.
- You **can't start, stop, create or change** guests, and `/etc/pve` becomes read-only, until quorum returns.

A QDevice will remove this problem ([roadmap](../roadmap.md)). Until then:

## 1. Confirm what's happening

On the surviving node:

```bash
pvecm status      # look for "Quorate: No" and which node is missing
```

## 2. Decide whether you need to act

- **Back within minutes** (a reboot): wait. Quorum returns on its own when the node rejoins.
- **Down for longer**, and you need to manage guests on the surviving node: continue.

## 3. Temporarily lower the expected votes

Only on the surviving node, and only when you're **certain the other node is really off** (not just unreachable over the network):

```bash
pvecm expected 1
```

The node becomes quorate and you can manage its guests again. When the other node comes back and rejoins, the cluster returns to normal.

> **Never run this on both nodes while they're split by a network problem.** Each would think it owns the cluster, and their configs would diverge.

## 4. Know what else is affected

| Node down | Impact | Workaround |
|---|---|---|
| **pve2** | No Pi-hole or BIND (no LAN DNS), no reverse proxy, no VPN | Temporarily point the router's DHCP DNS at a public resolver (internal names and ad-blocking stop working). Reach services by IP:port |
| **pve1** | No NAS, media, dev or game servers | Nothing to work around; network services on pve2 keep running |

## 5. Afterwards

- Check `pvecm status` shows `Quorate: Yes` with 2 nodes.
- Check guests set to start at boot came back (`pct list`, `qm list`).

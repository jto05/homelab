# Add a service behind the reverse proxy

Because `*.jtolab.com` already resolves to Nginx Proxy Manager, and the wildcard certificate already covers every subdomain, a new service needs **no DNS or certificate changes**. Only a proxy host.

## 1. Give the service a stable address

A static IP in the container or VM config, or a DHCP reservation on the router. The proxy forwards to an IP, so it must not change.

## 2. Create the proxy host

In NPM (`nginx.jtolab.com`): **Hosts → Proxy Hosts → Add Proxy Host**.

| Tab | Field | Value |
|---|---|---|
| Details | Domain names | `<service>.jtolab.com` |
| | Scheme | `http` (TLS ends at the proxy) |
| | Forward hostname / IP | the service's LAN IP |
| | Forward port | the service's port |
| | Websockets support | on, if the app uses them (most modern UIs do) |
| SSL | SSL certificate | the `jtolab.com, *.jtolab.com` wildcard |

## 3. Handle app-specific quirks

| App | What to change |
|---|---|
| qBittorrent | WebUI "host header validation" rejects unknown hostnames. Add `qbittorrent.jtolab.com` to the allowed list, or turn validation off |
| Jellyfin | Add the proxy's IP (`192.168.68.56`) under Dashboard → Networking → Known proxies, so client IPs are logged correctly |
| Pi-hole | The admin UI lives at `/admin`, so test `https://pihole.jtolab.com/admin` |
| Sonarr / Radarr / Prowlarr | Nothing, as long as each has its own subdomain (leave URL Base empty) |

## 4. Verify

```bash
nslookup <service>.jtolab.com     # from a LAN or VPN client: should return 192.168.68.56
curl -I https://<service>.jtolab.com
```

From outside the network, the name should return NXDOMAIN.

## 5. Optional: a direct name in `homelab.internal`

For direct access that skips the proxy (useful for debugging), add records on BIND (LXC 107):

```bash
nano /etc/bind/zones/db.homelab.internal       # add:  <service>  IN  A  192.168.68.X
nano /etc/bind/zones/db.192.168.68             # add:  X  IN  PTR  <service>.homelab.internal.
# bump the Serial in BOTH files, then:
named-checkzone homelab.internal /etc/bind/zones/db.homelab.internal
named-checkzone 68.168.192.in-addr.arpa /etc/bind/zones/db.192.168.68
rndc reload
```

## 6. Update the docs

Add the service to [services.md](../services.md) and the proxy table in [network.md](../network.md).

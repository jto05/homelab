# 0002: Real domain, split-horizon DNS, DNS-01 wildcard certificate

**Status:** Accepted (October 2026)

## Context

I wanted every web UI on a memorable name with trusted HTTPS, but none of them exposed to the internet. Browsers warn on self-signed certificates, and many apps behave better over HTTPS.

## Decision

- Register a real domain (`jtolab.com`) and **publish no records for services** on public DNS.
- Run an **internal authoritative zone** for the same domain on BIND, with `@` and `*` pointing at the reverse proxy. Pi-hole conditionally forwards the domain to BIND for LAN and VPN clients.
- Issue one **wildcard certificate** (`jtolab.com` + `*.jtolab.com`) from Let's Encrypt using the **DNS-01** challenge through Cloudflare, with an API token scoped to DNS edits on this one zone. DNS-01 proves ownership with a temporary TXT record, so it works for names that never resolve publicly.
- Name services directly under the apex (`jellyfin.jtolab.com`), since the domain isn't used for anything else.

## Alternatives considered

| Option | Why not |
|---|---|
| `.internal` (or `.lan`, `.home.arpa`) | Reserved for private use, so public CAs won't issue certificates for it |
| A private CA | Works, but the root certificate has to be installed and trusted on every phone, laptop and TV |
| Plain HTTP internally | Tried and reverted: browser warnings, and some apps restrict features without HTTPS |
| A `.us` domain | Requires US nexus and mandates public WHOIS with no privacy option |
| A dedicated subdomain (`lab.jtolab.com`) | Unnecessary, as the apex isn't used for anything else |

## Consequences

- Every service gets a trusted certificate with zero client configuration.
- Adding a service only takes a new proxy host. The wildcard DNS record and certificate already cover it.
- From outside the network, the names return NXDOMAIN, which doubles as a check that nothing is exposed.
- VPN clients must use internal DNS, or the names won't resolve for them.
- **Trade-off:** issued certificates appear in public Certificate Transparency logs. Using a wildcard means only `*.jtolab.com` is logged, not the name of each service.
- **Dependency:** renewal relies on Cloudflare's API and the scoped token staying valid.

# 0003: Pi-hole for filtering and recursion, BIND for internal zones

**Status:** Accepted

## Context

The network needs three DNS jobs done: block ads and trackers for every device, resolve public names privately, and answer authoritatively for two internal zones (`homelab.internal` and `jtolab.com`), including a wildcard.

## Decision

- **Pi-hole** is the resolver clients use. It filters queries and resolves public names recursively through **Unbound** running in the same container, instead of forwarding everything to a public resolver.
- **BIND9** is authoritative for the internal zones, kept as plain zone files.
- Pi-hole **conditionally forwards** `*.internal` and `jtolab.com` to BIND.

## Alternatives considered

- **Pi-hole local DNS records only.** Fine for a handful of A records, but it doesn't offer a clean wildcard record or reverse zones, and the records live in Pi-hole's own config rather than standard zone files.
- **BIND only, with blocklists as an RPZ.** One fewer service, but much more manual blocklist management and no friendly query log.
- **Forwarding to a public resolver** (Cloudflare, Google) instead of Unbound. Simpler, but every lookup goes through one third party.

## Consequences

- Each tool does what it's best at, and internal zones are standard BIND files that are easy to read, review and version.
- Public lookups go straight to root and authoritative servers.
- **Cost:** two services to maintain, and both currently run on pve2 (see [ADR 0001](0001-split-nodes-by-role.md)).
- **Cost:** not every guest uses Pi-hole yet, and some still list a public resolver as a fallback, which can't see internal names. Standardizing that is on the [roadmap](../roadmap.md).

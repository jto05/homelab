# Compose files

The Docker Compose files that run in the lab, copied from the guests with secrets moved into `.env` files.

| Stack | Runs in | Path on the guest |
|---|---|---|
| [media-stack](media-stack/) | LXC 103 (pve1) | `/opt/torrents/docker-compose.yml` |
| [suwayomi](suwayomi/) | LXC 109 (pve1) | `/opt/suwayomi/compose.yaml` |

## Deploying

```bash
cd media-stack
cp .env.example .env      # fill in the real values
docker compose up -d
```

`.env` files are gitignored. A [gitleaks](https://github.com/gitleaks/gitleaks) pre-commit hook scans every commit for secrets as a second line of defense (setup is at the top of [`.pre-commit-config.yaml`](../.pre-commit-config.yaml)).

Images use moving tags (`latest`, `stable`). Pinning versions and updating deliberately is a planned improvement.

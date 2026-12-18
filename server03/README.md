# server03

Ubuntu host (192.168.1.4) for compute-heavy and network-edge services. Every stack is deployed
by Komodo (Core on nas06, https://komodo.82greenleaf.net) through the Periphery agent in
`komodo-periphery/`; image updates arrive as Renovate PRs. Portainer was retired on 2026-12-13
(its `portainer_data` volume is kept on the host for rollback).

| Komodo stack | Source | What | Address |
|---|---|---|---|
| `traefik` | `traefik/` | LAN HTTPS reverse proxy for `*.82greenleaf.net` | :80, :443 |
| `nut` | `../nut/` | NUT server (UPS over SNMP) + PeaNUT dashboard | :3493, nut.82greenleaf.net |
| `ollama` | `ollama/` | Ollama + Open WebUI | :11434, chat.82greenleaf.net |
| `music-assistant` | `music-assistant/` | Music Assistant | :8095, music.82greenleaf.net |
| `chatterbox` | `chatterbox/` | Chatterbox TTS (built from upstream at a pinned commit) | :8004, tts.82greenleaf.net |
| `tailscale` | `tailscale/` | Tailscale node | host network |
| `rose-cinema` | `ecopoesis/rose-cinema` repo root | rose-cinema app + Postgres (built from source); track cache on nas06 over NFS (`tank/media/music/rose-cinema`) | rose-cinema.82greenleaf.net |
| `ochre-economy` | `ecopoesis/ochre-economy` repo root, branch `production` | Wall dashboard shown by the wall display Pi (built from source) | :8770, dash.82greenleaf.net; settings at dash-management.82greenleaf.net (saved in `/opt/containers/ochre-economy/data`, shared with staging) |
| `ochre-economy-staging` | `ecopoesis/ochre-economy` repo root, branch `main` | Same, for trying changes before `deploy/promote.sh` | :8771, dash-staging.82greenleaf.net |
| `musicbrainz-docker` | files on host, `/opt/containers/musicbrainz-docker` | MusicBrainz DB-only mirror (upstream checkout; upgrade the upstream way) | Postgres :5433 |

Secrets are Komodo secret variables referenced from each stack's environment as
`NAME=[[VARIABLE]]`. Stacks that build their own image (`chatterbox`, `rose-cinema`,
`ochre-economy`, `ochre-economy-staging`, `musicbrainz-docker`) have Komodo's auto-pull off.

Agent bootstrap/update: see `komodo-periphery/docker-compose.yml`.

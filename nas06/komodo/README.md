# Komodo (nas06)

Container manager. It deploys the other `nas06/<stack>/` folders straight from this
repo and redeploys them when a GitHub webhook reports a push.

- UI: http://192.168.1.5:9120 (user `admin`)
- State: `/mnt/ssd/config/komodo/` (`mongo/`, `keys/`, `backups/`, `periphery/`)
- Secrets: `/mnt/ssd/config/komodo/komodo.env` on nas06 only (template: `komodo.env.example`)

## Bootstrap

Komodo can't deploy itself, so this stack runs as a **TrueNAS custom app** named
`komodo` (Apps → Discover → Install via YAML), created from `docker-compose.yml`.
Updating it means pasting the new file into that app's Edit page, or doing the same
through the TrueNAS API.

## Adding a stack

1. Create `nas06/<stack>/docker-compose.yml`. Mount config from
   `${CONFIG_ROOT:-/mnt/ssd/config}/<stack>`, never a hard-coded pool path, and
   create the dataset `ssd/config/<stack>` first.
2. In Komodo: Stacks → New → server `nas06`, repo `ecopoesis/nas-docker`, branch
   `main`, run directory `nas06/<stack>`.
3. Optional: copy the stack's webhook URL into GitHub (Settings → Webhooks,
   content type `application/json`, secret = `KOMODO_WEBHOOK_SECRET`, push events).

## Moving config to another pool

Config moved from `tank/config` to `ssd/config` on 2026-12-05. To move it again:
replicate the datasets (`zfs send -R`), change the `CONFIG_ROOT` default in every
`nas06/*/docker-compose.yml` and in the TrueNAS `komodo` app's YAML, then redeploy
each stack from Komodo. No stack sets `CONFIG_ROOT` in its Komodo environment.

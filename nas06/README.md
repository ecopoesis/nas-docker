# nas06

TrueNAS SCALE media server (192.168.1.5). There's one folder per stack. Komodo
deploys each folder from this repo; `komodo/` itself runs as a TrueNAS custom app.

| Stack | Apps | Ports |
|---|---|---|
| `komodo/` | Komodo core, periphery, mongo | 9120 |
| `plex/` | Plex | 32400 (host network) |
| `jellyfin/` | Jellyfin | 8096, 7359/udp |
| `arr/` | SABnzbd, Sonarr, Radarr, Prowlarr | 10000, 10004, 10002, 9696 |
| `qbittorrent/` | qBittorrent (manual torrents) | 8090, 6881 |
| `resilio/` | Resilio Sync | 10006, 55555 |

## Storage

- `${CONFIG_ROOT:-/mnt/ssd/config}/<app>`: app config, one dataset per app, on the
  `ssd` pool (mirrored Intel D3-S4510s). TrueNAS's Docker data (`ix-apps`) is on `ssd` too.
- `${MEDIA_ROOT:-/mnt/tank/media}`: `movies/`, `tv/`, `roms/`, `downloads/{complete,incomplete,torrents,resilio}`.
  Plex and Jellyfin mount it read-only. `downloads/` is its own dataset
  (`tank/media/downloads`) so the media snapshots can leave it out.

## Scheduled maintenance (TrueNAS)

| What | Schedule | Keeps |
|---|---|---|
| Snapshot `ssd/config` (hourly) | every hour | 2 days |
| Snapshot `ssd/config` (daily) + replicate to `tank/replica/ssd-config` | 03:00 | 30 days |
| Snapshot `tank/media`, excluding `downloads` | 04:00 | 14 days |
| Snapshot `tank/backup` | 07:00 | 90 days |
| Scrub `tank` and `ssd` | Sundays 00:00, at most every 35 days | |
| SMART short test (16 TB drives + Intel SSDs, cron) | Wednesdays 03:00 | |
| SMART long test (same drives, cron) | 15th of the month, 03:00 | |

`ssd` has autotrim on. The Patriot boot SSDs are left out of SMART tests because
their firmware doesn't keep a self-test log.
- Every app runs as TrueNAS's `apps` user (568:568), with TZ `Etc/UTC`.

## Migration notes (from the QNAP)

Container paths match the QNAP's (`/tv`, `/movies`, `/downloads`, Plex `/data`),
so the migrated databases work unchanged. Later improvement: switch the arr apps
to a single `/data` mount so imports are hard links instead of copies.

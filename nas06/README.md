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
| `filebrowser/` | FileBrowser Quantum (web file manager for `media`) | 10008 |

## Storage

- `${CONFIG_ROOT:-/mnt/ssd/config}/<app>`: app config, one dataset per app, on the
  `ssd` pool (mirrored Intel D3-S4510s). TrueNAS's Docker data (`ix-apps`) is on `ssd` too.
- `${MEDIA_ROOT:-/mnt/tank/media}`: `movies/`, `tv/`, `roms/`, `complete/`, `downloads/{incomplete,torrents,resilio}`.
  Plex and Jellyfin mount it read-only at `/data`; SABnzbd, Sonarr and Radarr mount it
  read-write at `/data`. `downloads/` is its own dataset (`tank/media/downloads`) so the
  media snapshots can leave out in-progress jobs and torrents. `complete/` (SABnzbd's
  finished jobs) is deliberately *not* in it: being on the same dataset as `tv/` and
  `movies/` makes Sonarr/Radarr imports instant renames.
- SMB share `media` (`smb://192.168.1.5/media`, user `miker`) covers the same tree; all
  I/O runs as `apps:apps`. A Finder copy (⌥-drag) from `downloads/` is a ZFS block clone
  (instant, no extra space); a Finder *move* across the `downloads/` dataset boundary is
  copied through the Mac, so copy then delete instead.

## Scheduled maintenance (TrueNAS)

| What | Schedule | Keeps |
|---|---|---|
| Snapshot `ssd/config` (hourly) | every hour | 2 days |
| Snapshot `ssd/config` (daily) + replicate to `tank/replica/ssd-config` | 03:00 | 30 days |
| Snapshot `tank/media`, excluding `downloads` (but including `complete`) | 04:00 | 14 days |
| Snapshot `tank/backup` | 07:00 | 90 days |
| Scrub `tank` and `ssd` | Sundays 00:00, at most every 35 days | |
| SMART short test (16 TB drives + Intel SSDs, cron) | Wednesdays 03:00 | |
| SMART long test (same drives, cron) | 15th of the month, 03:00 | |

`ssd` has autotrim on. The Patriot boot SSDs are left out of SMART tests because
their firmware doesn't keep a self-test log.
- Every app runs as TrueNAS's `apps` user (568:568), with TZ `Etc/UTC`.

## Migration notes (from the QNAP)

Plex and Jellyfin kept the QNAP's `/data` paths, so their libraries work unchanged.
The arr apps started on the QNAP's paths (`/tv`, `/movies`, `/downloads`) and were moved
to the single `/data` mount on 2026-12-10: root folders `/data/tv` and `/data/movies`,
SABnzbd `complete_dir` `/data/complete` and `download_dir` `/data/downloads/incomplete`.

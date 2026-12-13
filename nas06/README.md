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
| `supermodel/` | Supermodel: Hugging Face model archive manager | 10010 |

## Storage

- `${CONFIG_ROOT:-/mnt/ssd/config}/<app>`: app config, one dataset per app, on the
  `ssd` pool (mirrored Intel D3-S4510s). TrueNAS's Docker data (`ix-apps`) is on `ssd` too.
- `${MEDIA_ROOT:-/mnt/tank/media}`: `movies/`, `tv/`, `roms/`, `complete/`, `downloads/{incomplete,torrents,resilio}`.
  Plex and Jellyfin mount it read-only at `/data`; SABnzbd, Sonarr and Radarr mount it
  read-write at `/data`. `downloads/` is its own dataset (`tank/media/downloads`) so the
  media snapshots can leave out in-progress jobs and torrents. `complete/` (SABnzbd's
  finished jobs) is deliberately *not* in it: being on the same dataset as `tv/` and
  `movies/` makes Sonarr/Radarr imports instant renames.
- `${MODELS_ROOT:-/mnt/tank/models}` (`tank/models`, 1M records, not snapshotted, not backed up offsite):
  AI model weights archived by Supermodel (https://supermodel.82greenleaf.net), one folder per
  `<org>/<repo>` with `full/`, one folder per quant, and a `supermodel.json` recording sources,
  commits and checksums. Manage the list in its UI.
- `tank/media/music` (its own dataset, so it's in the `tank/media` snapshots): music. `rose-cinema/`
  is rose-cinema's downloaded Apple Music track cache, which server03's rose-cinema stack mounts
  over NFS (export `/mnt/tank/media/music`, host 192.168.1.4 only, all I/O squashed to `apps:apps`;
  set by `TRACKS_VOLUME_*` on the Komodo stack). Media, this included, isn't backed up offsite.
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
| Offsite backup: restic → Hetzner Storage Box (cron, `backup/restic-backup.sh`) | 06:00 | 7 daily, 4 weekly, 12 monthly |
| Offsite backup age check (`backup.sh check-age 48`, cron): emails if the newest backup is > 48 h old or the repo is unreadable | 18:00 | |

`ssd` has autotrim on. The Patriot boot SSDs are left out of SMART tests because
their firmware doesn't keep a self-test log.
- Every app runs as TrueNAS's `apps` user (568:568), with TZ `Etc/UTC`.

## Migration notes (from the QNAP)

Plex and Jellyfin kept the QNAP's `/data` paths, so their libraries work unchanged.
The arr apps started on the QNAP's paths (`/tv`, `/movies`, `/downloads`) and were moved
to the single `/data` mount on 2026-12-10: root folders `/data/tv` and `/data/movies`,
SABnzbd `complete_dir` `/data/complete` and `download_dir` `/data/downloads/incomplete`.

## Offsite backup

`backup/restic-backup.sh` backs up app config (`ssd/config`, minus Plex/Jellyfin caches) and
the Google Drive copy (`tank/backup/gdrive-miker`), about 0.5 TB, to a Hetzner Storage Box
(BX11, Germany) over SFTP. Media is not backed up offsite. Each run snapshots the datasets first
so app databases are consistent, and the box's own daily snapshots (managed in Hetzner's console,
not reachable over SSH) protect against a compromised nas06 deleting the backups.

- Installed on nas06 as `/mnt/ssd/config/restic/backup.sh` with its `excludes`, SSH key
  (ECDSA P-384), `known_hosts` and repository `password` in the same root-only dataset. To
  update, copy the repo version over it (write to a temp file and `mv`, since a run may be in
  progress).
- The restic password is also in the owner's password manager. Without it the backup can't
  be read.
- Run restic by hand through the script, e.g. `backup.sh restic snapshots`,
  `backup.sh restic restore latest --target /tmp/r --include '/mnt/ssd/config/sonarr/.zfs/snapshot/restic'`.
  Backed-up paths include the snapshot part (`…/.zfs/snapshot/restic/…`), so include filters must too.
- Uses TrueNAS's bundled restic (`/usr/bin/restic`). Errors go to stderr, which the cron job
  emails; success is silent.
- A second cron job runs `backup.sh check-age 48` daily and sends mail through TrueNAS's mail
  settings (`mail.send`) if the newest backup is too old or the repo can't be read, so a backup
  job that silently stops running still gets noticed. (TrueNAS has no API for custom alerts in
  its UI, so this is email only.)

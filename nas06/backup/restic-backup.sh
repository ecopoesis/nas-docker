#!/bin/bash
# Nightly offsite backup: nas06 -> Hetzner Storage Box (u746836, Germany) with restic over SFTP.
#
# restic talks to the box through rclone's SFTP backend (`rclone serve restic`), not restic's
# own: restic's SFTP client runs every request through one SSH session and stalls on each
# ~96 ms round trip to Germany (~1 MiB/s measured), while rclone keeps many writes in flight
# (~15 MiB/s). Both ship with TrueNAS.
#
# Installed on nas06 as /mnt/ssd/config/restic/backup.sh and run by a TrueNAS cron job (root).
# Everything it needs lives in /mnt/ssd/config/restic (root-only, mode 700):
#   ssh_key, known_hosts   SSH login to the Storage Box (ECDSA P-384, key-only, port 23).
#                          known_hosts holds all three host key types; rclone's SSH library
#                          rejects the box if the type it negotiates isn't listed.
#   password               restic repository password (also in the owner's password manager)
#   excludes               paths left out (rebuildable caches)
#   cache/                 restic's local metadata cache
#
# What's backed up, each from a ZFS snapshot taken at the start of the run so app databases
# are consistent: app config (ssd/config, every app) and the Google Drive copy
# (tank/backup/gdrive-miker). Media is not backed up offsite.
#
# Usage: backup.sh            nightly run (backup, forget/prune, and a partial check on Sundays)
#        backup.sh restic ...  run any restic command against the repo, e.g. `backup.sh restic snapshots`
#
# Quiet on success; errors go to stderr so the TrueNAS cron job emails them.

set -euo pipefail

D=/mnt/ssd/config/restic
HOST=u746836.your-storagebox.de
USER_=u746836
SNAP=restic   # temporary ZFS snapshot name used for each run

export RESTIC_REPOSITORY="rclone:hz:restic"
export RESTIC_PASSWORD_FILE="$D/password"
export RESTIC_CACHE_DIR="$D/cache"
# rclone remote "hz", defined entirely in environment variables (no rclone.conf).
export RCLONE_CONFIG_HZ_TYPE=sftp RCLONE_CONFIG_HZ_HOST="$HOST" RCLONE_CONFIG_HZ_USER="$USER_" \
       RCLONE_CONFIG_HZ_PORT=23 RCLONE_CONFIG_HZ_KEY_FILE="$D/ssh_key" \
       RCLONE_CONFIG_HZ_KNOWN_HOSTS_FILE="$D/known_hosts" RCLONE_CONFIG_HZ_SHELL_TYPE=none

r() { restic -o rclone.args="serve restic --stdio --config /dev/null" -o rclone.connections=8 "$@"; }

if [[ "${1:-}" == "restic" ]]; then shift; r "$@"; exit; fi

# `backup.sh check-age [hours]` (separate daily cron job): email through TrueNAS's mail
# settings if the newest nightly backup is older than [hours] (default 48), or if the repo
# can't be read. Catches the backup job silently not running, which its own error mail can't.
if [[ "${1:-}" == "check-age" ]]; then
  max_h="${2:-48}"
  problem=""
  if ! json=$(r snapshots --no-lock --json --tag nightly --latest 1 2>&1); then
    problem="Could not read the restic repository on the Storage Box: ${json}"
  else
    age_h=$(printf '%s' "$json" | python3 -c '
import json, re, sys, datetime as dt
snaps = json.load(sys.stdin)
if not snaps: print(-1); sys.exit()
t = max(re.sub(r"(\.\d{6})\d*", r"\1", s["time"]).replace("Z", "+00:00") for s in snaps)
print(int((dt.datetime.now(dt.timezone.utc) - dt.datetime.fromisoformat(t)).total_seconds() // 3600))')
    if [[ "$age_h" == -1 ]]; then problem="The repository has no nightly backups yet."
    elif (( age_h > max_h )); then problem="The newest nightly backup is ${age_h} hours old (limit ${max_h})."
    fi
  fi
  if [[ -n "$problem" ]]; then
    exec 9>"$D/lock"
    flock -n 9 || problem="$problem A backup run is in progress right now (lock held)."
    msg="$problem

Check with: /mnt/ssd/config/restic/backup.sh restic snapshots
Job: TrueNAS cron 'restic offsite backup to Hetzner Storage Box' (06:00 UTC)."
    payload=$(python3 -c 'import json,sys; print(json.dumps({"subject": "nas06: offsite backup needs attention", "text": sys.argv[1]}))' "$msg")
    midclt call -j mail.send "$payload" >/dev/null 2>&1 || { echo "$msg" >&2; exit 1; }
  fi
  exit 0
fi

# One run at a time: a nightly run starting during a long one would destroy its snapshots.
exec 9>"$D/lock"
flock -n 9 || { echo "restic backup already running; skipping this run" >&2; exit 1; }

# Datasets to back up. ssd/config is recursive (one child per app); the restic dataset itself
# holds only this job's own key, password and cache, so it's left out.
SOURCES=(ssd/config tank/backup/gdrive-miker)

cleanup() {
  for ds in "${SOURCES[@]}"; do zfs destroy -r "$ds@$SNAP" 2>/dev/null || true; done
}
trap cleanup EXIT

cleanup   # a crashed earlier run may have left its snapshot behind
zfs snapshot -r ssd/config@$SNAP
zfs snapshot tank/backup/gdrive-miker@$SNAP

paths=()
while read -r ds mnt; do
  [[ "$ds" == ssd/config/restic ]] && continue
  [[ -d "$mnt/.zfs/snapshot/$SNAP" ]] && paths+=("$mnt/.zfs/snapshot/$SNAP")
done < <(zfs list -H -r -o name,mountpoint ssd/config tank/backup/gdrive-miker | grep -v '^ssd/config\s')

r unlock >/dev/null 2>&1 || true   # clears only stale locks
r backup --quiet --tag nightly --exclude-caches --exclude-file "$D/excludes" "${paths[@]}"
# Group by tag, not by path list, so adding an app (a new dataset path) doesn't start a new
# retention group and strand the old one.
r forget --quiet --tag nightly --group-by host,tags --keep-daily 7 --keep-weekly 4 --keep-monthly 12 --prune

# Sundays: verify repository structure and re-read a random 5% of the stored data.
if [[ "$(date -u +%u)" == 7 ]]; then
  r check --quiet --read-data-subset=5%
fi

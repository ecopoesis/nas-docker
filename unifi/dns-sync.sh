#!/usr/bin/env bash
#
# Sync UniFi local DNS (A records) with the hostnames Traefik serves.
#
# Reads every Host(`...`) rule from server03/traefik/docker-compose.yml and makes
# sure the UDM has an A record for it pointing at the proxy (server03), plus the
# devices listed in unifi/direct-hosts.txt that bypass the proxy. Creates
# missing records, fixes wrong ones, and lists (never deletes) records for the
# domain that Traefik no longer serves.
#
# Usage:
#   cp unifi/.env.example unifi/.env   # local UniFi admin creds (not a Ubiquiti cloud account)
#   DRY_RUN=1 unifi/dns-sync.sh        # show what would change
#   unifi/dns-sync.sh

set -euo pipefail
cd "$(dirname "$0")"

if [[ -f .env ]]; then set -a; . ./.env; set +a; fi
: "${UNIFI_USER:?set UNIFI_USER in unifi/.env}"
: "${UNIFI_PASS:?set UNIFI_PASS in unifi/.env}"
UDM="${UDM_HOST:-192.168.1.1}"
TARGET="${TARGET_IP:-192.168.1.4}"
DOMAIN="${DOMAIN:-82greenleaf.net}"
COMPOSE=../server03/traefik/docker-compose.yml
DRY="${DRY_RUN:-0}"

jar=$(mktemp); hdrs=$(mktemp)
trap 'rm -f "$jar" "$hdrs"' EXIT

jq -n --arg u "$UNIFI_USER" --arg p "$UNIFI_PASS" '{username:$u, password:$p}' |
  curl -skf -c "$jar" -D "$hdrs" -o /dev/null -H 'Content-Type: application/json' \
    --data @- "https://$UDM/api/auth/login" || { echo "UniFi login failed" >&2; exit 1; }
csrf=$(grep -i '^x-csrf-token:' "$hdrs" | awk '{print $2}' | tr -d '\r')

api() { curl -skf -b "$jar" -H "X-CSRF-Token: $csrf" -H 'Content-Type: application/json' "$@"; }
base="https://$UDM/proxy/network/v2/api/site/default/static-dns"

existing=$(api "$base")

# "name ip" pairs: every Traefik Host() -> the proxy, plus direct-hosts.txt entries
# (devices that bypass the proxy).
pairs=$(
  grep -oE 'Host\(`[^`]+`\)' "$COMPOSE" | sed -E "s/^Host\(\`(.*)\`\)\$/\1 $TARGET/"
  [[ -f direct-hosts.txt ]] && grep -vE '^\s*(#|$)' direct-hosts.txt | awk '{print $1, $2}'
)
pairs=$(sort -u <<<"$pairs")

while read -r name ip; do
  rec=$(jq -c --arg n "$name" 'map(select(.key == $n)) | first // empty' <<<"$existing")
  if [[ -z "$rec" ]]; then
    echo "create  $name -> $ip"
    [[ "$DRY" == 1 ]] || api -X POST "$base" -o /dev/null --data \
      "$(jq -n --arg n "$name" --arg ip "$ip" '{key:$n, value:$ip, record_type:"A", enabled:true}')"
  elif [[ $(jq -r '"\(.record_type) \(.value) \(.enabled)"' <<<"$rec") != "A $ip true" ]]; then
    echo "update  $name -> $ip (was $(jq -r '"\(.record_type) \(.value) enabled=\(.enabled)"' <<<"$rec"))"
    [[ "$DRY" == 1 ]] || api -X PUT "$base/$(jq -r '._id' <<<"$rec")" -o /dev/null --data \
      "$(jq -c --arg ip "$ip" '.value=$ip | .record_type="A" | .enabled=true' <<<"$rec")"
  else
    echo "ok      $name"
  fi
done <<<"$pairs"

# Records for the domain that nothing above wants any more: report only.
jq -r --arg d ".$DOMAIN" '.[] | select(.key | endswith($d)) | .key' <<<"$existing" | sort -u |
  comm -23 - <(awk '{print $1}' <<<"$pairs" | sort -u) | sed 's/^/stale   /'

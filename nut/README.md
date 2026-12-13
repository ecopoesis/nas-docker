# NUT — UPS-triggered clean shutdown

Brings every machine down cleanly when the **Vertiv GXT5** UPS is about to run out of
battery. Since 2026-12-13 the UPS is read over the network from its **Vertiv IntelliSlot
Unity card** (`ups01`, 192.168.1.6, sw02 port 20) with SNMPv3; the USB cable to server03
was removed.

## Topology

```
     Vertiv GXT5 ── IntelliSlot Unity card (ups01, 192.168.1.6)
                  │ SNMPv3 (udp/161)
            ┌─────┴───────────────────────────────┐
            │ server03 (192.168.1.4)               │
            │                                      │
            │  ┌────────────────────────────────┐  │
            │  │ nut-upsd container (Portainer)  │  │   ← this stack
            │  │  snmp-ups driver + upsd :3493   │  │
            │  └────────────────────────────────┘  │
            │  upsmon (native, PRIMARY) ──────────┐ │
            └──────────────────────────────────── │ ┘
                  │ tcp/3493                       │ runs SHUTDOWNCMD
                  │                                ▼
     ┌────────────┴───────────┐            shuts down server03
     ▼                        ▼            + SSH poweroff UDM
 homebridge01            UDM Pro
 (192.168.16.40)         (192.168.1.1)
 upsmon (native,         powered off via
  SECONDARY)             ssh ubnt-systool poweroff
 shuts itself down       (best-effort)
```

- **`upsd` + driver are containerized** (this stack) — that's the part you deploy in
  Portainer.
- **`upsmon` runs natively on each Ubuntu host.** The process that actually powers a
  box off must be a host root process, independent of the Docker daemon (which may be
  dying during a power event). See the fragility discussion in the repo history.
- One shared monitor account (`upsmon` / `NUT_PASSWORD`) is used by every upsmon.

## 1. Deploy the NUT server stack (server03, via Portainer)

**Prerequisite (one-time, on server03):** the stack bind-mounts the GXT5 driver
definition from the host. Place it first, then replace the two `SET_ON_SERVER03_ONLY`
placeholders with the SNMPv3 passphrases of user `nut` on the card:

```bash
sudo mkdir -p /opt/containers/nut
sudo install -m 640 nut/local/ups.conf /opt/containers/nut/ups.conf
sudo editor /opt/containers/nut/ups.conf
```

**The card (Unity web UI, https://192.168.1.6):** SNMP must be enabled under
*Communications → Supported Protocols*, the SNMPv3 engine enabled under *SNMP*, and a
read-only SNMPv3 user `nut` with SHA authentication and AES privacy. Without the protocol
switch the card doesn't answer SNMP at all (every request times out). Verify from server03:
`docker exec nut-upsd upsc gxt5` should show `driver.name: snmp-ups`.

Portainer → **Stacks → Add stack → Git repository**:

| Field | Value |
|-------|-------|
| Repository URL | `https://github.com/ecopoesis/nas-docker` |
| Compose path | `nut/docker-compose.yml` |
| Environment variables | `NUT_PASSWORD` (strong password) and `PEANUT_WEB_PASSWORD` (dashboard login) |

The stack includes **PeaNUT**, a web dashboard at `http://192.168.1.4:8080` (login
`admin` / `PEANUT_WEB_PASSWORD`). It reaches upsd by container name; its NUT connection
is pre-seeded in `/opt/containers/peanut/settings.yml`. That dir must exist and be owned
by uid/gid 1000 before deploy:

```bash
sudo mkdir -p /opt/containers/peanut && sudo chown 1000:1000 /opt/containers/peanut
# then create settings.yml pointing NUT_SERVERS at HOST nut-upsd, PORT 3493,
# USERNAME upsmon, PASSWORD <NUT_PASSWORD>  (see repo history / wiki for the format)
```

Deploy. Then verify the UPS is being read (from server03):

```bash
docker exec nut-upsd upsc gxt5
```

You should see `ups.status: OL`, `battery.charge: 100`, `battery.runtime` (seconds),
`ups.model: GXT5 LI`, etc. (Verified working on this unit: runtime is reported
correctly in seconds, ~43-49 min at full charge.) If you get `Driver not connected`,
check the card answers SNMP from server03 and the passphrases in the host file match.

> **Why `/opt/containers/nut/ups.conf` exists:** the SNMP driver needs settings (host,
> MIB, SNMPv3 credentials) this image's env-only config can't express, and the
> passphrases must stay out of git. (It started out for the USB era, when the GXT5
> `10af:1000` had to be forced with an explicit productid.) The driver section is therefore
> bind-mounted from a pre-created host file to `/etc/nut/local/ups.conf` (the image
> copies it to `/etc/nut/ups.conf` on startup). A pre-created absolute-path file is used
> because Portainer doesn't render inline compose `configs`, a missing bind source gets
> created as a directory, and a read-only *directory* mount makes the image abort.
> Shutdown triggers on the UPS's own `LB` low-battery flag regardless of the runtime
> number.

> Passwords stay out of git: `NUT_PASSWORD` is set in the Portainer stack environment
> (or a local, git-ignored `nut/.env` — see `.env.example`). The image can also read a
> Docker secret named `nut-upsd-password` instead.

## 2. Install the shutdown agent on each host (native upsmon)

Use the **same** `NUT_PASSWORD` everywhere.

**server03** (primary — monitors the local container, shuts down the host, powers off
the UDM):
```bash
cd nut/host/server03
sudo NUT_PASSWORD='your-strong-password' bash install.sh
```

**homebridge01** (secondary — monitors server03 over the network):
```bash
cd nut/host/homebridge01
sudo NUT_PASSWORD='your-strong-password' bash install.sh
```

Each script installs `nut-client`, writes `/etc/nut/nut.conf` (`MODE=netclient`) and
`/etc/nut/upsmon.conf`, and enables `nut-monitor`. Check status:
```bash
systemctl status nut-monitor
upsc gxt5@192.168.1.4 ups.status   # from either host
```

> **Cross-VLAN note:** homebridge01 (`192.168.16.x`) reaches server03 (`192.168.1.x`)
> through the UDM. If `upsc gxt5@192.168.1.4` times out from homebridge01, add a UniFi
> firewall rule allowing `192.168.16.0/24 → 192.168.1.4 tcp/3493`.

## 3. UDM Pro shutdown (optional but recommended)

See [`host/udm/README.md`](host/udm/README.md). One-time SSH-key setup; until then the
UDM poweroff is a harmless no-op and server03 still shuts down fine.

## 4. BIOS: auto power-on (do this on server03 and homebridge01)

Because the driver is containerized, NUT does **not** tell the UPS to cut power at the
end of shutdown ("kill power" is skipped). Consequence: after a clean shutdown the
machines stay off until mains is restored. Set each machine's BIOS/UEFI to
**Restore on AC Power Loss = Power On** so they boot automatically when power returns.
nas06 (also a NUT secondary, configured in TrueNAS) does this through its BMC:
`ipmitool chassis policy always-on` (set 2026-12-13; it had been always-off).

## How the shutdown actually fires

1. Mains fails → UPS reports `OB` (on battery). Everything keeps running.
2. Battery drains to the UPS's low-battery threshold → UPS reports `OB LB`.
3. server03's primary `upsmon` sets the **FSD** flag on `upsd`.
4. homebridge01 (secondary) sees FSD → runs its `SHUTDOWNCMD` → halts.
5. server03 waits `HOSTSYNC` (15s) for the secondary to disconnect, then runs
   `nut-shutdown.sh` → SSH-poweroff the UDM (best-effort) → halts server03.
6. Power returns → BIOS auto power-on brings the machines back.

## Files

| Path | Purpose |
|------|---------|
| `docker-compose.yml` | NUT server stack (driver + upsd) for Portainer |
| `local/ups.conf` | GXT5 SNMP driver def (passphrase placeholders); real copy at `/opt/containers/nut/ups.conf` on server03 |
| `.env.example` | template for `NUT_PASSWORD` |
| `host/server03/install.sh` | native upsmon (primary) installer |
| `host/server03/nut-shutdown.sh` | primary SHUTDOWNCMD (UDM poweroff + halt) |
| `host/homebridge01/install.sh` | native upsmon (secondary) installer |
| `host/udm/README.md` | UDM Pro SSH-poweroff setup |

# vps-update

Regular system update for a Debian/Ubuntu VPS. Installs **security patches
daily** by default, can optionally apply all updates, and can reboot when a
kernel/library update requires it.

## Files

| File | Purpose |
| --- | --- |
| `vps-update.sh` | The update script (installed as `/usr/local/sbin/vps-update`) |
| `vps-update.conf.example` | Settings, copied to `/etc/vps-update/vps-update.conf` |
| `systemd/vps-update.timer` | Schedule (daily 03:30 + random delay) |
| `systemd/vps-update.service` | Runs the script once per trigger |
| `install.sh` | Installs everything and enables the timer |

## Install

```bash
# on the VPS, as root
git clone <this repo> && cd Autoupdate/vps-update
sudo ./install.sh
```

## Use

```bash
sudo vps-update --dry-run          # show what would be installed, change nothing
sudo vps-update                    # run now (mode from config, default: security)
sudo vps-update --mode full        # run now with all updates
sudo vps-update --reboot           # run now and reboot if required

systemctl list-timers vps-update.timer   # next scheduled run
tail -f /var/log/vps-update.log          # log of all runs
journalctl -u vps-update.service         # same output via systemd
```

## Configuration

`/etc/vps-update/vps-update.conf`:

- `MODE="security"` — `security` (recommended) or `full`.
- `AUTO_REBOOT="yes"` — reboot automatically when an update requires it
  (default in the example config). Set to `no` to only log that a reboot is needed.
  Existing installs keep their current config; edit `/etc/vps-update/vps-update.conf`
  to change it.
- `REBOOT_DELAY_MIN=5` — minutes between scheduling and performing the reboot.
- `AUTOREMOVE="yes"` — remove unused packages afterwards.

Change the schedule with `sudo systemctl edit --full vps-update.timer`
(`OnCalendar=`), then `sudo systemctl daemon-reload`.

## How it works

1. `apt-get update` refreshes the package index.
2. `security` mode: installs `unattended-upgrades` if missing and runs it. It
   only applies packages from the security origins listed in
   `/etc/apt/apt.conf.d/50unattended-upgrades`.
   `full` mode: `apt-get full-upgrade`.
3. Removes unused packages and cleans the cache.
4. Checks `/var/run/reboot-required` and reboots only if you enabled it.

A lock file prevents overlapping runs. Every run is logged to
`/var/log/vps-update.log`.

## Options for scheduling and patching

Pick one. The toolbox setup above is option A.

**A. This toolbox (recommended)** — systemd timer + script.
Explicit logs, dry-run, optional controlled reboot, works the same on every VPS.
Needs a little maintenance (you own the script).

**B. `unattended-upgrades` only** — the distribution's own mechanism, no custom code.
`sudo apt install unattended-upgrades && sudo dpkg-reconfigure -plow unattended-upgrades`.
Installs security updates automatically; enable `Unattended-Upgrade::Automatic-Reboot`
in `/etc/apt/apt.conf.d/50unattended-upgrades` if you want reboots. Least effort,
but less visibility and no unified toolbox.

**C. Cron instead of systemd timer** — `/etc/cron.d/vps-update`:
```
30 3 * * * root /usr/local/sbin/vps-update >/dev/null 2>&1
```
Works, but no `Persistent=true` catch-up after downtime and no
`systemctl list-timers` overview.

**Reboots:** kernel and glibc patches only take effect after a reboot. With
`AUTO_REBOOT="yes"` the script reboots only when `/var/run/reboot-required` is
present, `REBOOT_DELAY_MIN` minutes after the run. The daily run at 03:30 keeps
the downtime in a quiet window. Reboots are scheduled with `shutdown -r`, so
`sudo shutdown -c` cancels a pending one.

## Notes

- Test on a non-critical VPS first; run `--dry-run` before the first real run.
- Services are restarted by apt/needrestart as needed; a reboot is only needed
  for kernel and some core libraries.
- Works on Debian 11+ and Ubuntu 20.04+ (systemd required).

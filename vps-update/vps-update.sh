#!/usr/bin/env bash
#
# vps-update - regular system update for a Debian/Ubuntu VPS
#
# Modes:
#   security  (default) install security updates only (via unattended-upgrades,
#             which uses the distribution's security origins)
#   full      apply all pending updates (apt-get full-upgrade)
#
# Usage:
#   vps-update [--mode security|full] [--dry-run] [--reboot] [--help]
#
# Settings are read from $VPS_UPDATE_CONF (default: /etc/vps-update/vps-update.conf).
# Logs go to $VPS_UPDATE_LOG (default: /var/log/vps-update.log) and to stdout,
# so `journalctl -u vps-update.service` shows them as well.
#
set -euo pipefail

CONF_FILE="${VPS_UPDATE_CONF:-/etc/vps-update/vps-update.conf}"
LOG_FILE="${VPS_UPDATE_LOG:-/var/log/vps-update.log}"
LOCK_FILE="${VPS_UPDATE_LOCK:-/run/vps-update.lock}"

# Defaults, can be overridden in the config file
MODE="security"
AUTO_REBOOT="no"
REBOOT_DELAY_MIN=5
AUTOREMOVE="yes"

if [[ -r "$CONF_FILE" ]]; then
  # shellcheck source=/dev/null
  source "$CONF_FILE"
fi

DRY_RUN="no"
REBOOT_OVERRIDE="no"

usage() {
  cat <<'EOF'
vps-update - regular system update for a Debian/Ubuntu VPS

Usage: vps-update [options]

  --mode security|full  security: only security updates (default)
                        full:     all pending updates
  --dry-run             show what would be done, change nothing
  --reboot              reboot after the run if an update requires it
                        (overrides AUTO_REBOOT=no from the config)
  -h, --help            show this help

Config file: /etc/vps-update/vps-update.conf
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)     MODE="${2:?--mode needs a value}"; shift 2 ;;
    --dry-run)  DRY_RUN="yes"; shift ;;
    --reboot)   REBOOT_OVERRIDE="yes"; shift ;;
    -h|--help)  usage; exit 0 ;;
    *)          echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$MODE" in
  security|full) ;;
  *) echo "Invalid MODE '$MODE' (use security or full)" >&2; exit 2 ;;
esac

if [[ "$(id -u)" -ne 0 ]]; then
  echo "vps-update must be run as root" >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
APT_OPTS=(-y -q -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

# From here on, everything (stdout and stderr) is also written to the log file.
mkdir -p "$(dirname "$LOG_FILE")"
exec > >(tee -a "$LOG_FILE") 2>&1

log() { printf '%s [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" "$2"; }

on_exit() {
  local rc=$?
  if (( rc == 0 )); then
    log INFO "run finished successfully"
  else
    log ERROR "run failed with exit code $rc"
  fi
}
trap on_exit EXIT

# Prevent two runs (e.g. timer + manual call) from overlapping
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  log WARN "another vps-update run is still active, exiting"
  exit 0
fi

log INFO "run started: mode=$MODE dry_run=$DRY_RUN"

log INFO "refreshing package index"
apt-get update -q

if [[ "$MODE" == "security" ]]; then
  log INFO "ensuring unattended-upgrades is installed"
  # python3-apt is needed at runtime but not always pulled in automatically
  apt-get install "${APT_OPTS[@]}" unattended-upgrades python3-apt

  if [[ "$DRY_RUN" == "yes" ]]; then
    log INFO "dry run: security updates that would be installed"
    unattended-upgrade --dry-run -v
  else
    log INFO "installing security updates"
    unattended-upgrade -v
  fi
else
  if [[ "$DRY_RUN" == "yes" ]]; then
    log INFO "dry run: updates that would be installed"
    apt-get -s -q full-upgrade
  else
    log INFO "installing all updates (full-upgrade)"
    apt-get "${APT_OPTS[@]}" full-upgrade
  fi
fi

if [[ "$DRY_RUN" == "no" && "$AUTOREMOVE" == "yes" ]]; then
  log INFO "removing unused packages and cleaning the package cache"
  apt-get "${APT_OPTS[@]}" autoremove --purge
  apt-get -q clean
fi

if [[ -f /var/run/reboot-required ]]; then
  pkgs="$(sort -u /var/run/reboot-required.pkgs 2>/dev/null | tr '\n' ' ' || true)"
  log WARN "reboot required${pkgs:+ (packages: $pkgs)}"

  if [[ "$DRY_RUN" == "no" && ( "$REBOOT_OVERRIDE" == "yes" || "$AUTO_REBOOT" == "yes" ) ]]; then
    log INFO "scheduling reboot in $REBOOT_DELAY_MIN minute(s)"
    shutdown -r "+$REBOOT_DELAY_MIN" "vps-update: reboot after system updates"
  else
    log INFO "automatic reboot disabled, please reboot manually when convenient"
  fi
else
  log INFO "no reboot required"
fi

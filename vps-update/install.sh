#!/usr/bin/env bash
#
# Installs vps-update and its systemd timer on the VPS.
# Run as root from the vps-update directory:  sudo ./install.sh
#
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Please run as root (sudo ./install.sh)" >&2
  exit 1
fi

install -m 0755 "$HERE/vps-update.sh" /usr/local/sbin/vps-update

install -d -m 0755 /etc/vps-update
if [[ ! -e /etc/vps-update/vps-update.conf ]]; then
  install -m 0644 "$HERE/vps-update.conf.example" /etc/vps-update/vps-update.conf
  echo "Created /etc/vps-update/vps-update.conf (existing file would be kept)"
fi

install -m 0644 "$HERE/systemd/vps-update.service" "$HERE/systemd/vps-update.timer" /etc/systemd/system/

systemctl daemon-reload
systemctl enable --now vps-update.timer

echo
echo "Installed. Next run(s):"
systemctl list-timers vps-update.timer --no-pager
echo
echo "Test with:   sudo vps-update --dry-run"
echo "Logs:        tail -f /var/log/vps-update.log   or   journalctl -u vps-update.service"

#!/usr/bin/env bash
# First-time host preparation: creates config and data directories with the
# right ownership and an acme.json with the mode Traefik requires.
set -euo pipefail

cd "$(dirname "$0")/.."

if [ ! -f .env ]; then
  cp .env.example .env
  echo "Created .env from .env.example. Edit it, then run this script again."
  exit 1
fi

set -a
# shellcheck disable=SC1091
. ./.env
set +a

: "${DATA_DIR:?DATA_DIR is not set in .env}"
: "${PUID:?PUID is not set in .env}"
: "${PGID:?PGID is not set in .env}"

mkdir -p \
  config/wireguard \
  config/traefik/letsencrypt \
  config/prowlarr \
  config/sonarr \
  config/radarr \
  config/sabnzbd \
  config/jellyfin/cache

# Traefik refuses to start if acme.json is group/world readable.
touch config/traefik/letsencrypt/acme.json
chmod 600 config/traefik/letsencrypt/acme.json

mkdir -p \
  "$DATA_DIR/usenet/incomplete" \
  "$DATA_DIR/usenet/complete" \
  "$DATA_DIR/media/tv" \
  "$DATA_DIR/media/movies"

chown -R "$PUID:$PGID" config "$DATA_DIR" 2>/dev/null || \
  echo "Warning: could not chown to $PUID:$PGID (run as root or fix ownership manually)."

echo "Done. Next: docker compose config && docker compose up -d"

# Usenet "arr" stack

Docker Compose stack for a Usenet-based media pipeline:

| Service    | Role                                  | URL                         |
|------------|---------------------------------------|-----------------------------|
| Prowlarr   | Indexer manager                       | `https://prowlarr.<DOMAIN>` |
| Sonarr     | TV automation                         | `https://sonarr.<DOMAIN>`   |
| Radarr     | Movie automation                      | `https://radarr.<DOMAIN>`   |
| SABnzbd    | Usenet downloader                     | `https://sabnzbd.<DOMAIN>`  |
| Jellyfin   | Media server                          | `https://jellyfin.<DOMAIN>` |

Traefik routes each subdomain to its container and terminates TLS.
WireGuard is the only way in: the web UIs are reachable only from VPN clients.

## Architecture

```
          Internet
              │  UDP 51820 (only published port)
              ▼
 ┌──────────────────────────────────────────────────────────┐
 │ Host                                                     │
 │  ┌──────────────┐        usenet-proxy 172.30.0.0/24     │
 │  │ wireguard    │ 172.30.0.2                            │
 │  │ (VPN gateway)│────────────┐                          │
 │  └──────────────┘            ▼                          │
 │                      ┌──────────────┐  Host rules       │
 │                      │ traefik      │  → subdomains     │
 │                      │ 172.30.0.10  │  TLS (LE, DNS-01) │
 │                      └─┬──┬──┬──┬──┬─┘                   │
 │                        ▼  ▼  ▼  ▼  ▼                     │
 │      prowlarr sonarr radarr sabnzbd jellyfin            │
 │                                                          │
 │  /srv/media  ── bind-mounted as /data into arr + SAB    │
 └──────────────────────────────────────────────────────────┘
```

Design decisions:

- **Nothing but WireGuard is published.** Traefik, the apps and Jellyfin have no
  `ports:`, so there is no Docker-published port that a host firewall would
  have to catch. The only inbound surface is UDP 51820.
- **No inbound 80/443 and no HTTP-01 challenge.** Let's Encrypt certificates
  are issued with a DNS-01 challenge (Cloudflare by default), so TLS works even
  though the stack is not on the internet.
- **Private IP in public DNS.** `*.<DOMAIN>` points at `172.30.0.10`, the
  proxy's address. Clients can resolve the names, but only reach that address
  through the VPN.
- **Fixed proxy subnet** (`172.30.0.0/24`) so the VPN route and the Traefik
  address are stable.
- **One data tree, one mount.** `DATA_DIR` is mounted as `/data` in Sonarr,
  Radarr and SABnzbd, so completed downloads are *hardlinked* into the library
  instead of copied. Keep it on a single filesystem.
- **Jellyfin's library is read-only** (`/data/media:ro`).
- **Split tunnel by default.** Clients send only `172.30.0.0/24` through the
  VPN. Set `WG_ALLOWEDIPS=0.0.0.0/0` to route everything.

## Requirements

- A Linux host with Docker Engine and the Compose plugin (v2).
- A domain whose DNS is on Cloudflare (or another provider supported by
  Traefik's DNS-01 integration; see "Changing the DNS provider").
- A public IP or hostname for the VPN endpoint, and the ability to forward
  UDP 51820 to the host (or run the stack on a host with a public address).
- A Usenet provider account and an NZB indexer account.
- Enough disk for the `DATA_DIR` tree.

## Quick start

```bash
git clone <this repo> usenet-stack && cd usenet-stack

# 1. Create .env from the template (first run exits so you can edit it)
./scripts/init.sh
$EDITOR .env          # DOMAIN, ACME_EMAIL, CF_DNS_API_TOKEN, WG_SERVERURL, DATA_DIR, PUID/PGID, TZ

# 2. Create directories and ownership, then validate the config
./scripts/init.sh
docker compose config --quiet

# 3. Start
docker compose up -d
docker compose logs -f traefik    # watch for certificate issuance
```

### DNS

In your DNS zone, create one record:

```
*.media.example.com.   A   <proxy private IP>   ; 172.30.0.10
```

Use your `DOMAIN` in place of `media.example.com`. The address is private, so the
record is harmless in public DNS. For clients that don't use the VPN resolver,
it's also fine to put the names in `/etc/hosts` on the device instead.

Traefik needs a Cloudflare token with `Zone → DNS → Edit` on the zone. It only
writes temporary `_acme-challenge` TXT records.

## VPN access

The WireGuard container creates one peer per entry in `WG_PEERS`. Client
configs and QR codes are written to `config/wireguard/`:

```bash
ls config/wireguard/                 # peer1/, peer2/, ...
cat config/wireguard/peer_laptop/peer_laptop.conf
```

Import the config into the WireGuard app on each device. Then open
`https://sonarr.<DOMAIN>` and the other UIs.

To add a peer, append its name to `WG_PEERS` and run `docker compose up -d wireguard`.
Existing peers keep their keys and configs. To remove a peer, delete its
`config/wireguard/peer_<name>/` directory and restart the container.

Without the VPN, the web UIs are unreachable: no port 443 is published.

## First-run configuration

Each app keeps its state under `config/<app>/`. The order below matters.

1. **Set authentication on every arr app.** Settings → General → Authentication →
   *Forms* → *Enabled* / *Required*. Do this before exposing the UIs. The
   endpoints are VPN-only, but the defense is cheap.
2. **SABnzbd host whitelist.** SABnzbd rejects requests whose `Host` header is
   not whitelisted. In Config → Special → `host_whitelist`, add
   `sabnzbd.<DOMAIN>, sabnzbd`. Then set the Usenet server under Config → Servers.
   Paths: Config → Folders → *Temporary Download Folder* `/data/usenet/incomplete`,
   *Completed Download Folder* `/data/usenet/complete`.
3. **Sonarr and Radarr → Download client.** Add *SABnzbd*, host `sabnzbd`, port
   `8080`, with the SABnzbd API key. Use category `tv` in Sonarr and `movies` in Radarr.
   Set *Root folders*: `/data/media/tv` (Sonarr), `/data/media/movies` (Radarr).
4. **Prowlarr → Settings → Apps.** Add Sonarr (`http://sonarr:8989`) and Radarr
   (`http://radarr:7878`), each with its API key. Use "Full Sync". Add your
   indexers under Indexers; Prowlarr pushes them to the apps.
5. **Jellyfin.** Run the setup wizard. Add libraries *Shows* → `/data/media/tv`
   and *Movies* → `/data/media/movies`.

Container-to-container calls use service names on `usenet-proxy` (`sonarr`,
`radarr`, `sabnzbd`, `prowlarr`). The browser uses the public subdomains.

## Operations

```bash
docker compose ps
docker compose logs -f <service>
docker compose pull && docker compose up -d     # update images
docker compose down                             # stop (keeps config/ and data)
```

Back up `config/` and `.env`. Media does not need backing up in this design.

## Hardening notes

- **Pin image tags** before production. The compose file uses `latest` for the
  linuxserver and Jellyfin images and `traefik:v3.3`. Change them to exact
  versions and upgrade deliberately.
- **Docker socket.** Traefik reads the socket read-only. Anything that can talk
  to the socket can control the host. For a stricter setup, put a socket proxy
  (for example `tecnativa/docker-socket-proxy`) in front of it.
- **Secrets.** `.env` and `config/` contain API keys, VPN private keys and
  the ACME account key. Both are git-ignored. Keep them out of commits.
- **Jellyfin.** It is the only app that might need to be reachable without the
  VPN (for example for a TV app on a mobile network). If you change that,
  expose only `jellyfin.<DOMAIN>` through a second entrypoint with its own
  firewall rule, and keep the arr apps VPN-only.
- **Hardware transcoding.** Uncomment `devices: /dev/dri` in Jellyfin and
  enable the hardware acceleration in its dashboard.

## Changing the DNS provider

Set `provider` in `traefik/traefik.yml` and the matching token variable in
`docker-compose.yml` (`CF_DNS_API_TOKEN` is Cloudflare-specific). The supported
provider names and variables are listed in the lego DNS provider docs that
Traefik uses.

## Layout

```
.
├── docker-compose.yml        # Services, networks, routing labels
├── .env.example              # Template for .env (copy, don't commit .env)
├── traefik/traefik.yml       # Traefik static config (entrypoints, ACME, Docker provider)
├── scripts/init.sh           # Creates config/ and DATA_DIR tree, fixes ownership
└── config/                   # Created at runtime (git-ignored)
```

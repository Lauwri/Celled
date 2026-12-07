# ORIGIN deployment

ORIGIN ships as three artefacts built from the same project: the **web client** (static files, installable PWA), the
**game server** (headless Godot) and the **native clients** (desktop exports; Android and iOS are configuration only).
Production runs two containers: Caddy (HTTPS, static web build, WebSocket and health proxy) and the game server.

```
browser ──https──> Caddy :443 ──/ws──────> server :24565   (WebSocket, TLS terminated by Caddy)
                          ├──/health────> server :24566   (JSON health)
                          └── everything else: static build in /srv/web (precompressed .br/.gz, SPA fallback)
```

## Requirements

| Need | For |
|---|---|
| Docker 24+ with the compose plugin, outbound network for the first build | production / container dev |
| A DNS name pointing at the host, ports 80 and 443 reachable | automatic HTTPS (Let's Encrypt / ZeroSSL via Caddy) |
| Godot 4.4.1 on PATH (`godot`), export templates for 4.4.1 | exports and tests on a dev machine |
| Python 3 (stdlib only) | `scripts/web_stamp.py`, `scripts/serve_web.py` |
| Node 22 + `playwright` with Chromium | browser tests |
| `brotli` CLI or the Python `brotli` module (optional) | smaller precompressed files; without either, `web_stamp.py` falls back to Node's zlib, and without Node only `.gz` is written |
| Pillow | only to re-generate icons (`scripts/gen_icons.py`); the PNGs are committed |

## Configuration (`.env`)

Copy `.env.example` to `.env` (never commit it). Every variable is documented there. The important ones:

| Variable | Default | Meaning |
|---|---|---|
| `ORIGIN_DOMAIN` | required in prod | public DNS name; Caddy obtains the certificate for it |
| `ORIGIN_HTTP_PORT` / `ORIGIN_HTTPS_PORT` | 80 / 443 | published host ports (certificate issuance needs the standard ports) |
| `ORIGIN_SERVER_URL` | empty (same host, `/ws`) | `wss://` endpoint written to `config.js` for the web client |
| `ORIGIN_PUBLIC_URL` | empty | base for shareable links when it differs from the page address |
| `ORIGIN_BASE_PATH` | `/` | sub-path deployment for `web_stamp.py` / the dev static server (shipped Caddyfile = domain root) |
| `ORIGIN_ENV`, `ORIGIN_SECURE_TRANSPORT` | `production`, `1` in compose | server mode; secure transport means TLS is terminated in front of it |
| `ORIGIN_DATA_DIR` | `/data` (volume) | accounts, leaderboards, replays |
| `ORIGIN_MAX_CLIENTS`, `ORIGIN_MAX_MATCHES` | 200, 20 | capacity limits |
| `ORIGIN_TLS_CERT`, `ORIGIN_TLS_KEY` | empty | only if the server should terminate TLS itself |
| `GODOT_URL`, `GODOT_TEMPLATES_URL`, `GODOT_VERSION`, `GODOT_SHA512`, `GODOT_TEMPLATES_SHA512` | GitHub release URLs | Docker build arguments (below) |

The server interface the deployment relies on (owned by the server code):
`godot --headless --path /app -- --server --port=24565 --health-port=24566`, health = `GET /health` (JSON) on the health port.

## Development

```bash
scripts/dev.sh                 # exports build/web if missing, starts the server (when server/ exists) and the static server
                               # -> http://localhost:8080  (/solo /play /join/CODE ...  ?test=1 for the automation hooks)
scripts/dev.sh --rebuild       # force a fresh web export
scripts/server.sh              # the game server alone (reads .env)
docker compose -f deploy/docker-compose.dev.yml up --build   # Caddy (plain HTTP :8080, optional tls internal :8443) + server container
```

`deploy/Caddyfile.dev` serves plain HTTP on `:8080`; a second site block on `https://localhost:8443` uses `tls internal`
(Caddy's own CA, browsers warn). The dev static server (`scripts/serve_web.py`) has no `/ws` proxy, so `dev.sh` writes
`config.js` with `window.ORIGIN_SERVER_URL = "ws://127.0.0.1:<port>"`.

## Production bring-up

```bash
cp .env.example .env && $EDITOR .env      # set ORIGIN_DOMAIN (and mirrors if GitHub is unreachable from the build host)
scripts/deploy.sh                         # validates, builds both images, `docker compose up -d`, waits for health
scripts/deploy.sh --no-build              # restart without rebuilding
scripts/deploy.sh --down
```

`deploy/docker-compose.yml`: `server` (not published, `ORIGIN_ENV=production`, `ORIGIN_SECURE_TRANSPORT=1`, named volume
`origin-data`, health check, `restart: unless-stopped`, `cap_drop: ALL`, `no-new-privileges`) and `caddy` (publishes 80/443/443-udp,
volumes `caddy-data` for certificates and `caddy-config`, health check through Caddy's admin endpoint inside the container).
Caddy waits for the server to be healthy.

### Docker images

* `deploy/Dockerfile.server`: downloads Godot, runs `--import` at build time (so the class cache and import data are baked in),
  runs as the non-root user `origin` (uid 10001), data volume `/data`, `HEALTHCHECK` against `/health`.
* `deploy/Dockerfile.web`: stage 1 downloads Godot + the web export templates and runs `scripts/export_web.sh`; stage 2 is
  `caddy:2-alpine` with the build in `/srv/web` and `deploy/Caddyfile`.
* Build arguments (no binaries are stored in git): `GODOT_VERSION`, `GODOT_URL` (the `Godot_v<version>_linux.x86_64.zip`),
  `GODOT_TEMPLATES_URL` (the `..._export_templates.tpz`), optional `GODOT_SHA512` / `GODOT_TEMPLATES_SHA512`, and for the web image
  `ORIGIN_SERVER_URL` / `ORIGIN_PUBLIC_URL`. Use them for mirrors, e.g.
  `docker build -f deploy/Dockerfile.server --build-arg GODOT_URL=https://mirror.example/Godot_v4.4.1-stable_linux.x86_64.zip .`
  (in compose set `GODOT_URL` / `GODOT_TEMPLATES_URL` in `.env`).
* `deploy/*.dockerignore` keep `.git`, `build`, `.godot`, docs and tests out of the build contexts.

## TLS, WSS and security headers

Caddy gets and renews certificates automatically for `ORIGIN_DOMAIN`; state lives in the `caddy-data` volume (back it up or
you will re-issue certificates, which is rate limited). The browser connects to `wss://<domain>/ws`; Caddy forwards to the
server as plain WebSocket inside the compose network. The client derives that URL from the page address
(`Platform.default_server_url()`), overridable with `ORIGIN_SERVER_URL`.

`deploy/origin-site.caddy` (shared by both Caddyfiles) sets: `Content-Security-Policy`
(`default-src 'self'; script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval'; connect-src 'self' blob: data: wss:; worker-src 'self' blob:; ...; frame-ancestors 'none'`),
`X-Content-Type-Options`, `Referrer-Policy`, `Permissions-Policy`, HSTS (production only), and removes `Server`. There is **no**
COOP/COEP requirement: the web build is single-threaded. `'unsafe-inline'` is needed because the HTML shell is one self-contained file;
`unsafe-eval` is *not* needed because the platform layer calls a pre-installed JavaScript bridge instead of `eval`. If the game server is on
another host the `wss:` source already allows it.

## MIME types and compression

* `.wasm` is served as `application/wasm` (required for streaming compilation), `.webmanifest` as `application/manifest+json`.
* `scripts/export_web.sh` writes `.br` (quality 11, cached by content hash) and `.gz` next to every html/js/wasm/pck/json file;
  Caddy's `file_server { precompressed br gzip }` and `scripts/serve_web.py` negotiate them with `Accept-Encoding`.
* Engine and pack files are renamed to `engine.<hash>.*` and `game.<hash>.pck`: `Cache-Control: public, max-age=31536000, immutable`.
  `index.html`, `sw.js`, `config.js`, `manifest.webmanifest`, `build-manifest.json` and the route paths are `no-cache`.
  Never put `index.html` or `sw.js` behind a long cache or a CDN rule that ignores these headers: clients would not see updates.
* `config.js` can be edited on a running deployment (`window.ORIGIN_SERVER_URL`, `window.ORIGIN_PUBLIC_URL`) without a rebuild;
  it is network-first in the service worker.

## Health checks and monitoring

* Server: `GET /health` on port 24566 (JSON). Reachable from outside as `https://<domain>/health`. Docker marks the container healthy/unhealthy.
* Caddy: container health check on its admin endpoint; `docker compose -f deploy/docker-compose.yml ps` shows both.
* Logs: `docker compose -f deploy/docker-compose.yml logs -f` (JSON-file driver, 10 MB x 5 per container).

## Backups

Back up the named volumes (`origin_origin-data` = game data, `origin_caddy-data` = certificates):

```bash
docker run --rm -v origin_origin-data:/data -v "$PWD":/backup alpine tar czf /backup/origin-data-$(date +%F).tgz -C /data .
docker run --rm -v origin_origin-data:/data -v "$PWD":/backup alpine sh -c 'rm -rf /data/* && tar xzf /backup/origin-data-YYYY-MM-DD.tgz -C /data'   # restore (stop the server first)
```

Players' own saves live in their browsers (IndexedDB); the game's export/import is their backup path (see `docs/WEB.md`).

## Updating

`git pull && scripts/deploy.sh`. Compose rebuilds, replaces the containers and keeps the volumes. Web clients keep running the old
version until they apply the update: a new service worker installs in the background and the game offers "Update now"
(`Platform.update_available()` / `apply_update()`). Because the server and clients check `PROTOCOL_VERSION` and the content checksum,
an old client that stays open gets a readable "update required" error instead of undefined behaviour.

## Native exports

`scripts/export_platforms.sh [linux] [windows] [macos] [server] [android] [ios]` (default: the first four) writes into `build/`:
`linux/origin.x86_64`, `windows/origin.exe`, `macos/origin.zip` (**unsigned**, not notarised: Gatekeeper blocks it until signed with an Apple
identity), `server/origin-server.x86_64` (dedicated-server export of the "Linux Server" preset).

The `Android` and `iOS` presets in `export_presets.cfg` are configuration only. Signed builds need the Android SDK, a JDK and a
keystore (`ANDROID_HOME`, `ORIGIN_ANDROID_KEYSTORE`, plus the Gradle build template installed into the project), and for iOS macOS
with Xcode and a team / provisioning profile (`ORIGIN_IOS_TEAM_ID`). They were **not** produced or tested here; the script skips them with a
message unless those variables are present. Bundle id / package name `game.origin.client` is a placeholder.

## What was verified in the development environment

See the table at the end of `docs/WEB.md` and the final report: web export, desktop exports, Caddy config validation, a real Caddy run
with `tls internal` (WSS round trip), compose configuration validation and a compose bring-up with a **stub** upstream were verified;
**Docker image builds could not be run** because build containers here have no DNS and the egress policy denies the Debian mirror
(`apt-get` fails), so the Dockerfiles are only linted (`docker build --check`).

## Trying it on a phone with GitHub Pages

`.github/workflows/pages.yml` builds the web export and publishes it at `https://<owner>.github.io/<repo>/`.
One-time setup: repository Settings > Pages > Build and deployment > Source: **GitHub Actions**. Every push to the
branch then redeploys (about 5 minutes). Open the address on the phone and use "Add to Home Screen" (Safari:
Share menu; Chrome: menu > Install app) to install it.

This is a static site with no game server behind it: solo, sandbox, daily challenge and practice deathmatch
against bots work, including offline after the first load. Online co-op and deathmatch need the server from the
sections above on a host with HTTPS; set `ORIGIN_SERVER_URL` in the workflow's export step to point the page at it.

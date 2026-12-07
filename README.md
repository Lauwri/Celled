# ORIGIN

**Eat. Adapt. Evolve. Survive.**

ORIGIN is a real-time evolution game. You start as a single cell in a living microscopic world, eat, grow a body
out of specialised cells, unlock traits on a DNA tree and try to outlast predators, viruses, environmental disasters and other
players. One code base (Godot 4.4, typed GDScript) runs as a web app (installable PWA), as a desktop game and as the
authoritative multiplayer server.

The honest state of every feature (tested, untested, partial, blocked, deferred) is in
[docs/STATUS.md](docs/STATUS.md). Read that before relying on anything.

## Quick start

Requirements: Godot 4.4.x on `PATH` (set `GODOT=/path/to/godot` otherwise). The browser tests also need Node 22
with the `playwright` package and Chromium. Export needs the Godot 4.4 export templates.

```bash
godot --headless --import           # once, and after adding scripts with class_name
godot                               # play on the desktop (menu, solo, sandbox, practice deathmatch)
scripts/dev.sh                      # web build + static server + game server for local browser play
scripts/server.sh                   # only the multiplayer server (ws://127.0.0.1:24565, health on 24566)
```

Desktop controls: WASD or arrows to move, mouse wheel to zoom, 1 / 2 / 3 for abilities (Space is also ability 1),
Q to grow or divide, E for the evolution screen, Tab for the body editor, F to interact, Esc to pause. Keys can be
rebound in Settings and a gamepad works too. Touch: hold a finger on the water and the organism swims toward it (a
floating joystick is available in Settings), three ability buttons, pinch to zoom, swipe to scroll any panel, and a
left-handed layout in Settings.

## Game modes

| Mode | What it is |
| --- | --- |
| Solo | Persistent offline world with a lineage, autosave, resume, optional permadeath and three difficulties |
| Co-op | 2 to 4 players in one ecosystem, consent based bonding, resource transfers, boss encounters |
| Deathmatch | 20 participants (bots fill empty seats), a shrinking safe zone, 6 to 10 minute matches, spectating, replays |
| Daily challenge | Same seed and rules for everybody on a given date |
| Sandbox | Free experimenting with any genome, no progression |

Content is data driven (`data/*.json`): 12 cell types, 50 mutations in the 7 branches of the DNA tree, 9 abilities, 4 virus families,
4 biomes, 10 environmental events, 18 AI species, 5 bosses, 46 achievements, 37 cosmetics.

## Running the tests

```bash
scripts/test.sh --godot             # unit, integration, multiplayer and simulation tests (headless Godot)
scripts/test.sh --browser           # Playwright tests against the real web export (Chromium)
scripts/test_multiplayer.sh         # real server process + 4 native bot clients over real WebSockets
godot --headless -- --tests --filter=snapshot      # a subset
godot --headless -- --simulate --mode=deathmatch --seed=3 --seconds=600   # headless balance simulation
```

The Godot runner prints `SCRIPT ERROR` lines without failing on them, so check the output for those as well.
Always wrap headless runs in `timeout`: a parse error in a test file can hang the runner.

## Building and deploying

```bash
scripts/export_web.sh               # build/web (single threaded WebAssembly, WebGL 2, precompressed, service worker)
scripts/export_platforms.sh         # Linux, Windows, macOS (unsigned) and the Linux server build
cp .env.example .env                # set the domain, then
scripts/deploy.sh                   # Docker Compose: Caddy (HTTPS + WSS) + game server + volumes
```

Details: [docs/WEB.md](docs/WEB.md), [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md),
[docs/MULTIPLAYER.md](docs/MULTIPLAYER.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md),
[docs/SECURITY.md](docs/SECURITY.md).

## Repository layout

```
data/        game content and balance (JSON, validated on load)
src/         shared game code: simulation, modes, AI, networking, rendering, UI, persistence
server/      authoritative server (never shipped in the web or client packs)
web/         HTML shell, JavaScript bridge, service worker, manifest, icons
deploy/      Caddy, Dockerfiles, Compose files
scripts/     export, serve, deploy, test and screenshot helpers
tests/       Godot tests (unit, integration, multiplayer, simulation) and Playwright browser tests
tools/       headless simulation tool, bot client, screenshot driver
docs/        architecture, status, deployment, web, multiplayer and security notes
```

## What is intentionally not here

No real-money purchases, ads or platform billing: the cosmetics shop only uses currency earned by playing and the
purchase hooks are disabled stubs. No signed iOS or Android builds exist. See the status file for the full list.

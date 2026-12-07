# ORIGIN architecture

ORIGIN is one Godot 4.4 project (typed GDScript, Compatibility renderer) that builds the native
clients, the web/PWA client and the headless authoritative server from the same code.

## Process entry

`scenes/main.tscn` runs `src/main.gd`, which picks a root script from the user arguments after `--`:

| Arguments | Root script | Purpose |
|---|---|---|
| (none) | `src/app.gd` | game client |
| `--server` (or headless with no flag) | `server/server_main.gd` | authoritative multiplayer server |
| `--tests [--filter=x] [--dir=unit]` | `tests/test_runner.gd` | automated tests |
| `--simulate ...` | `tools/simulate.gd` | headless ecosystem / balance runs |
| `--bot ...` | `tools/bot_client.gd` | headless network client for integration tests |
| `--client` | `src/app.gd` | force the client without a display (smoke tests) |

There are no autoloads. Shared services are static classes: `Content`, `Store`, `Settings`,
`Profile`, `Daily`, `Platform`, `UI`, `Icons`, `Evolution`, `Combat`, `Infection`, `Snapshot`.
After adding a script with `class_name`, run `godot --headless --import` once.

## Layers

```
data/*.json            all balance and content (cells, mutations, viruses, biomes, species, bosses...)
src/core               Content (data access), Hex (lattice maths), Platform (OS / browser bridge)
src/organisms          Cell, Organism (graph of cells on a hex lattice, derived stats)
src/genetics           Genome (blueprint + mutations, validation, share codes)
src/evolution          Evolution (the DNA tree: parents, costs, what can be unlocked; division, editing rules)
src/combat, infections Combat, Infection
src/ecosystem          WorldMap (biomes, currents), Ecosystem (food, populations, events, bosses)
src/ai                 Brain (utility AI), BossBrain
src/simulation         Sim (fixed 30 Hz step, validated requests, events), FoodField
src/modes              GameMode + SoloMode, DeathmatchMode, CoopMode
src/networking         Snapshot (binary state codec), transport, protocol, NetClient, NetSession
src/replay             ReplayRecorder, ReplaySession
src/session            Session interface + LocalSession
src/persistence        Store (atomic versioned files), Settings
src/progression        Profile (XP, achievements, cosmetics, library), Daily, PaymentProvider
src/audio              AudioSys (procedural SFX, ambience, music)
src/render             OrganismDraw (vector organisms), world rendering helpers
src/game               Game (world view + HUD + input for one running Session)
src/ui                 UI kit, Icons, Screen base, screens/
server/                authoritative server
tests/, tools/         automated tests, simulation / bot / screenshot tools
web/, deploy/, scripts/ web shell and PWA, Docker + Caddy deployment, helper scripts
```

The simulation layer is pure `RefCounted` code with no scene-tree or rendering dependency. The
offline client, the server, bots, tests and balance tools all run exactly the same `Sim`.

## Simulation rules that other layers rely on

* `Sim.step()` advances one tick (`sim.dt` = 1/30 s). Never mutate organisms from outside except
  through the validated request API: `set_input`, `req_evolve`, `req_divide`, `req_edit`,
  `req_loadout`, `req_reproduce`, `req_bond`, `req_unbond`, `req_transfer`. Each returns `""` on
  success or a short human-readable reason. The server calls exactly these for remote players.
* `Sim.emit(kind, data)` queues presentation events; `drain_events()` returns them. Events are
  dictionaries with `k` (kind), `tick`, usually `id`, `x`, `y`, and for player-specific events `slot`.
* `Sim.speed_of(o, env)` and `Sim.integrate_motion(...)` are pure and shared with client prediction.
* `GameMode` (rules, players, results) is stepped right after `Sim.step()`. `mode.state()` is a small
  public dictionary for HUDs; `mode.results()` the final table; `mode.run_summary(slot)` the private
  per-player run record consumed by `Profile.record_run`.

## Client

### App (`src/app.gd`)

Owns `Settings`, `Profile`, `AudioSys`, the screen stack, the optional `NetClient` (`app.net`) and
the running `Game` (`app.game`, null in menus; `app.backdrop` is the living menu background).

Public API used by screens:

```gdscript
app.open(id: String, args := {}) -> Screen     # loads res://src/ui/screens/<id>.gd
app.push_screen(s) / app.pop_screen() / app.top_screen() / app.clear_screens() / app.show_menu()
app.toast(text, tone := "neutral")             # tone: neutral | good | bad
app.confirm(text, on_yes: Callable, yes_label := "OK", no_label := "Cancel", danger := false)
app.start_solo({difficulty, permadeath, seed, slot, genome})   # genome: continue a stored lineage as a spore
app.resume_solo(slot := "slot1") -> bool ; app.has_save(slot) ; app.save_path(slot) ; app.save_game()
app.start_sandbox(genome: Genome)              # free experimentation, no progression
app.start_daily(date := "")                    # shared-seed challenge
app.start_practice()                           # offline deathmatch against bots
app.start_online(session: Session, info := {}) # called by NetClient when a match starts
app.watch_replay(bytes: PackedByteArray) -> bool
app.pause_game() / app.resume_game() / app.leave_game() / app.finish_run()
app.run_info                                   # {kind: solo|sandbox|daily|practice|online|replay, slot, challenge}
```

`finish_run()` records the run (`Profile.record_run`), stores the replay, and opens the `results`
screen with `args = {run, results, rewards, replay_file, info, won}`.

### Screens

A screen is a script in `src/ui/screens/<id>.gd` that `extends Screen` (no `class_name`). `Screen`
provides `app`, `id`, `args`, `heading`, `show_back`, `dim_background`, a header and a `body`
VBox; override `build()` (and `on_close()`). Set `heading` / `show_back` in `_init()`.
Build everything from the `UI` kit so the look stays consistent, and never use unicode symbol
characters as icons (the web font has none): use `UI.icon(id)` / `UI.button(text, cb, kind, icon)`
with ids from `Icons`. Layout must work from 320 px wide portrait up to wide landscape, with
touch targets of at least 64 px. Screens must not block: no modal OS dialogs.

Known ids (the app and other screens open these): `main_menu`, `solo_setup`, `online`, `lobby`,
`net_status`, `daily`, `leaderboards`, `profile`, `achievements`, `cosmetics`, `genome_library`,
`encyclopedia`, `settings`, `saves`, `replays`, `pause`, `results`, `evolve`, `editor`.

### Session (`src/session/session.gd`)

What `Game`, the HUD and in-game screens play against. Implementations: `LocalSession` (offline
authoritative sim), `NetSession` (server-driven mirror with prediction), `ReplaySession`.

```gdscript
session.sim                      # renderable world (organisms, food, viruses, zones)
session.kind                     # "local" | "net" | "replay"
session.me() -> Organism         # controlled organism or null
session.focus() -> Organism      # what the camera follows (me, or spectated)
session.update(delta) ; session.take_events() -> Array
session.set_input(move: Vector2, ability_bits: int)
session.evolve(mutation_id) / divide(type, slot, auto) / edit(op, slot, type) / loadout(ids)
session.reproduce() / bond(target_id) / unbond() / transfer(target_id, "energy"|"biomass"|"dna", amount)
        # all return "" when accepted, otherwise a readable reason
session.mode_state() -> Dictionary ; session.leaderboard() -> Array ; session.results()
session.is_finished() ; session.can_pause() ; session.paused ; session.status() ; session.spectate_next()
```

In-game screens (`evolve`, `editor`, `pause`) reach it through `app.game.session`.

### Rendering

`Game` owns the camera, the world layers and the HUD. Organism membranes are rendered as soft
blobs into a viewport and thresholded by a shader (merged, wobbling membranes); organelles,
appendages, damage and infection are vector-drawn by `OrganismDraw`, which is also used for
portraits in menus (`OrganismDraw.draw_genome(canvas_item, genome, center, fit_radius, time, look)`).
Quality levels (`Settings.quality`) switch the membrane pass, particle counts and shader detail;
the low level needs nothing beyond basic 2D drawing and is selected automatically when the frame
rate stays low.

## Multiplayer

Design goals: one transport that works in browsers and natively, an authoritative server that
validates everything, and a protocol that degrades gracefully on a reliable ordered stream.

### Transport

`src/networking/transport/`: `NetPeer` is the abstract connection (`poll()`, `send(bytes) -> bool`,
`recv() -> Array[PackedByteArray]`, `state`, `buffered() -> int`, `close(code, reason)`,
`remote_address`), `NetListener` the abstract acceptor. Implementations:

* `WsPeer` / `WsListener`: secure-capable WebSocket (`WebSocketPeer`, `TCPServer`). TLS is normally
  terminated by the reverse proxy (Caddy); the listener can also do TLS itself when given a
  certificate and key.
* `LoopPeer` / `LoopListener`: in-memory pair for tests.

Nothing above this layer knows which transport is in use, so WebRTC or ENet can be added later.

### Protocol (`src/networking/protocol.gd`)

Every message is one binary frame: `u8 type` + payload. Control messages carry a small JSON
payload validated field by field; the two hot messages are compact binary:

* `INPUT` (client to server): `u32 seq`, `i8 move_x`, `i8 move_y`, `u8 ability_bits`.
* `SNAPSHOT` (server to client): `u32 ack_seq`, authoritative own motion state
  (`pos`, `vel`, `push`), then one `Snapshot.encode(...)` blob.

`HELLO` carries `PROTOCOL_VERSION` and the content checksum; mismatches are rejected with a
readable error. Limits: client messages at most 4 KB, server messages at most 256 KB, per-type
token-bucket rate limits, handshake and idle timeouts, connection caps per address and in total.
Malformed or oversized input never reaches the simulation; repeated violations disconnect.

Because WebSocket delivery is reliable and ordered, a lost packet stalls everything behind it. The
server therefore never queues stale state: it sends at most 10 snapshots per second, measures the
peer's outbound buffer, skips snapshots for a peer whose buffer is filling (the per-viewer delta
baseline makes skipping free), enforces a bandwidth budget per client and drops clients that stay
congested. Snapshots are delta-compressed per viewer, limited to that viewer's area of interest,
and never include what the viewer could not perceive (camouflaged rivals).

### Server (`server/`)

Headless Godot process. Accounts start as guests (random id + session token; only a hash of the
token is stored) and can be upgraded to a named account with a password (salted PBKDF2), which is
only accepted over a secure connection. Lobbies (public or private with an invite code),
matchmaking with bot fill, the match loop (30 Hz simulation, 10 Hz snapshots), reconnection into a
running match (an AI stands in while a player is away), spectating after elimination, results,
server-side leaderboards and shareable replays. A tiny HTTP endpoint serves `/health`.

### Client (`src/networking/net_client.gd`, `net_session.gd`)

`NetClient` (node at `app.net`) owns the connection, account, lobby state and reconnection.
Its contract with the UI (screens `online`, `lobby`, `net_status`, `leaderboards`, `replays`):

```gdscript
# state
net.state: String          # "offline" | "connecting" | "online" | "reconnecting" | "failed"
net.last_error: String     # readable reason for "failed"
net.ping_ms: int
net.secure: bool           # true when the connection is wss:// (or loopback in development)
net.account: Dictionary    # {name: String, guest: bool}  (never contains ids or tokens)
net.lobby: Dictionary      # {} when not in a lobby, else:
    # {code, mode: "deathmatch"|"coop", private: bool, state: "waiting"|"countdown"|"playing",
    #  countdown: float, max_players: int, min_players: int,
    #  players: [{slot: int, name: String, ready: bool, host: bool, you: bool}]}
net.session: NetSession    # non-null during a match

# signals
signal state_changed(state: String)
signal lobby_updated(lobby: Dictionary)            # also emitted with {} after leaving
signal lobby_list(lobbies: Array)                  # [{code, mode, players, max_players}] public lobbies
signal match_started(session)                      # NetClient has already called app.start_online()
signal match_ended(results: Dictionary)
signal notice(text: String, tone: String)          # rejections and server messages
signal leaderboard_received(board: String, rows: Array)   # rows: [{name, score, detail, date}]
signal replay_received(id: String, bytes: PackedByteArray) # empty bytes when not found
signal account_changed(account: Dictionary)

# methods (all safe to call in any state; they emit `notice` when not possible)
net.connect_to(url := "")         # default: Platform.default_server_url()
net.disconnect_from()
net.quick_match(mode: String)     # join or create a public lobby
net.create_lobby(mode: String, private: bool)
net.join_lobby(code: String)
net.leave_lobby() ; net.set_ready(ready: bool) ; net.start_lobby()   # start: host only
net.request_lobbies(mode: String)
net.request_leaderboard(board: String)    # "deathmatch_wins" | "deathmatch_score" | "coop_score"
net.request_replay(id: String)
net.login(name: String, password: String) ; net.register(name: String, password: String) ; net.logout()
net.leave_match()
```

Players join with a display name only (`Profile.public_name()`); registration is optional.
`NetSession` mirrors the world from snapshots (`Snapshot.Mirror`), predicts the local organism's
movement with the shared motion code, reconciles against `ack_seq`, interpolates everything else,
and records the received stream as a replay.

## Persistence

`Store` writes JSON envelopes `{version, saved_at, checksum, data}` atomically (temp file, then
rename, keeping a `.bak`). Loads validate the checksum, fall back to the backup and run migrations
for older versions. Profiles, settings, saves and replays live under `user://` (IndexedDB in
browsers). Saves and genomes can be exported to files and imported back, so browser storage is
never the only copy.

## Web

The web build is the same client exported single-threaded (no `SharedArrayBuffer`, no
cross-origin isolation needed) with a custom HTML shell, a manifest and a service worker that
caches versioned assets for offline solo play and announces updates. Browser features (share,
clipboard, downloads, file picking, fullscreen, storage persistence, install prompt, visibility,
URL routes) go through `Platform`, which falls back gracefully on native builds.
Routes: `/play`, `/solo`, `/join/{code}`, `/genome/{code}`, `/challenge/{date}`, `/replay/{id}`.

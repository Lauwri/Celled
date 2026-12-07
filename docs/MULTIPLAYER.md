# ORIGIN multiplayer

Reference for the network layer: wire protocol, server configuration, security model and tests.
The architecture overview (layers, client contract) lives in `ARCHITECTURE.md`.

## Files

| Path | Role |
|---|---|
| `src/networking/transport/` | `NetPeer`, `NetListener` (abstract), `WsPeer`/`WsListener` (WebSocket), `LoopPeer`/`LoopListener` (in-memory, tests), `NetTransport` (client factory) |
| `src/networking/protocol.gd` | frame types, encoders, strict decoders, content checksum |
| `src/networking/net_client.gd`, `net_session.gd` | client connection/lobby/account logic and the in-match session |
| `src/networking/snapshot.gd` | per-viewer delta codec (shared with replays) |
| `server/` | `server_main.gd` (entry node), `game_server.gd` (all server logic, transport agnostic), `match_room.gd`, `lobby.gd`, `accounts.gd`, `password.gd`, `server_store.gd` (leaderboards, replays), `health_server.gd`, `server_config.gd`, `rate_bucket.gd` |
| `tools/bot_client.gd` | headless bot (`--bot`) |
| `tests/multiplayer/`, `scripts/test_multiplayer.sh` | tests |

Only `WsPeer`, `WsListener` and `NetTransport` touch WebSocket classes.

## Wire protocol

One binary frame = `u8 type` + payload. `PROTOCOL_VERSION = 1`. Control messages carry a UTF-8 JSON
object (must decode as strict UTF-8 and parse to a Dictionary; unknown fields are ignored, known
fields are checked for type, length and range). Hot messages are binary little-endian.

Limits: client frames <= 4096 bytes (a larger frame is a violation and is dropped), server frames
<= 262144 bytes, replays are sent as <= 60000 byte chunks and are at most 8 MB in total.

### Client to server

| Type | Id | Payload | Notes |
|---|---|---|---|
| HELLO | 1 | `{proto, content, name?, token?, hue?}` | first message; `content` = `Protocol.content_checksum()` of all simulation data |
| LOGIN | 2 | `{name, password}` | secure connections only |
| REGISTER | 3 | `{name, password}` | upgrades the current guest account; secure connections only |
| LOGOUT | 4 | `{}` | invalidates the account token, back to a fresh guest |
| QUICK | 5 | `{mode}` | join or create a public lobby |
| LOBBY_CREATE | 6 | `{mode, private?}` | |
| LOBBY_JOIN | 7 | `{code}` | 6 characters, case-insensitive |
| LOBBY_LEAVE | 8 | `{}` | |
| LOBBY_READY | 9 | `{ready}` | |
| LOBBY_START | 10 | `{}` | host of a private lobby |
| LOBBY_LIST | 11 | `{mode?}` | public lobbies |
| INPUT | 12 | `u32 seq, i8 move_x, i8 move_y, u8 ability_bits` | 8 bytes; move = value/127 (length clamped to 1); only the low 3 ability bits are used |
| ACTION | 13 | `{a, ...}` | `a` is `evolve{m}`, `divide{type,q?,r?,auto?}`, `edit{op,q,r,type?}`, `loadout{ids}`, `reproduce`, `bond{target}`, `unbond`, `transfer{target,res,amount}`, `spectate{dir?}` |
| PING | 14 | `{t}` | echoed in PONG |
| BOARD | 15 | `{board}` | `deathmatch_wins`, `deathmatch_score`, `coop_score` |
| REPLAY_GET | 16 | `{id}` | 16 hex characters |
| LEAVE_MATCH | 17 | `{}` | |
| RESYNC | 18 | `{}` | request a keyframe (sent by the client after a corrupt snapshot) |

### Server to client

| Type | Id | Payload |
|---|---|---|
| WELCOME | 64 | `{proto, account:{name,guest}, resume, version, token?}`; `token` only when newly issued; `resume` = you are back in a running match (MATCH_START follows) |
| ERROR | 65 | `{code, text}` (`proto`, `content`); the server closes the connection |
| LOBBY | 66 | lobby dictionary (see ARCHITECTURE.md), `{}` after leaving |
| LOBBIES | 67 | `{mode, lobbies:[{code,mode,players,max_players}]}` |
| MATCH_START | 68 | `{mode, sim_mode, seed, size, slot, tick_rate, snapshot_rate, resume}` |
| SNAPSHOT | 69 | `u32 ack_seq, 6 x f32 (pos, vel, push of your organism), u8 flags, [i32 spectated id if flags&2], Snapshot.encode blob`; flags: 1 = you are alive, 2 = you are spectating |
| NOTICE | 70 | `{text, tone, ctx?}`; `ctx:"action"` marks a rejected in-match request (the client turns it into a `notice` event) |
| MATCH_END | 71 | `{results, run, replay_id}` |
| PONG | 72 | `{t}` |
| BOARD_DATA | 73 | `{board, rows:[{name,score,detail,date}]}` |
| REPLAY_CHUNK | 74 | `u8 type, 16 byte ascii id, u16 index, u16 total, bytes`; `total = 0` means not found |
| ACCOUNT | 75 | `{name, guest, token?}` after register/login/logout (a new token replaces the old one) |
| KICK | 76 | `{reason}` followed by a close with code 4003 |

Close codes: 4001 protocol mismatch, 4002 content mismatch, 4003 kicked, 4004 timeout, 1001 server stopping
(clients retry), 1013 server full.

### Snapshot flow and prediction

The server steps `Sim` + `GameMode` at 30 Hz (at most 3 catch-up steps per frame) and sends each client a
snapshot every 3rd tick (10 Hz, staggered by slot). One input is consumed per tick, in order; `ack_seq` is the last
consumed one. The client predicts its own organism with `Sim.integrate_motion`, and on every snapshot overwrites
position/velocity/push from the header, drops acknowledged inputs, replays the rest and blends out the visual
error (snapping when it exceeds 150 px). Other organisms are interpolated from the previous to the current
snapshot. A keyframe (`viewer.reset`) is sent on join, after reconnect, on RESYNC and every 50 snapshots.

### Backpressure

Before encoding for a peer the server checks `peer.buffered()` (limit 48 KB) and a per-client byte budget
(64 KB/s token bucket). If either blocks, the snapshot is skipped: the delta baseline of that viewer is unchanged, so
nothing stale is ever queued. A peer that stays above the buffer limit for 10 s is disconnected. If a send fails
the viewer is reset to a keyframe.

## Server configuration

Arguments (`--key=value`) win over environment variables.

| Variable / argument | Default | Meaning |
|---|---|---|
| `ORIGIN_PORT` / `--port` | 24565 | WebSocket port |
| `ORIGIN_BIND` / `--bind` | `*` | bind address |
| `ORIGIN_HEALTH_PORT` / `--health-port` | 24566 | health endpoint, `0` disables |
| `ORIGIN_HEALTH_BIND` / `--health-bind` | `127.0.0.1` | health bind address |
| `ORIGIN_DATA_DIR` / `--data` | `user://server` | accounts, leaderboards, replays |
| `ORIGIN_ENV` / `--env` | `development` | `production` refuses to start without secure transport |
| `ORIGIN_SECURE_TRANSPORT` / `--secure-transport` | `0` | `1`: the operator asserts a TLS-terminating proxy fronts every connection |
| `ORIGIN_TLS_CERT`, `ORIGIN_TLS_KEY` | unset | PEM files for direct TLS (both needed) |
| `ORIGIN_MAX_CLIENTS` | 200 | total connections |
| `ORIGIN_MAX_PER_ADDRESS` | 0 (off) | connections per address (behind a proxy all peers share one address) |
| `ORIGIN_MAX_MATCHES` | 6 | concurrent matches |
| `ORIGIN_LOBBY_COUNTDOWN` | 15 | seconds of the public lobby countdown |
| `ORIGIN_PBKDF2_ITERS` | 100000 | password hashing cost (never below 60000 in production) |

Run: `godot --headless -- --server` (or `--path <project>`). Health: `GET /health` returns
`{"status":"ok","clients":n,"matches":n,"uptime":s,"version":"..."}`; every other path is 404.

Lobbies: deathmatch 1..20 humans, bots fill to `balance.deathmatch.participants`; the public countdown starts when
the first player joins. Co-op: 2..4 players in public lobbies (countdown starts at 2), a private host may start
with 1. A private lobby starts when the host starts it or everybody is ready; a public lobby also starts early when everybody is ready, but only with at least two players. Everybody starts as a primitive cell;
only the hue comes from the player.

Matches end with `MATCH_END`; leaderboards (`deathmatch_wins`, `deathmatch_score`, `coop_score`, top 100, public names
only) are persisted in `boards.json`; a director replay following the current leader is stored as
`replays/<id>.orpl` (newest 200 kept) and can be fetched with REPLAY_GET and opened with `ReplaySession.open`.
A disconnected player keeps the slot for 120 s while an AI plays it; the same token resumes it with a keyframe.

## Security model

* Validation: every frame is decoded by `Protocol.decode_client` (size, type, schema, ranges). Gameplay requests only
  reach `Sim` through `Sim.req_*` for the caller's own organism; ids of content (mutations, cells, abilities) are
  checked against `Content` first. Malformed, oversized or unknown frames, and rate-limit violations, add strikes
  (decay 1 per 20 s); 8 strikes kick.
* Rate limits (token buckets per connection): input 60/s, actions 10/s, control 5/s, replay requests 1 per 5 s,
  login attempts 5 burst then 1 per 12 s, and 8 attempts per account name per 5 minutes.
* Timeouts: 5 s to say HELLO, 60 s without any frame (PING keeps a connection alive).
* Accounts: guests are created on first HELLO with a random id and a 32 byte random token (hex). Only the SHA-256 of
  the token is stored. Registered accounts store a random 16 byte salt and PBKDF2-HMAC-SHA256 (HMACContext, 100000
  iterations, run on a `WorkerThreadPool` thread); comparisons are constant time. Tokens rotate on register, login and
  logout; a second login of the same account closes the older connection. Wrong password and unknown name give the
  same answer (and cost the same work). The accounts file never contains raw tokens or passwords (tested).
  Internal ids, tokens and addresses are never sent to other players; only display names.
* Names: sanitised with `Settings._strip` (16 characters); a guest who picks a registered name gets `#dddd` appended.
* Transport: LOGIN/REGISTER are accepted only on secure connections: in production that means the operator set
  `ORIGIN_SECURE_TRANSPORT=1` (proxy) or cert+key; in development loopback peers also count. The client refuses to
  send passwords unless the URL is `wss://` or loopback. `wss://` always uses the platform's default certificate
  verification.
* Production refuses to start without secure transport.

Known limitations: no `Origin` header check on the WebSocket handshake (any web page can open a connection; it
only gets a guest session); accounts are a single JSON file rewritten as a whole (fine for thousands, not
millions); `ORIGIN_SECURE_TRANSPORT=1` is trusted blindly, a proxy that also accepts plain HTTP would defeat it; with
a proxy in front, all peers share one address so per-address limits are useless there; a match whose players all left
for good is discarded without results; results for a player who was away when the match ended are not stored;
direct TLS was checked with a self-signed certificate only through a `curl -k` upgrade request.

## Tests

```
timeout 900 godot --headless -- --tests --dir=multiplayer          # in-process (LoopListener), plus real-socket tests on loopback
timeout 300 godot --headless -- --tests --filter=multiplayer/test_match
MP_LOAD_SECONDS=90 timeout 600 godot --headless -- --tests --filter=multiplayer/test_load   # prints bytes/s and tick times
scripts/test_multiplayer.sh [dm-seconds] [coop-seconds]            # real server + bot processes over WebSocket
```

The in-process tests drive the server and clients by hand (`MpHarness.pump`), so timeouts are simulated time.

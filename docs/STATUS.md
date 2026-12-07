# ORIGIN implementation status

Last updated: 2026-12-07. Everything below was produced and measured in one cloud Linux container (4 CPU cores,
no GPU, no phones, no public domain). Numbers are real output from the commands named next to them. Where
something could not be checked here, it says so.

## Test results (latest runs)

| Suite | Command | Result |
| --- | --- | --- |
| Godot unit, integration, multiplayer, simulation | `godot --headless -- --tests` | 368 tests, 368 passed (full run after the DNA tree and predator changes, 311 s). No `SCRIPT ERROR` lines |
| Same suite, one test with a real renderer | `xvfb-run godot --rendering-driver opengl3 -- --tests --filter=test_results_replay` | passed; report image 1080x1350 PNG decoded |
| Real server + 4 native bot processes over WebSocket | `scripts/test_multiplayer.sh` | PASS, 23 checks (deathmatch and co-op matches, health endpoint, production refusal), run after the DNA tree change; the bots unlocked traits over the network |
| Browser (Playwright, headless Chromium, real web export) | `node tests/browser/run.js` | 47 tests. Last full run was before the DNA tree: 43 of 43 (about 18 min). On the export with the DNA tree only these groups were run, all passing: `tree:` 1 of 1 (new), `touch:` 3 of 3, `game:` 5 of 5, `multiplayer:` 2 of 2. The other 36 tests were not run again on this export |
| Headless balance simulations | `godot --headless -- --simulate ...` | 6 deathmatch seeds, solo and co-op 600 s: no invariant problems |

The 20-client load figures below were measured before the final balance changes (spawn protection, predator
ramp, chase fatigue) and before the DNA tree.

## Acceptance scenarios from the specification

| # | Scenario | State | Evidence |
| --- | --- | --- | --- |
| 1 | Primitive evolution | Tested | unit tests for feeding, DNA, the DNA tree, division; `test_deathmatch_bots_evolve_from_a_single_cell`; played by script in screenshots |
| 2 | Multicellular combat | Tested (rules), not played by a human | `test_damage`, `test_detached_cells`, `test_abilities`, regrowth tests |
| 3 | Infection | Tested | `test_viruses` (15 tests: incubation, spread, dormant, mutagenic, vector, immunity, shedding) |
| 4 | Solo persistence | Tested, including the browser | `test_save_load`, `test_app::test_solo_start_save_resume_finish`, browser test "save survives a reload" |
| 5 | Co-op with two clients | Tested in parts | protocol tests for bond consent and transfers; real server + bots co-op match; browser + native client in one co-op match. No single test does transfer, fusion, boss fight and separation in one session over real sockets; boss stages are tested in-process |
| 6 | Deathmatch | Tested | full-match simulation tests, server tests with bots and inputs, browser + native client in one match |
| 7 | Genome sharing | Tested | `test_genome`, `test_bio_screens` (import, preview, sandbox), route test for `/genome/<code>` |
| 8 | Replay and highlights | Tested | `test_snapshot` replay round trip and `test_highlights_are_detected_and_survive_the_file`, `test_results_replay_and_report_export` (viewer plays and seeks) |
| 9 | Mobile gameplay | Emulated only | touch HUD hit-testing tests, emulated iPhone 15 and Pixel 7 viewports in Chromium, screenshots in portrait and landscape. No physical phone |
| 10 | Deployment | Partly verified | `scripts/server.sh`, `scripts/dev.sh` and `scripts/test_multiplayer.sh` work here; Caddy with the dev config served the build and proxied WSS. Docker images could not be built here (see Blocked) |
| 11 | Security | Tested | `test_abuse`, `test_match::test_actions_are_validated...`, `test_accounts`, `test_handshake` |
| 12 | Long-running simulation | Tested | `tests/simulation/test_long_runs.gd`, `test_exploits`, the simulate tool (memory growth 0.25 to 2 MB over 10 simulated minutes) |

## Implemented and tested

* Simulation: organisms as cell graphs on a hex lattice with soft-body offsets, per-cell health, destruction,
  fragment viability, biomass release; biomass, energy, DNA, metabolic demand and starvation; 4 stages.
* 12 cell types, 50 mutations (7 categories, prerequisites, incompatibilities, rarity, costs), 9 abilities,
  a DNA tree: seven branches, every trait has one parent, any trait whose parent is owned can be unlocked with
  DNA (no random offers, no biomass cost); a "suits how you play" hint from diet, biome and behaviour.
* 4 virus families with incubation, spread, symptoms, immunity, recovery, shedding.
* 4 biomes with temperature, light, oxygen, nutrients, currents; nutrient cycling with population control;
  10 environmental events.
* AI: utility-based brains, 18 species, staggered updates, difficulty by competence; 5 bosses built from the same
  cell systems with their own attack patterns.
* Modes: solo (lineage, autosave, resume, permadeath, 3 difficulties), co-op (2 to 4, consent-based bonds,
  transfers, boss stages), deathmatch (20 participants, bot fill, habitat collapse, spectating, leaderboard),
  daily challenge, sandbox, practice deathmatch offline.
* Client: procedural rendering with membrane shader pass and a cheaper fallback, particles, HUD with
  follow-the-finger steering (floating joystick optional), 3 ability buttons, pinch zoom, left-handed layout, keyboard, mouse and gamepad, key rebinding in
  settings, quality levels with automatic lowering, reduce-motion, shape cues, text scale.
* 19 screens: main menu, solo setup, settings, profile, achievements (46), cosmetics (37), saves, pause, results,
  daily, leaderboards, evolve, editor, genome library, encyclopedia, replays, online, lobby, connection status.
* Procedural audio (ambience, music bed, effects) with separate volumes.
* Persistence: versioned, validated, atomic writes with backup recovery and migrations for settings, profile,
  saves, genomes, discoveries, achievements, cosmetics, history, replay metadata.
* Genome codes (versioned, checksummed, validated), species names, evolution report image, replays with
  automatic highlights.
* Multiplayer: authoritative headless server, WebSocket transport behind an abstraction, binary protocol with
  version and content negotiation, guest sessions, accounts, lobbies with 6-character invite codes, quick match,
  30 Hz simulation with 10 Hz per-viewer delta snapshots, interest management, client prediction and
  reconciliation, backpressure, bandwidth budget, rate limits, reconnection with an AI stand-in, spectators,
  server-side replays, leaderboards, health endpoint.
* Web: single-threaded WebAssembly export (WebGL 2, no SharedArrayBuffer), custom shell with real loading
  progress and error screens, service worker with versioned precache, update prompt and cache repair, manifest
  and icons, offline solo after first load, IndexedDB saves, file download and import, clipboard, share,
  fullscreen, URL routes, configurable base path.
* Browser and native clients in the same match (private co-op by invite code and public deathmatch), and
  automatic reconnection of the browser client after a dropped socket.

## Implemented but not verified outside this container

* **No human has played the game.** All play was by scripts, bots and screenshots. Feel, difficulty and fun are
  unjudged. Balance was tuned from bot-only simulations.
* No physical phone, tablet, Safari, Firefox or real GPU. Mobile results are Chromium device emulation only.
  Haptics, safe-area insets on notched phones, iOS audio unlocking, "Add to Home Screen" and background-tab
  behaviour are coded but unobserved.
* Performance on real devices is unknown. The 60 and 30 FPS targets are unverified (see Measurements).
* TLS with a certificate from a public authority, a real domain and service worker behaviour under it.
  WSS worked through Caddy with a locally generated certificate only.
* The Godot native client connecting over `wss://` to a trusted endpoint.
* Real network conditions (latency above loopback, jitter, packet loss). Prediction was tested with simulated
  latency in-process.
* Desktop builds (Linux, Windows, unsigned macOS zip, Linux server) were exported earlier in this work and not
  re-exported or launched after the latest changes. Windows and macOS builds were never run.
* Online leaderboards and account screens were tested against a fake client in menu tests and against the real
  server in protocol tests, not as one flow through the real UI.
* Docker Compose files are written and the Caddy configuration was validated and run, but the images were not
  built here.

## Partially implemented

* Co-op "superorganism": bonds link organisms, share resources and move together while each player keeps
  control. It is a tether between bodies, not a merged cell graph.
* Replays are a recorded snapshot stream with events and periodic keyframes (not recorded inputs). Highlights
  play back in the viewer. There is no video or image-sequence export; the shareable outputs are the replay
  file and the report image.
* Deep links work as web URLs. Native app deep links (custom scheme, universal links) are not configured.
* High-contrast setting affects the game view, not the menus.
* Cosmetics of other players are not replicated in multiplayer; you see your own.
* A match whose human players all left for good is discarded without stored results. Results for a player who
  was disconnected when the match ended are not stored.
* Accessibility: shape cues, text scale, reduce motion, left-handed layout exist. No screen reader support.
* Save flush in the browser is asynchronous. In software-rendered headless Chromium a save took 7.6 s to reach
  IndexedDB (the frame rate there is 6 to 14 FPS and the flush is frame driven). Closing the tab immediately
  after a save can lose the last autosave interval.

## Blocked by the environment

* **GitHub push and pull request**: pushing to the repository is refused (403, no write access for the Claude
  GitHub App). The work is committed locally on `claude/project-thread-4er7mk`; a git bundle is in the project
  files.
* Docker image builds: build containers here have no DNS and package mirrors return 403.
* Android and iOS builds: no Android SDK, no Xcode, no signing identities. Export presets exist; **no signed or
  unsigned mobile builds exist**.
* Codex CLI was not available; cheaper Claude models were used for delegated parts instead.

## Deferred, with reasons

* ENet transport for native clients. Section 33 makes WebSocket the common transport so that browser and native
  players share matches; the transport interface allows adding ENet later.
* `Origin` allow-list on the WebSocket handshake, forwarded client addresses behind a proxy, a database for
  accounts, password reset, moderation tools (see [SECURITY.md](SECURITY.md)).
* Real payments, ads, platform billing: intentionally disabled stubs.
* Video export of highlights: no reliable encoder in a single-threaded web build.
* LICENSE file: the choice belongs to the repository owner.
* Localisation: English only.

## Measurements

All on this container. "Native" is headless Godot on the container CPU. "Browser" is headless Chromium with
software WebGL (SwiftShader), which is far slower than a GPU and not representative of devices.

| What | Value | How |
| --- | --- | --- |
| Simulation step, solo world, up to 168 organisms, about 1,800 food items | 3.4 ms average, 16 ms worst | simulate tool, 600 s, seed 7 |
| Simulation step, deathmatch, 20 participants plus wildlife (about 65 organisms) | 2.8 to 3.2 ms average | simulate tool, 6 seeds |
| Server tick with 20 connected clients (simulation + 20 snapshots) | 6.0 ms; 757 B per snapshot; 7.6 kB/s per client | `tests/multiplayer/test_load.gd` (before final balance changes) |
| Server tick with 2 clients + 18 bots | 2.5 ms; 6.8 kB/s per client | same |
| Bot-only deathmatch length | 369 s, 445 s, and four at the 480 s limit | simulate tool, seeds 1 to 6 |
| Web download (all precached files) | 45.07 MB raw, 10.39 MB gzip, 7.38 MB brotli | `scripts/export_web.sh` |
| Browser: navigation to ready, localhost | 3.3 to 3.7 s cold, 2.5 to 3.6 s warm | browser metrics test |
| Browser: frame rate in solo, software WebGL | 6 to 20 FPS depending on viewport size (7.9 average at 1280x720 in the last run) | browser metrics test and manual probes |
| Browser: simulation step inside WebAssembly | 6.4 to 8.1 ms | in-game probe (`sim_ms`) |
| Browser: JS heap | 10 to 58 MB | `performance.memory` |

The browser frame rate above is bounded by software rendering (about 70 ms per frame in the renderer). It says
nothing reliable about phones. The WebAssembly simulation step of 6 to 8 ms on this CPU does suggest that
low-end phones will need the built-in simulation budget (far organisms update less often), which is enabled on
web and mobile.

## Balance decisions made from simulations

* Deathmatch opens calm: wild hunters start at 30% of their match population and reach it after 3.5 minutes.
  Before this, half of a bot-only field died to wildlife in the first 100 seconds.
* 5 seconds of spawn protection (no damage to or from other organisms; the environment still hurts).
* Spawn points avoid the depths, the vents and anything that could swallow a single cell.
* Wild plant eaters, grazers and decomposers no longer engulf smaller organisms; meat eaters, bots, bosses and
  players do.
* Bots treat lethal water (heat, toxins, a collapsing habitat) as their first priority.
* Habitat collapse every 100 s from 90 s, 8 minute limit. Bot-only matches now last 6.2 to 8 minutes.
* Stage 4 is rarely reached inside one deathmatch (1 of 6 simulated winners). It is reachable in solo and co-op
  (11 stage-4 organisms after 10 simulated minutes of solo).

* Young cells can get away (second phone session). Measured before: a new single cell swimming straight away
  from a lancet starting 120 units off was dead in 6 to 7 seconds; the lancet swam 134 to 144 against the
  cell's 104 and never gave up. Now:
  * unarmed bodies of fewer than 6 cells are nimble (+45% speed for a single cell, fading to nothing at 6);
  * a hunter that lands no hit gives up after 3 to 7 seconds (longer for prey nearer its own size), ignores
    that prey for 9 seconds and hunts nothing for 5;
  * flagella give +22% thrust instead of +30%;
  * solo and co-op open with 35% of the hunters, all present after 3 minutes.
  `test_young_cells_can_outrun_every_common_hunter` runs 1, 2 and 3-cell bodies against six hunter species at
  two ages: all 36 chases end with the body alive, above 60% health and clear of the hunter. A 5-cell body with
  no propulsion is still caught by an adult lancet; that is intended.
* The first version of chase fatigue made hunters switch targets instead of resting, and bot-only deathmatches
  got shorter (seed 1: 316 s to 212 s, seed 2: 466 s to 331 s). The 5 second rest brought them back
  (299 s, 425 s; seed 3: 402 s).

## Feedback from the first real phone session (2026-12-07, iPhone, Brave)

* Panels could not be scrolled by touch: fixed with `SwipeScroll` (tests: `tests/integration/test_touch.gd`,
  browser group `touch:` with real touch events in emulated Chromium). Not yet confirmed on the phone.
* Movement felt sluggish and the joystick was disliked: steering now follows the finger; acceleration 4 to 6.5,
  turn rate 5 to 6, base thrust 96 to 104. A stronger first attempt (7 / 8) made early predators deadlier in
  simulation and was backed off.

## Feedback from the second phone session (2026-12-07)

* "It is hard to escape the predatory cells on low levels": see the balance notes above.
* "DNA system is random and too complicated. Create a DNA tree": the random three-card offers are gone.
  `Evolution` now treats `requires` as the parent on a tree (validated: one parent, same branch, no cycles),
  the Evolve screen draws the branch as a tree and the HUD button opens it at any time. DNA is the only cost.
  Bots walk their wish lists through the parents (`Evolution.step_toward`). The snapshot no longer carries
  offers (codec version 2, so replays recorded before this change are refused as incompatible).
  Tests: `tests/unit/test_mutations.gd`, `tests/integration/test_bio_screens.gd` (tree screen),
  browser test `tree:` with real touch events on an emulated Pixel 7. Not yet confirmed on the phone.

## Known issues

* The Godot test runner prints `SCRIPT ERROR` lines without failing; grep the output.
* A parse error in a test file can hang the runner; always run it under `timeout`.
* Godot packs are not byte-reproducible, so every export is a new service worker version.
* Report image export needs a renderer and returns a clear failure in headless mode.

## Next steps, in order of value

1. Give GitHub write access so the branch can be pushed and a pull request opened.
2. Play it on a real phone and a desktop browser; tune difficulty, pacing and controls from that.
3. Measure frame rate on two or three real devices and adjust the quality presets.
4. Deploy to a real domain with Caddy, test WSS, PWA install and updates there.
5. Add the `Origin` allow-list and forwarded-address handling before any public server.

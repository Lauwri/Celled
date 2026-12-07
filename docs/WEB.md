# ORIGIN on the web (PWA)

The web build is the same client as the native ones, exported **single-threaded** (no `SharedArrayBuffer`, so no COOP/COEP headers
and no cross-origin isolation) with the Compatibility renderer (WebGL 2). Godot's own PWA generation is disabled: the project ships
its own shell (`web/shell.html`), manifest, service worker and icons.

## Layout

| Path | Role |
|---|---|
| `export_presets.cfg` | `Web` preset (threads off, custom shell, adaptive canvas, focus on start, tests/tools/docs/deploy/scripts/web/server excluded from the pack) |
| `web/shell.html` | HTML shell: safe-area CSS variables, loading screen with real progress, error states, Repair, install prompt capture, service worker registration and update API |
| `web/bridge.js` | JavaScript half of `Platform` (clipboard, share, file picker, fullscreen, storage, install, visibility, URL). Inlined into the shell by `scripts/web_stamp.py` |
| `web/sw.js` | service worker (stamped with the build manifest) |
| `web/manifest.webmanifest`, `web/icons/` | PWA manifest and procedurally drawn icons (`scripts/gen_icons.py`) |
| `scripts/export_web.sh`, `scripts/web_stamp.py` | Godot export -> `build/web_raw`, then assembly into `build/web` |
| `scripts/serve_web.py` | local static server (MIME types, precompressed assets, SPA fallback, cache headers, second directory to simulate a new deployment, throttling) |
| `tests/browser/` | Playwright tests (below) |

Build output (`build/web`): `index.html`, `engine.<hash>.{js,wasm,audio.worklet.js,audio.position.worklet.js}`, `game.<hash>.pck`,
`manifest.webmanifest`, `icons/`, `sw.js`, `config.js`, `build-manifest.json` (files, sizes, SHA-256, compressed sizes, version, build id), plus `.br` / `.gz` copies.
Engine and pack names carry their content hash, so they can be cached forever and an engine that did not change is not downloaded again after a game update.

## Routes and deep links

`/play`, `/solo`, `/join/{code}`, `/genome/{code}`, `/challenge/{id}`, `/replay/{id}` all serve the same shell (the server falls back to
`index.html`); assets are resolved through `<base href>` (default `/`, set at build time with `ORIGIN_BASE_PATH` / `export_web.sh --base /sub/`).
`Platform.route()` also understands `?join=CODE`, `?genome=`, `?challenge=`, `?replay=`, `?solo`, `?play` and `#/join/CODE`. Everything that comes from the URL is
validated: unknown kinds are dropped, arguments keep only `[A-Za-z0-9_-]`, the first path segment is used, and the length is limited.
`Platform.set_url("join/AB12")` updates the address bar without reloading (unrelated query parameters such as `test=1` are kept).
Unknown paths are a real 404, not the app.

## Service worker and PWA behaviour

* **Precache**: on install the worker downloads every file in the build manifest (shell, engine, pack, manifest, icons), verifies size and SHA-256 and stores
  it under `origin-build-<id>`. The worker registers after the game has started, so the first visit does not download the engine twice.
* **Fetch policy**: engine/pack/icons/manifest cache-first (from the precache); navigations (every route path) network-first with a 4 s timeout, falling back to the cached shell
  (so every route works offline); if the network returns a *newer* shell than the active worker, the worker keeps serving its own shell until the player applies the update;
  `config.js` network-first with a cached fallback; `/ws`, `/health`, ranges and explicit cache bypasses (`cache: reload`) are never touched.
* **Offline**: after the first successful load (service worker active), reload with the network off starts the game and solo runs. Online multiplayer obviously needs the network.
* **Updates**: a new deployment changes `sw.js`; the browser installs the new worker in the background and it **waits**. `window.__originUpdateReady` becomes true (`Platform.update_available()`,
  published as `update` in the test state) and the app offers "Update now", which calls `Platform.apply_update()` -> `window.__originApplyUpdate()`: the waiting worker is told to activate
  (the worker never calls `skipWaiting()` by itself), the page reloads into the new build and old caches are deleted on activate. Update checks run every 30 minutes, when the tab becomes visible and when the browser comes online.
  Unchanged hashed files are copied from the previous cache instead of downloaded.
* **Integrity**: a cached file with the wrong length is never served (it is refetched), the cache is verified against the manifest on activate and on request (`postMessage({type:'VERIFY'})`).
  If startup fails (download error, corrupt pack, engine exit during start) the shell shows the error with **Retry** (reload) and **Repair**.
* **Repair** (button, `window.__originRepair()`, or open `/?reset-cache=1`): deletes all Cache Storage entries, unregisters service workers, re-downloads the engine files bypassing every cache, reloads.
  It does **not** touch IndexedDB, so saves and profiles survive.
* **Install**: the shell captures `beforeinstallprompt` (`Platform.can_install()` / `prompt_install(cb)`); on iOS there is no such event, `Platform.install_hint()` returns `"ios"` so the UI can explain
  Share -> Add to Home Screen. `Platform.is_standalone()` detects the installed display mode. Manifest: standalone display (fullscreen/minimal-ui overrides), orientation any, 192/512 icons incl. maskable, shortcuts for Solo and Play.

## Storage and backups

`user://` is IndexedDB (via Godot's file system sync). The shell shows a dismissible notice when IndexedDB cannot be opened (some private-browsing modes); the game then runs but cannot keep progress.
`Platform.storage_persistent()` / `request_persistent_storage(cb)` use `navigator.storage.persisted()/persist()`; browsers may still evict data of sites that are not installed or persisted, and
clearing site data deletes saves. **Export / import is the backup path**: genomes, saves and replays can be exported to files (`Platform.download`) and imported (`Platform.pick_file`, up to 16 MB).
`Platform.storage_estimate(cb)` reports usage and quota.

## Platform bridge (`src/core/platform.gd`)

No JavaScript is evaluated from strings: Godot calls the pre-installed `window.__originBridge` through `JavaScriptBridge.get_interface`, and asynchronous results return through one dispatcher callback.
That keeps the Content-Security-Policy free of `unsafe-eval` (a browser test runs the game under the production CSP). In another HTML shell the bridge is absent and the functions degrade to their native behaviour.

| Function | Web behaviour | Native fallback |
|---|---|---|
| `route()`, `parse_route()`, `route_from_location()`, `parse_query()` | path, query and hash forms, validated | `--route` option / empty |
| `link()`, `base_url()`, `set_url()` | origin + base path (or `ORIGIN_PUBLIC_URL`) | `origin://` links / false |
| `default_server_url()` | `ORIGIN_SERVER_URL` (validated `ws(s)://`) or `ws(s)://<host>/ws` | settings |
| `copy(text, cb)` | async Clipboard API, `execCommand` fallback | `DisplayServer.clipboard_set` |
| `share(title, text, url, cb)` | Web Share API; returns `"shared"` or `"copied"`; `cb` gets `shared`/`cancelled`/`copied` | copies |
| `share_file(...)` | Web Share API level 2 with files, else download | writes `user://exports/` |
| `download(name, bytes, mime)` | Blob download | `user://exports/` |
| `pick_file(host, accept, cb)` | `<input type=file>`, 16 MB limit, bytes delivered as `PackedByteArray`; `last_pick_error` | native `FileDialog` |
| `toggle_fullscreen()`, `is_fullscreen()`, `can_fullscreen()` | Fullscreen API | window mode |
| `storage_available/persistent()`, `request_persistent_storage()`, `storage_estimate()` | IndexedDB / Storage API | true |
| `can_install()`, `prompt_install()`, `is_standalone()`, `install_hint()` | install prompt / display mode | false |
| `update_available()`, `apply_update()` | service worker update | false / no-op |
| `online()`, `on_online()`, `on_visibility()` | `navigator.onLine`, `visibilitychange` + `pagehide/pageshow` | true / app notifications |
| `css_inset(side)` | `--sa-*` CSS variables (from `env(safe-area-inset-*)`) in physical pixels | 0 |
| `publish_state()`, `take_commands()` | `?test=1` automation hooks | none |

Commands starting with `platform:` pushed to `window.__origin_cmds` are executed by `Platform` itself (download, pick, copy, share, sharefile, fullscreen, persist, estimate, install, seturl, info);
results appear in `window.__origin_platform`. Other commands go to `App.test_command()`.

## Audio, focus, gestures

Godot resumes its AudioContext on input events; the shell additionally wraps `AudioContext` and resumes every created context on the first pointer/key gesture. The canvas takes focus on start, on click, and
when the window or tab regains focus. The shell blocks page zoom (pinch, ctrl+wheel, double-tap), the context menu on the canvas and key scrolling; `touch-action: none`, no overscroll, and layout uses `100dvh`.
Backgrounding is handled by `App._on_visibility` (save, pause, mute) and is exercised by the tests with synthetic and real visibility events.

## Browser support matrix (as actually tested)

| Browser / device | Status |
|---|---|
| Chromium 158 (Playwright, headless, desktop 1280x720) | **tested**: all browser tests |
| Chromium with Playwright device descriptors **iPhone 15, Pixel 7 (portrait + landscape)** | **EMULATED only**: viewport, DPR, touch and user agent; still the Chromium engine on desktop hardware |
| Real Safari / iOS, Firefox, Android Chrome, Edge, Samsung Internet | **not tested** (not available here). Expected to work where WebGL 2 + WebAssembly exist (Safari 15+, Firefox 79+, Chrome 80+), but unverified |
| Real "Add to Home Screen" / installed PWA | **not testable** here; only manifest validity, icons and service worker are checked |

## Known limitations

* Safari: no `beforeinstallprompt` (hint only), strict user-activation rules for clipboard/share/file picker (the fallbacks exist but are untested), IndexedDB can be evicted after 7 days of inactivity unless installed.
* iPhone Safari has no Fullscreen API; `toggle_fullscreen()` does nothing there.
* `cancel` on the file input is not reported by browsers without the `cancel` event (the callback then never fires if the player dismisses the picker).
* Service workers need a secure context (https or localhost); Chromium refuses them under an untrusted certificate, so `tls internal` setups cannot test offline mode.
* Godot reports 0 for static memory in release web builds (`mem` in the test state); JS heap is measured by the browser tests instead.
* Godot packs are not byte-reproducible, so two exports of identical sources get different build ids (harmless: every deploy is an update).
* The exported pack excludes `server/`, `tests/`, `tools/`; if client code ever needs one of them, `scripts/export_web.sh` refuses to export (it greps `src/`).
* Headless Chromium cannot hide a background tab and runs WebGL on SwiftShader (software), so frame rates below are not representative.

## Running the browser tests

```bash
scripts/test.sh --browser            # exports build/web if needed, runs Playwright against scripts/serve_web.py
scripts/test.sh --browser --export   # force a fresh export first
node tests/browser/run.js --filter=pwa:      # one group (names are "startup:", "devices:", "game:", "pwa:", "routes:", "bridge:", "errors:", "network:", "metrics:")
```

Output: console report, `build/browser_results.json`, `build/web_metrics.json`. The runner builds two extra variants from `build/web_raw` (`build/web_v2` for update tests, `build/web_sub` for the `/origin/` base path).
Caddy tests need Docker and the `caddy:2-alpine` image; without them they print "WSS NOT verified" and pass.

For multiplayer tests use `tests/browser/lib/harness.js`: `startStatic()`, `startGameServer({port, healthPort, env})` (spawns `godot --headless --path . -- --server ...` and waits for `/health`),
`startWsEcho()`, `launchBrowser()`, `openGame(browser, url, {path, query, device, permissions, initScript, ...})` returning a `Game` with `state()`, `waitState(pred)`, `cmd(...)`, `platform(key)`, `waitSW()`,
`errors()` (console errors, page errors and failed requests; Godot warnings are filtered), and the `assert`/`test`/`note` helpers in `lib/runner.js`. Add a file to `tests/browser/suites/`.

## Measurements (headless Chromium 158, software WebGL; not representative of devices)

Download size (build `88e96677c819`, all precached files plus `sw.js` and `config.js`): **44,772,320 B raw, 10,106,519 B gzip, 7,106,773 B brotli**.
Engine `engine.*.wasm` 43,699,190 B raw / 9,387,768 gzip / 6,410,453 brotli; `game.*.pck` 430,272 / 350,223 / 342,222; engine JS 317,142 / 80,007 / 68,663; `index.html` 32,906 / 10,662 / 9,115.
Time from navigation to `ready` (localhost, no throttling): cold 3,093 ms, warm with service worker 2,086 ms and 2,886 ms. JS heap used 13.8 MB (total 26.6 MB). FPS over 10 s in the stub solo world:
average 40.1 (min 22, max 50). Per-file numbers: `build/web_metrics.json`.

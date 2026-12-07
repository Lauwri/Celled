# Security notes

What the code does today, what it does not do, and what a public deployment still needs. Protocol details are in
[MULTIPLAYER.md](MULTIPLAYER.md), deployment details in [DEPLOYMENT.md](DEPLOYMENT.md).

## Trust model

The server is authoritative. Clients send inputs (movement, ability presses, growth and mutation choices, lobby
actions); the server runs the simulation and sends each player a snapshot of what that player is allowed to see.
Nothing a client reports about its own state is trusted.

* Every frame is size limited, type checked against a schema and rate limited. Malformed, oversized or unknown
  frames add strikes; repeated strikes disconnect the client.
* Mutation picks, growth, abilities, bonding and transfers are validated on the server against the same rules the
  offline game uses (cost, cooldown, adjacency, stage limits, consent for bonds).
* Camouflaged rivals are left out of the snapshots of players who should not see them, so a modified client cannot
  reveal them.
* Deathmatch starts every participant from the same primitive cell. Imported genomes, account progression and
  cosmetics give no advantage there.
* The client and server compare a protocol version and a checksum of the game data during the handshake.

## Accounts and sessions

* Guests get a random session token (from the engine's cryptographic random source). The server stores only a
  hash of it. Tokens are sent in the hello frame, never in URLs.
* A guest can be upgraded to a named account. Passwords are hashed with PBKDF2-HMAC-SHA256 (100,000 iterations by
  default, `ORIGIN_PBKDF2_ITERS`), with a per-account random salt, on a worker thread.
* Login and registration are refused unless the connection is `wss://` or loopback, on both sides: the client
  will not send a password over plain `ws://` to a remote host and the server rejects the request.
* Login attempts are rate limited per connection (5 in a burst, then one every 12 seconds) and per account name.
  Wrong password and unknown name produce the same answer.
* `ORIGIN_ENV=production` makes the server refuse to start unless TLS is configured directly
  (`ORIGIN_TLS_CERT` / `ORIGIN_TLS_KEY`) or `ORIGIN_SECURE_TRANSPORT=1` declares a TLS-terminating proxy in
  front. Development mode allows plain WebSocket for local testing only. This start-up refusal is tested
  (`scripts/test_multiplayer.sh`).

## Data from outside

* URL routes (`/join/…`, `/genome/…`, `/challenge/…`, `/replay/…`, and the query and hash forms) are parsed by
  one function that drops unknown kinds, keeps only `[A-Za-z0-9_-]` and limits the length. Tested in the browser.
* Genome codes are versioned, checksummed and validated cell by cell (known types, connected body, size and
  mutation limits) before preview or import. A code contains the organism only: no player name, account or
  device data.
* Save files, profiles and settings are versioned JSON, validated field by field, written atomically with a
  backup copy, and a damaged file falls back to the backup instead of crashing.
* Replays are validated when opened (magic, version, size limits, decompression limit). Public replays and
  leaderboards carry display names only.
* The supplied Caddy configuration sends a Content-Security-Policy without `unsafe-eval` (it allows
  `wasm-unsafe-eval` for the engine and `unsafe-inline` because the shell is a single self-contained file); the
  JavaScript bridge does not use `eval`. The service worker only caches same-origin build files listed in the build manifest.

## Secrets

No secret is stored in the repository. `.env` is ignored by git and `.env.example` contains placeholders only.
The server reads its configuration from the environment. TLS certificates are obtained by Caddy at run time and
live in a Docker volume.

## Money

There are no purchases. `PaymentProvider` is a disabled stub that always answers "no payment provider
configured"; cosmetics are bought with currency earned by playing. No advertising SDK is included. Real payments
must not be switched on without a configured and verified provider and server-side receipt validation.

## Known gaps before a public competitive launch

* No `Origin` header check on the WebSocket handshake. Any web page can open a connection; it gets a guest
  session only, but an allow-list should be added.
* `ORIGIN_SECURE_TRANSPORT=1` is a declaration by the operator. If the proxy also forwards plain HTTP, passwords
  could travel unencrypted on the first hop. The supplied Caddy configuration redirects HTTP to HTTPS.
* Behind a proxy all clients share one peer address, so per-address limits need the forwarded address
  (not implemented).
* Accounts are one JSON file rewritten as a whole: fine for a small community, not for large scale. No e-mail,
  no password reset, no account deletion flow, no moderation or reporting tools, no profanity filter beyond
  character stripping.
* Movement is validated by simulation (the server moves you), but there is no statistical cheat detection, for
  example for aim or reaction automation.
* TLS was exercised with a locally generated certificate only (Caddy `tls internal`); a certificate from a public
  authority on a real domain has not been tested.
* No third-party security review or penetration test has been done.

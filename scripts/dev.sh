#!/usr/bin/env bash
# Local development: exports the web build if needed, starts the game server (when present) and the static web server,
# prints the URLs and shuts everything down on Ctrl-C.
# Usage: scripts/dev.sh [--rebuild] [--no-server] [--port 8080]
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts/_env.sh
. scripts/_env.sh
load_env

REBUILD=0; WITH_SERVER=1
PORT="${ORIGIN_WEB_PORT:-8080}"
while [ $# -gt 0 ]; do
	case "$1" in
		--rebuild) REBUILD=1 ;;
		--no-server) WITH_SERVER=0 ;;
		--port) shift; PORT="${1:?--port needs a number}" ;;
		*) echo "unknown option $1" >&2; exit 2 ;;
	esac
	shift
done
SERVER_PORT="${ORIGIN_PORT:-24565}"
HEALTH_PORT="${ORIGIN_HEALTH_PORT:-24566}"

if [ "$REBUILD" -eq 1 ] || [ ! -f build/web/index.html ]; then
	scripts/export_web.sh
fi

pids=()
cleanup() {
	trap - INT TERM EXIT
	for p in "${pids[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null || true; done
	wait 2>/dev/null || true
	echo "stopped"
}
trap cleanup INT TERM EXIT

if [ "$WITH_SERVER" -eq 1 ] && [ -f server/server_main.gd ]; then
	scripts/server.sh >"build/server.log" 2>&1 &
	pids+=($!)
	for _ in $(seq 1 60); do
		curl -fsS "http://127.0.0.1:${HEALTH_PORT}/health" >/dev/null 2>&1 && break
		kill -0 "${pids[0]}" 2>/dev/null || { echo "server exited; see build/server.log" >&2; exit 1; }
		sleep 0.5
	done
	# the dev static server has no /ws proxy: point the client straight at the server
	printf 'window.ORIGIN_SERVER_URL = "ws://127.0.0.1:%s";\n' "$SERVER_PORT" > build/web/config.js
	echo "game server: ws://127.0.0.1:${SERVER_PORT}  health: http://127.0.0.1:${HEALTH_PORT}/health"
else
	[ "$WITH_SERVER" -eq 0 ] || echo "note: server/server_main.gd not present in this checkout; starting the web server only"
fi

python3 -I scripts/serve_web.py --dir build/web --port "$PORT" &
pids+=($!)
sleep 0.5
echo
echo "  game:   http://localhost:${PORT}/"
echo "  routes: http://localhost:${PORT}/solo  /play  /join/CODE  /genome/CODE  /challenge/ID  /replay/ID"
echo "  tests:  http://localhost:${PORT}/?test=1   (automation hooks)"
echo "Ctrl-C to stop."
wait "${pids[-1]}"

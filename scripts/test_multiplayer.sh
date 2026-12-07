#!/usr/bin/env bash
# End-to-end multiplayer check over real WebSockets: starts a server process on a free localhost port,
# runs bot processes (2 deathmatch quick-match bots, then a co-op pair), queries /health, asserts on
# the BOT_RESULT lines, shuts everything down. Exit code 0 only when everything passed.
# Usage: scripts/test_multiplayer.sh [dm-seconds] [coop-seconds]
set -uo pipefail
cd "$(dirname "$0")/.."
DM_SECONDS="${1:-12}"
COOP_SECONDS="${2:-8}"
WORK="$(mktemp -d /tmp/origin_mp_e2e.XXXXXX)"
trap 'kill "${SERVER_PID:-0}" 2>/dev/null; wait 2>/dev/null; rm -rf "$WORK"' EXIT

free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'; }
PORT="$(free_port)"; HPORT="$(free_port)"
FAIL=0
check() { if [ "$1" = 0 ]; then echo "  ok:   $2"; else echo "  FAIL: $2"; FAIL=1; fi; }

echo "== starting server on port $PORT (health $HPORT)"
ORIGIN_LOBBY_COUNTDOWN=3 timeout 300 godot --headless -- --server --port="$PORT" --health-port="$HPORT" --data="$WORK/data" --bind=127.0.0.1 > "$WORK/server.log" 2>&1 &
SERVER_PID=$!
for i in $(seq 1 60); do
	if curl -fs "http://127.0.0.1:$HPORT/health" > /dev/null 2>&1; then break; fi
	sleep 0.5
done
HEALTH="$(curl -fs "http://127.0.0.1:$HPORT/health" || true)"
echo "   /health before: $HEALTH"
echo "$HEALTH" | grep -q '"status":"ok"'; check $? "health endpoint answers"
[ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$HPORT/accounts.json")" = 404 ]; check $? "other paths are 404"

run_bot() { # name mode duration [extra args]
	local name="$1" mode="$2" dur="$3"; shift 3
	timeout 120 godot --headless -- --bot --url="ws://127.0.0.1:$PORT" --mode="$mode" --duration="$dur" --name="$name" "$@" > "$WORK/$name.log" 2>&1
	echo $? > "$WORK/$name.code"
}

echo "== deathmatch: 2 bots quick-match ($DM_SECONDS s of play)"
run_bot BotA deathmatch "$DM_SECONDS" &
P1=$!
run_bot BotB deathmatch "$DM_SECONDS" &
P2=$!
sleep 6
HEALTH_MID="$(curl -fs "http://127.0.0.1:$HPORT/health" || true)"
echo "   /health during the match: $HEALTH_MID"
echo "$HEALTH_MID" | grep -q '"matches":1'; check $? "health reports the running match"
wait "$P1" "$P2"

echo "== co-op: 2 bots quick-match ($COOP_SECONDS s of play)"
run_bot BotC coop "$COOP_SECONDS" &
P3=$!
run_bot BotD coop "$COOP_SECONDS" &
P4=$!
wait "$P3" "$P4"

for b in BotA BotB BotC BotD; do
	echo "-- $b"
	grep -E '^\{' "$WORK/$b.log" | tail -2
	LINE="$(grep '^BOT_RESULT ' "$WORK/$b.log" | tail -1)"
	echo "   $LINE"
	[ "$(cat "$WORK/$b.code" 2>/dev/null)" = 0 ]; check $? "$b exit code 0"
	echo "$LINE" | grep -q '"played":true'; check $? "$b played a match"
	SNAPS="$(echo "${LINE#BOT_RESULT }" | python3 -c 'import sys,json; print(json.load(sys.stdin).get("snapshots",0))' 2>/dev/null || echo 0)"
	[ "${SNAPS:-0}" -gt 20 ]; check $? "$b received snapshots ($SNAPS)"
	echo "$LINE" | grep -q '"bad_snapshots":0'; check $? "$b saw no corrupt snapshots"
done

HEALTH_END="$(curl -fs "http://127.0.0.1:$HPORT/health" || true)"
echo "   /health after: $HEALTH_END"
echo "$HEALTH_END" | grep -q '"matches":0'; check $? "matches closed after the bots left"

kill -TERM "$SERVER_PID" 2>/dev/null
sleep 1
echo "== server log (tail)"
tail -n 8 "$WORK/server.log"
grep -qE "SCRIPT ERROR|Parse Error" "$WORK/server.log" && { echo "  FAIL: script errors in the server log"; FAIL=1; }
for b in BotA BotB BotC BotD; do grep -qE "SCRIPT ERROR|Parse Error" "$WORK/$b.log" && { echo "  FAIL: script errors in $b"; FAIL=1; }; done
if grep -q "token\|password" "$WORK/server.log"; then echo "  FAIL: server log mentions secrets"; FAIL=1; fi
[ -f "$WORK/data/accounts.json" ]; check $? "accounts file written on shutdown"
echo "== production mode without secure transport must refuse to start"
timeout 60 godot --headless -- --server --env=production --port="$(free_port)" --health-port=0 --data="$WORK/prod" > "$WORK/prod.log" 2>&1
CODE=$?
[ "$CODE" = 2 ]; check $? "exit code 2 (got $CODE)"
grep -q "refusing to start" "$WORK/prod.log"; check $? "clear refusal message logged"
if [ "$FAIL" = 0 ]; then echo "== PASS: multiplayer end-to-end"; else echo "== FAILED: multiplayer end-to-end"; fi
exit "$FAIL"

#!/usr/bin/env bash
# Runs the game server (headless Godot) in the foreground. Usage: scripts/server.sh [extra server args]
# Environment (see .env.example): ORIGIN_PORT, ORIGIN_HEALTH_PORT, ORIGIN_ENV, ORIGIN_SECURE_TRANSPORT, ORIGIN_DATA_DIR,
# ORIGIN_MAX_CLIENTS, ORIGIN_MAX_MATCHES, ORIGIN_TLS_CERT, ORIGIN_TLS_KEY, GODOT.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts/_env.sh
. scripts/_env.sh
load_env

GODOT="${GODOT:-godot}"
export ORIGIN_ENV="${ORIGIN_ENV:-development}"
export ORIGIN_DATA_DIR="${ORIGIN_DATA_DIR:-$PWD/.server-data}"
mkdir -p "$ORIGIN_DATA_DIR"
if [ ! -f server/server_main.gd ]; then
	echo "error: server/server_main.gd does not exist in this checkout (the server is developed separately)" >&2
	exit 1
fi
exec "$GODOT" --headless --path . -- --server --port="${ORIGIN_PORT:-24565}" --health-port="${ORIGIN_HEALTH_PORT:-24566}" "$@"

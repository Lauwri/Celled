#!/usr/bin/env bash
# Builds the images and starts the production stack (Caddy + game server) with docker compose.
# Usage: scripts/deploy.sh [--no-build] [--down]
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts/_env.sh
. scripts/_env.sh

BUILD=1
COMPOSE=(docker compose -f deploy/docker-compose.yml --env-file .env)
while [ $# -gt 0 ]; do
	case "$1" in
		--no-build) BUILD=0 ;;
		--down) "${COMPOSE[@]}" down; exit 0 ;;
		*) echo "unknown option $1" >&2; exit 2 ;;
	esac
	shift
done

command -v docker >/dev/null || { echo "error: docker is not installed" >&2; exit 1; }
docker compose version >/dev/null 2>&1 || { echo "error: the docker compose plugin is not available" >&2; exit 1; }
[ -f .env ] || { echo "error: .env not found. Copy .env.example to .env and set ORIGIN_DOMAIN." >&2; exit 1; }
load_env
case "${ORIGIN_DOMAIN:-}" in
	''|play.example.org|*example*) echo "error: set a real ORIGIN_DOMAIN in .env (currently '${ORIGIN_DOMAIN:-}')" >&2; exit 1 ;;
esac

echo "== validating compose file"
"${COMPOSE[@]}" config -q

if [ "$BUILD" -eq 1 ]; then
	echo "== building images (downloads Godot; see GODOT_URL / GODOT_TEMPLATES_URL in .env.example for mirrors)"
	"${COMPOSE[@]}" build
fi
echo "== starting"
"${COMPOSE[@]}" up -d --remove-orphans

echo "== waiting for health"
for _ in $(seq 1 60); do
	bad="$("${COMPOSE[@]}" ps --format '{{.Service}} {{.Health}}' | grep -v ' healthy$' || true)"
	[ -z "$bad" ] && { echo "all services healthy"; "${COMPOSE[@]}" ps; echo "https://${ORIGIN_DOMAIN}/"; exit 0; }
	sleep 3
done
echo "error: services did not become healthy:" >&2
"${COMPOSE[@]}" ps >&2
"${COMPOSE[@]}" logs --tail 40 >&2
exit 1

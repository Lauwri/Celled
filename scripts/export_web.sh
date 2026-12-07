#!/usr/bin/env bash
# Exports the web build into build/web (idempotent). Usage: scripts/export_web.sh [--skip-godot] [--base /path/]
# Environment: ORIGIN_SERVER_URL, ORIGIN_PUBLIC_URL, ORIGIN_BASE_PATH, ORIGIN_VERSION, ORIGIN_BROTLI_QUALITY, GODOT (binary)
set -euo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
SKIP_GODOT=0
while [ $# -gt 0 ]; do
	case "$1" in
		--skip-godot) SKIP_GODOT=1 ;;
		--base) shift; export ORIGIN_BASE_PATH="${1:?--base needs a path}" ;;
		*) echo "unknown option $1" >&2; exit 2 ;;
	esac
	shift
done

if [ "$SKIP_GODOT" -eq 0 ]; then
	# the client must not reference code that the web preset leaves out of the pack
	if grep -rnE "res://(server|tests|tools)/" src --include=*.gd | grep -vE "src/(main|app)\.gd" | grep -q .; then
		echo "error: client code under src/ references res://server, tests or tools (excluded from the web pack):" >&2
		grep -rnE "res://(server|tests|tools)/" src --include=*.gd | grep -vE "src/(main|app)\.gd" >&2
		exit 1
	fi
	rm -rf build/web_raw
	mkdir -p build/web_raw
	echo "== importing project"
	timeout 300 "$GODOT" --headless --import >/dev/null 2>&1 || true
	echo "== exporting (Web, single-threaded)"
	timeout 600 "$GODOT" --headless --export-release Web build/web_raw/index.html 2>&1 | grep -E "ERROR|WARNING|Error|error:" | grep -vE "savepack" || true
fi
[ -f build/web_raw/index.html ] || { echo "error: Godot export produced no build/web_raw/index.html" >&2; exit 1; }

python3 -I scripts/web_stamp.py --raw build/web_raw --static web --out build/web
echo "== done: build/web ($(du -sh build/web | cut -f1) on disk including .gz/.br copies)"

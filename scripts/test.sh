#!/usr/bin/env bash
# Runs the test suites. Usage: scripts/test.sh [--godot] [--browser] [--filter=text] [--export]
#   --godot     Godot unit/integration/simulation tests only
#   --browser   Playwright browser tests only (exports the web build first when build/web is missing, or with --export)
#   (default)   both, Godot first
# Browser tests need Node 22 with the `playwright` package and a Chromium; they use scripts/serve_web.py.
set -euo pipefail
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"
DO_GODOT=0; DO_BROWSER=0; FILTER=""; FORCE_EXPORT=0
for a in "$@"; do
	case "$a" in
		--godot) DO_GODOT=1 ;;
		--browser) DO_BROWSER=1 ;;
		--export) FORCE_EXPORT=1 ;;
		--filter=*) FILTER="${a#--filter=}" ;;
		*) echo "unknown option $a" >&2; exit 2 ;;
	esac
done
[ "$DO_GODOT" -eq 0 ] && [ "$DO_BROWSER" -eq 0 ] && { DO_GODOT=1; DO_BROWSER=1; }

status=0
if [ "$DO_GODOT" -eq 1 ]; then
	echo "== Godot tests"
	timeout 1200 "$GODOT" --headless --import >/dev/null 2>&1 || true
	if ! timeout 1800 "$GODOT" --headless -- --tests ${FILTER:+--filter="$FILTER"}; then status=1; fi
fi
if [ "$DO_BROWSER" -eq 1 ]; then
	echo "== browser tests (Chromium via Playwright)"
	if [ "$FORCE_EXPORT" -eq 1 ] || [ ! -f build/web/index.html ] || [ ! -f build/web_raw/index.html ]; then
		scripts/export_web.sh
	fi
	if ! node tests/browser/run.js ${FILTER:+--filter="$FILTER"}; then status=1; fi
fi
exit "$status"

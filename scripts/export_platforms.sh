#!/usr/bin/env bash
# Exports the native builds into build/: Linux, Windows, macOS (unsigned zip) and the headless Linux server.
# Android and iOS are skipped unless their toolchains are configured (see docs/DEPLOYMENT.md).
# Usage: scripts/export_platforms.sh [linux] [windows] [macos] [server] [android] [ios]   (default: linux windows macos server)
set -euo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
TARGETS=("$@")
[ ${#TARGETS[@]} -gt 0 ] || TARGETS=(linux windows macos server)

echo "== importing project"
timeout 300 "$GODOT" --headless --import >/dev/null 2>&1 || true

failures=0
export_one() {  # name preset output
	local name="$1" preset="$2" out="$3"
	mkdir -p "$(dirname "$out")"
	rm -f "$out"
	echo "== $name: $preset -> $out"
	local log
	log="$(timeout 900 "$GODOT" --headless --export-release "$preset" "$out" 2>&1 || true)"
	if [ -s "$out" ]; then
		echo "   ok: $(du -h "$out" | cut -f1)  $(sha256sum "$out" | cut -c1-16)"
	else
		echo "   FAILED: no output produced" >&2
		echo "$log" | grep -E "ERROR|error|Error" | head -8 >&2 || true
		failures=$((failures + 1))
	fi
}

for t in "${TARGETS[@]}"; do
	case "$t" in
		linux)   export_one linux   "Linux"           build/linux/origin.x86_64 ;;
		windows) export_one windows "Windows Desktop" build/windows/origin.exe ;;
		macos)   export_one macos   "macOS"           build/macos/origin.zip
		         echo "   note: unsigned and not notarised; macOS Gatekeeper will block it until it is signed (needs an Apple Developer identity)" ;;
		server)  export_one server  "Linux Server"    build/server/origin-server.x86_64 ;;
		android)
			if [ -n "${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}" ] && [ -n "${ORIGIN_ANDROID_KEYSTORE:-}" ]; then
				export_one android "Android" build/android/origin.aab
			else
				echo "== android: SKIPPED (set ANDROID_HOME and ORIGIN_ANDROID_KEYSTORE; needs the Android SDK, JDK and a signing keystore; not produced here)"
			fi ;;
		ios)
			if [ "$(uname -s)" = "Darwin" ] && command -v xcodebuild >/dev/null 2>&1 && [ -n "${ORIGIN_IOS_TEAM_ID:-}" ]; then
				export_one ios "iOS" build/ios/origin.ipa
			else
				echo "== ios: SKIPPED (needs macOS with Xcode and ORIGIN_IOS_TEAM_ID / a provisioning profile; not produced here)"
			fi ;;
		*) echo "unknown target '$t' (linux windows macos server android ios)" >&2; exit 2 ;;
	esac
done

[ "$failures" -eq 0 ] || { echo "$failures export(s) failed" >&2; exit 1; }
echo "== done"

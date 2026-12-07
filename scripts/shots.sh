#!/usr/bin/env bash
# Scripted screenshots under a virtual display. Usage: scripts/shots.sh "<steps>" [WxH] [out-dir]
# Example: scripts/shots.sh "solo:4242,wait:3,snap:solo" 720x1280
set -euo pipefail
cd "$(dirname "$0")/.."
STEPS="${1:?steps required}"
SIZE="${2:-720x1280}"
OUT="${3:-res://build/shots}"
W="${SIZE%x*}"; H="${SIZE#*x}"
exec xvfb-run -a -s "-screen 0 ${W}x${H}x24" godot --path . --rendering-driver opengl3 --resolution "${W}x${H}" -- --shots="$STEPS" --size="$SIZE" --out="$OUT"

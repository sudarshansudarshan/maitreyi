#!/bin/bash
# Builds MathCheck.app next to this script and opens it.
# MiniMax key (optional): put it in minimax_key.txt beside this script, or export MINIMAX_API_KEY.
set -euo pipefail
cd "$(dirname "$0")"

APP="MathCheck.app"
KEY="${MINIMAX_API_KEY:-}"
if [ -z "$KEY" ] && [ -f minimax_key.txt ]; then KEY="$(tr -d '[:space:]' < minimax_key.txt)"; fi
MODEL="${MINIMAX_MODEL:-MiniMax-M3}"
ENDPOINT="${MINIMAX_ENDPOINT:-https://api.minimax.io/v1/chat/completions}"

command -v swiftc >/dev/null || { echo "Swift not found. Run: xcode-select --install"; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
TARGET="$(uname -m)-apple-macos14.0"
OUT="$APP/Contents/MacOS/MathCheck"

echo "Compiling (Apple on-device + MiniMax engines)…"
if ! swiftc -O -swift-version 5 -parse-as-library -target "$TARGET" MathCheck.swift Orientation.swift -o "$OUT" 2> build_errors.txt; then
  echo "Apple engine did not compile on this SDK (details in build_errors.txt). Building MiniMax-only…"
  swiftc -O -swift-version 5 -parse-as-library -target "$TARGET" -DNO_APPLE MathCheck.swift Orientation.swift -o "$OUT"
fi

echo "Compiling the orientation helper for the web app…"
mkdir -p web
swiftc -O -swift-version 5 -target "$TARGET" Orientation.swift orient/main.swift -o web/orient \
  && codesign --force --sign - web/orient >/dev/null \
  || echo "Orientation helper did not compile; the web app will send photos as they are."

plutil -replace MiniMaxAPIKey -string "$KEY" "$APP/Contents/Info.plist"
plutil -replace MiniMaxModel -string "$MODEL" "$APP/Contents/Info.plist"
plutil -replace MiniMaxEndpoint -string "$ENDPOINT" "$APP/Contents/Info.plist"

codesign --force --sign - "$APP" >/dev/null
[ -n "$KEY" ] && echo "MiniMax key embedded." || echo "No MiniMax key: Apple engine only."

if [ "${1:-}" = "--install" ]; then
  rm -rf "/Applications/$APP" && cp -R "$APP" /Applications/ && echo "Installed to /Applications." && open "/Applications/$APP"
else
  open "$APP"
fi

#!/bin/zsh
# macOS: double-click to start MathCheck, then it opens in your browser.
cd "$(dirname "$0")" || exit 1
if [ ! -x .runtime/node/bin/node ]; then
  echo "Project-local Node.js is missing. See the Setup section in README.md."
  read
  exit 1
fi
# Build the optional on-device orientation helper the first time (needs Xcode Command Line Tools).
[ -x orient/orient ] || { xcode-select -p >/dev/null 2>&1 && ./orient/build.sh; }
(sleep 1; open "http://localhost:${PORT:-4747}") &
exec ./.runtime/node/bin/node server.js

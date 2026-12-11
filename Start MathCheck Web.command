#!/bin/zsh -l
# macOS: double-click to start MathCheck, then it opens in your browser.
cd "$(dirname "$0")"
command -v node >/dev/null || { [ -s "$HOME/.nvm/nvm.sh" ] && source "$HOME/.nvm/nvm.sh"; }
command -v node >/dev/null || { echo "Node.js not found. Install it from https://nodejs.org"; read; exit 1; }
# Build the optional on-device orientation helper the first time (needs Xcode Command Line Tools).
[ -x orient/orient ] || { command -v swiftc >/dev/null && ./orient/build.sh; }
(sleep 1; open "http://localhost:4747") &
node server.js

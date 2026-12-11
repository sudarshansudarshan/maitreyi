#!/bin/zsh -l
# Double-click to start MathCheck web on this Mac, then it opens in your browser.
cd "$(dirname "$0")"
command -v node >/dev/null || { [ -s "$HOME/.nvm/nvm.sh" ] && source "$HOME/.nvm/nvm.sh"; }
command -v node >/dev/null || { echo "Node.js not found. Install it from nodejs.org"; read; exit 1; }
(sleep 1; open "http://localhost:4747") &
node server.js

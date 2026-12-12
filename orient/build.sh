#!/bin/bash
# Optional, macOS only: builds the on-device orientation helper (orient/orient) that
# server.js uses to turn photos upright with Apple Vision. Needs Xcode Command Line Tools.
# Without it, the server asks the model which way the writing faces instead.
set -e
cd "$(dirname "$0")"
mkdir -p ../.runtime/swift-modules
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
  -module-cache-path ../.runtime/swift-modules Orientation.swift main.swift -o orient
codesign --force --sign - orient >/dev/null 2>&1 || true
echo "Built orient/orient"

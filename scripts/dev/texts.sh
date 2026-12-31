#!/bin/zsh
# Compares the German texts with what is in the code, without the other checks.
set -euo pipefail
cd "${0:A:h:h:h}"; CACHE="${FASTFONT_BUILD_CACHE:-$HOME/Library/Caches/FastFont-build}"; export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
[[ -d "$CACHE/strings" && -d "$CACHE/strings-build" ]] || rm -rf "$CACHE/strings" "$CACHE/strings-build"
mkdir -p "$CACHE/strings"
swift build --disable-keychain -c debug --product FastFont --scratch-path "$CACHE/strings-build" -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$CACHE/strings" > "$CACHE/strings.log" 2>&1 || { tail -20 "$CACHE/strings.log"; exit 1; }
scripts/strings.py "$CACHE/strings"

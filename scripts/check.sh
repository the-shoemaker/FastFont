#!/bin/zsh
# Runs every check of FastFont. Nothing of the real library, its settings or active fonts is touched.
#
#   scripts/check.sh            the core, the translations, and the main tasks in the real app
#   FASTFONT_LIVE=1             also downloads from Google Fonts in the core checks
#   FASTFONT_LIBRARY=<file>     uses a copy of this library.json for the app, instead of a small one with system fonts
set -euo pipefail
ROOT="${0:A:h:h}"; CACHE="${FASTFONT_BUILD_CACHE:-$HOME/Library/Caches/FastFont-build}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$ROOT"

echo "› Core"
swift run --disable-keychain -c debug --scratch-path "$CACHE/spm" FastFontCoreChecks 2>&1 | grep -vE "^(\[|Build|Building|warning)" | tail -15
[[ ${pipestatus[1]} == 0 ]] || exit 1

echo "› Translations"
# The compiler writes one file per source and leaves out unchanged ones, so both folders stay and are thrown away together.
[[ -d "$CACHE/strings" && -d "$CACHE/strings-build" ]] || rm -rf "$CACHE/strings" "$CACHE/strings-build"
mkdir -p "$CACHE/strings"
for f in "$CACHE"/strings/*.stringsdata(N); do [[ -n "$(find Sources -name "${f:t:r}.swift" -print -quit)" ]] || rm -f "$f"; done
swift build --disable-keychain -c debug --product FastFont --scratch-path "$CACHE/strings-build" -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$CACHE/strings" > "$CACHE/strings.log" 2>&1 || { tail -20 "$CACHE/strings.log"; exit 1; }
scripts/strings.py "$CACHE/strings"

echo "› App"
FASTFONT_DEV=1 FASTFONT_INSTALL_DIR="$CACHE/check" scripts/build.sh | tail -1
TEST="$(mktemp -d "${TMPDIR:-/tmp}/fastfont-check.XXXXXX")"; mkdir -p "$TEST/Data"
trap 'defaults delete "fastfont.test.${TEST:t}" >/dev/null 2>&1 || true; rm -rf "$TEST"' EXIT
if [[ -n "${FASTFONT_LIBRARY:-}" ]]; then cp "$FASTFONT_LIBRARY" "$TEST/Data/library.json"
else echo '{"sources":[{"id":"8D0B8A3E-0C1C-4B0E-9B1D-0F2E5D3C4A11","name":"Fonts","rootURL":"file:///System/Library/Fonts/","includeInGlobalSearch":true,"autoActivateNewFonts":false}],"fonts":[],"collections":[]}' > "$TEST/Data/library.json"; fi
FASTFONT_TEST="$TEST" FASTFONT_FLOW=1 "$CACHE/check/FastFont.app/Contents/MacOS/FastFont" 2>&1 | grep -v "CollectionView"

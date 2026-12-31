#!/bin/zsh
# Pictures of the app with a small test library of system fonts, never the real one.
#   scripts/dev/pictures.sh <light|dark|light,dark> [names, with commas] [more for the app, such as -AppleLanguages "(de)"]
# FASTFONT_PICTURES=<folder> gives the page that finds fonts something to look at. BUILD=0 skips building.
set -euo pipefail
ROOT="${0:A:h:h:h}"; CACHE="${FASTFONT_BUILD_CACHE:-$HOME/Library/Caches/FastFont-build}"; TEST="$CACHE/dev-library"; OUT="$CACHE/dev-pictures"
LOOKS="${1:-light}"; ONLY="${2:-}"; (( $# > 1 )) && shift 2 || shift $#
[[ "${BUILD:-1}" == 1 ]] && FASTFONT_DEV=1 FASTFONT_INSTALL_DIR="$CACHE/check" "$ROOT/scripts/build.sh" | tail -1
mkdir -p "$TEST/Data" "$OUT"
[[ -f "$TEST/Data/library.json" ]] || echo '{"sources":[{"id":"8D0B8A3E-0C1C-4B0E-9B1D-0F2E5D3C4A11","name":"Fonts","rootURL":"file:///System/Library/Fonts/","includeInGlobalSearch":true,"autoActivateNewFonts":false}],"fonts":[],"collections":[]}' > "$TEST/Data/library.json"
[[ -n "$ONLY" ]] && export FASTFONT_ONLY="$ONLY"
FASTFONT_TEST="$TEST" FASTFONT_LOOKS="$LOOKS" FASTFONT_SHOTS="$OUT" "$CACHE/check/FastFont.app/Contents/MacOS/FastFont" "$@" 2>&1 | grep -v CollectionView
echo "$OUT"

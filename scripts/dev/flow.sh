#!/bin/zsh
# Fast build, then one part of the real app tried out in an empty library of its own.
#   scripts/dev/flow.sh [merge | find | add] [lines to show]
set -uo pipefail
cd "${0:A:h:h:h}"; C="${FASTFONT_BUILD_CACHE:-$HOME/Library/Caches/FastFont-build}"
scripts/build.sh --quick >/dev/null
grep 'error:' "$C/quick/build.log" | sort -u | cut -c1-260
grep -q 'Build complete' "$C/quick/build.log" || exit 1
T="$C/try-merge"; rm -rf "$T"; mkdir -p "$T/Data"
echo '{"sources":[{"id":"8D0B8A3E-0C1C-4B0E-9B1D-0F2E5D3C4A11","name":"Fonts","rootURL":"file:///System/Library/Fonts/","includeInGlobalSearch":true,"autoActivateNewFonts":false}],"fonts":[],"collections":[]}' > "$T/Data/library.json"
FASTFONT_TEST="$T" FASTFONT_FLOW="${1:-merge}" "$C/quick/FastFont Demo.app/Contents/MacOS/FastFont" 2>&1 | grep -v CollectionView | tail -"${2:-32}"

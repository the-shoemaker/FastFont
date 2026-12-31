#!/bin/zsh
# Builds FastFont and installs it into /Applications.
# Intermediate files live in ~/Library/Caches/FastFont-build, never in this (synced) folder.
#
#   scripts/build.sh            build and install
#   scripts/build.sh --run      ... and open it
#   scripts/build.sh --quick    a test copy in seconds, not optimised, nothing installed. Not for measuring speed or for a release.
#   scripts/build.sh --clean    remove the build cache
#
# FASTFONT_DEV=1 adds the pictures and checks of DevTools.swift. Never give such a build to anybody.
# FASTFONT_BUILD=<number> sets the build number, for testing updates.
# FASTFONT_INSTALL_DIR puts the app somewhere else, and then a running FastFont is left alone.
set -euo pipefail

ROOT="${0:A:h:h}"
CACHE="${FASTFONT_BUILD_CACHE:-$HOME/Library/Caches/FastFont-build}"
APP="${FASTFONT_INSTALL_DIR:-/Applications}/FastFont.app"

if [[ "${1:-}" == "--clean" ]]; then rm -rf "$CACHE"; echo "Removed $CACHE"; exit 0; fi

# SwiftUI macros need the full Xcode, not just the Command Line Tools.
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  XCODE="$(mdfind "kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'" 2>/dev/null | head -1)"
  [[ -z "$XCODE" && -d /Applications/Xcode.app ]] && XCODE=/Applications/Xcode.app
  [[ -n "$XCODE" ]] || { echo "✗ Xcode is needed to build"; exit 1; }
  export DEVELOPER_DIR="$XCODE/Contents/Developer"
fi

mkdir -p "$CACHE"
# The two kinds don't throw away each other's work.
SPM="$CACHE/spm"; [[ "${FASTFONT_DEV:-}" == "1" ]] && SPM="$CACHE/spm-dev"
CONFIG=release; WORK="$CACHE"; QUICK=
if [[ "${1:-}" == "--quick" ]]; then
  # An app of its own beside the installed one, with its own settings. Its library is the real one unless FASTFONT_TEST names a folder.
  QUICK=1; CONFIG=debug; SPM="$CACHE/spm-debug"; WORK="$CACHE/quick"; FASTFONT_INSTALL_DIR="$WORK"; APP="$WORK/FastFont Demo.app"
  export FASTFONT_DEV=1
  mkdir -p "$WORK"
fi

echo "› Compiling"
# Sparkle is public. Without this, SwiftPM looks for a password for GitHub in the keychain, and macOS may ask for it on the screen.
SWIFT=(swift build --disable-keychain --package-path "$ROOT" -c $CONFIG --product FastFont --scratch-path "$SPM")
LOG="$WORK/build.log"
if ! "${SWIFT[@]}" > "$LOG" 2>&1; then
  grep -E "error:" "$LOG" | sort -u | head -30
  echo "✗ Build failed (full log: $LOG)"
  exit 1
fi
OUT="$("${SWIFT[@]}" --show-bin-path)"; BIN="$OUT/FastFont"

echo "› Assembling"
STAGE="$WORK/stage/FastFont.app"
rm -rf "$WORK/stage"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
cp "$BIN" "$STAGE/Contents/MacOS/FastFont"
[[ -n "$QUICK" ]] || strip -x "$STAGE/Contents/MacOS/FastFont" 2>/dev/null || true
# SwiftPM can record the deployment target as the SDK version; macOS then draws an older design.
SDK="$(xcrun --sdk macosx --show-sdk-version)"
vtool -set-build-version macos 26.0 "$SDK" -replace -output "$STAGE/Contents/MacOS/FastFont" "$STAGE/Contents/MacOS/FastFont" 2>/dev/null || true
cp "$ROOT/Resources/Info.plist" "$STAGE/Contents/Info.plist"
for l in en de; do mkdir -p "$STAGE/Contents/Resources/$l.lproj"; cp "$ROOT/Resources/$l.lproj/Localizable.strings" "$ROOT/Resources/$l.lproj/InfoPlist.strings" "$STAGE/Contents/Resources/$l.lproj/"; done
for l in en de; do if [[ -f "$ROOT/Resources/$l.lproj/Localizable.stringsdict" ]]; then cp "$ROOT/Resources/$l.lproj/Localizable.stringsdict" "$STAGE/Contents/Resources/$l.lproj/"; fi; done
ditto "$ROOT/Resources/Licences" "$STAGE/Contents/Resources/Licences"
# What the font finder knows about letters, and the letters of all Google Fonts. docs/FINDER.md says how they are made.
ditto "$ROOT/Resources/Finder" "$STAGE/Contents/Resources/Finder"
# Sparkle, for the updates. FastFont isn't sandboxed, so its helpers for that stay out.
SPARKLE="$STAGE/Contents/Frameworks/Sparkle.framework"
mkdir -p "$STAGE/Contents/Frameworks"; ditto "$OUT/Sparkle.framework" "$SPARKLE"
rm -rf "$SPARKLE/Versions/B/XPCServices" "$SPARKLE/XPCServices"
"$ROOT/scripts/sparkle-words" "$SPARKLE"
# Every build counts up, whatever it was made from. A build is therefore never older than a release made before it.
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${FASTFONT_BUILD:-$(date -u +%y%m%d.%H%M)}" "$STAGE/Contents/Info.plist"
# The newest entry of the release notes is the version.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(sed -nE 's/^ *\.init\("([0-9.]+)", day:.*/\1/p' "$ROOT/Sources/FastFontApp/About.swift" | head -1)" "$STAGE/Contents/Info.plist"
[[ -z "$QUICK" ]] || /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ch.fastfont.FastFont.demo" -c "Delete :SUFeedURL" "$STAGE/Contents/Info.plist"
# Icon Composer file → layered Liquid Glass icon, plus an .icns for older places.
xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$STAGE/Contents/Resources" --app-icon AppIcon --platform macosx \
  --minimum-deployment-target 26.0 --target-device mac --output-partial-info-plist "$CACHE/icon.plist" > "$CACHE/icon.log" 2>&1 \
  || { cat "$CACHE/icon.log"; exit 1; }

echo "› Signing"
IDENTITY="${FASTFONT_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | grep -E 'Developer ID Application|Apple Development' | head -1 | awk '{print $2}' || true)}"
SIGN=(codesign --force --sign "${IDENTITY:--}")
# Without a certificate the hardened runtime would refuse to load Sparkle.
[[ -n "$IDENTITY" && "$IDENTITY" != "-" ]] && SIGN+=(--options runtime)
for part in "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app" "$SPARKLE"; do "${SIGN[@]}" "$part" 2>&1 | grep -v "replacing existing" || true; done
"${SIGN[@]}" --entitlements "$ROOT/Resources/FastFont.entitlements" "$STAGE" 2>&1 | grep -v "replacing existing" || true
codesign --verify --strict --deep "$STAGE"

if [[ -z "${FASTFONT_INSTALL_DIR:-}" ]] && pgrep -xq FastFont; then
  # Politely, so it can finish what it is doing.
  osascript -e 'tell application id "ch.fastfont.FastFont" to quit' >/dev/null 2>&1 || true
  for _ in {1..50}; do pgrep -xq FastFont || break; sleep 0.2; done
fi
mkdir -p "${APP:h}"
rm -rf "$APP"
mv "$STAGE" "$APP"
rm -rf "$WORK/stage"
[[ -z "$QUICK" ]] || echo "! Start it only with FASTFONT_TEST=<folder>, or it opens the real library."
echo "✓ $APP ($(du -sh "$APP" | cut -f1 | tr -d ' '))"
if [[ "${1:-}" == "--run" ]]; then open "$APP"; fi

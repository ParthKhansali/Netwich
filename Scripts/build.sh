#!/usr/bin/env bash
# Full pipeline: unit tests, project generation, compile, assemble, sign when an
# identity is available, and install a single canonical /Applications/Netwich.app
# so Spotlight / Applications never shows duplicate builds.
#
#   ./Scripts/build.sh                        # compile + install /Applications/Netwich.app
#   ./Scripts/build.sh --no-install           # compile only into build/Netwich.app
#   CODE_SIGN_IDENTITY="Developer ID Application: …" ./Scripts/build.sh
set -euo pipefail
cd "$(dirname "$0")/.."

INSTALL=1
CONFIG="Release"
for arg in "$@"; do
  case "$arg" in
    --no-install) INSTALL=0 ;;
    --debug) CONFIG="Debug" ;;
    --release) CONFIG="Release" ;;
  esac
done

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
DERIVED="build/DerivedData"

echo "==> swift test"
swift test

echo "==> xcodegen"
xcodegen generate --spec project.yml

rm -rf build
mkdir -p "$DERIVED"
touch build/.metadata_never_index

echo "==> xcodebuild ($CONFIG)"
xcodebuild \
  -project Merge.xcodeproj \
  -scheme Merge \
  -configuration "$CONFIG" \
  -derivedDataPath "$DERIVED" \
  -destination 'platform=macOS,arch=arm64' \
  CODE_SIGNING_ALLOWED="${CODE_SIGNING_ALLOWED:-NO}" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

PRODUCTS=$(xcodebuild -project Merge.xcodeproj -scheme Merge -configuration "$CONFIG" -derivedDataPath "$DERIVED" -showBuildSettings 2>/dev/null \
  | awk '/ BUILT_PRODUCTS_DIR/ {print $3; exit}')

if [ -d "$PRODUCTS/Netwich.app" ]; then
  APP="$PRODUCTS/Netwich.app"
else
  APP="$PRODUCTS/Merge.app"
fi

EXTENSION="$PRODUCTS/MergeProxy.systemextension"
DEST="$APP/Contents/Library/System Extensions"

# A system extension must live here for macOS to activate it.
echo "==> assemble"
mkdir -p "$DEST"
rm -rf "$DEST/MergeProxy.systemextension"
ditto "$EXTENSION" "$DEST/MergeProxy.systemextension"

# Build and bundle browser extension.
echo "==> bundle browser extensions"
if command -v npx >/dev/null 2>&1 && [ -d extension/src ]; then
  for entry in popup options background content; do
    npx --yes esbuild "extension/src/$entry.ts" \
      --bundle --minify \
      --outfile="extension/chrome/$entry.js" \
      --format=iife --platform=browser \
      || echo "note: esbuild skipped $entry.ts (using committed bundle)"
  done

  for f in popup.html options.html ui.css popup.js options.js background.js content.js; do
    [ -f "extension/chrome/$f" ] && cp "extension/chrome/$f" "extension/firefox/$f"
  done
  [ -d extension/chrome/icons ] && ditto extension/chrome/icons extension/firefox/icons
fi

for f in popup.html options.html ui.css popup.js options.js background.js content.js; do
  [ -f "extension/chrome/$f" ] && cp "extension/chrome/$f" "extension/$f"
done 2>/dev/null || true

echo "==> embed extension & brand resources"
mkdir -p "$APP/Contents/Resources/extension"
ditto extension/chrome "$APP/Contents/Resources/extension/chrome"
[ -d extension/firefox ] && ditto extension/firefox "$APP/Contents/Resources/extension/firefox"
if [ -d "App/Resources" ]; then
  ditto App/Resources "$APP/Contents/Resources"
fi
if [ -f "App/Resources/Netwich.icns" ]; then
  cp "App/Resources/Netwich.icns" "$APP/Contents/Resources/Netwich.icns"
fi

if [ -n "${CODE_SIGN_IDENTITY:-}" ]; then
  echo "==> sign"
  codesign --force --options runtime --timestamp \
    --entitlements Proxy/Proxy.entitlements \
    --identifier dev.parth.merge.proxy \
    -s "$CODE_SIGN_IDENTITY" "$DEST/MergeProxy.systemextension"
  codesign --force --options runtime --timestamp \
    --entitlements App/Netwich.entitlements \
    -s "$CODE_SIGN_IDENTITY" "$APP"
fi

echo "==> verify"
INFO="$DEST/MergeProxy.systemextension/Contents/Info.plist"
if [ -f "$INFO" ]; then
  /usr/libexec/PlistBuddy -c "Print :NSExtension:NSExtensionPointIdentifier" "$INFO" \
    || echo "WARNING: extension point missing from Info.plist"
else
  echo "WARNING: extension was not assembled"
fi

# Clean out any old DerivedData Netwich.app copies so Spotlight never duplicates them.
for old_dir in "$HOME"/Library/Developer/Xcode/DerivedData/Merge-*; do
  if [ -d "$old_dir" ]; then
    for old_app in "$old_dir/Build/Products/Debug/Netwich.app" "$old_dir/Build/Products/Release/Netwich.app"; do
      if [ -e "$old_app" ]; then
        "$LSREGISTER" -u "$old_app" 2>/dev/null || true
        rm -rf "$old_app"
      fi
    done
  fi
done

if [ "$INSTALL" = "1" ]; then
  echo "==> install single bundle to /Applications/Netwich.app"
  TARGET="/Applications/Netwich.app"
  "$LSREGISTER" -u "$APP" 2>/dev/null || true
  rm -rf "$TARGET"
  ditto "$APP" "$TARGET"
  rm -rf build
  "$LSREGISTER" -u "$HOME/Applications/Netwich.app" 2>/dev/null || true
  rm -rf "$HOME/Applications/Netwich.app"
  "$LSREGISTER" -f "$TARGET" 2>/dev/null || true
  du -sh "$TARGET"
  echo "==> $TARGET is ready (sole installed copy)"
else
  rm -rf build/Netwich.app
  ditto "$APP" build/Netwich.app
  "$LSREGISTER" -u build/Netwich.app 2>/dev/null || true
  "$LSREGISTER" -u "$APP" 2>/dev/null || true
  rm -rf "$DERIVED"
  du -sh build/Netwich.app
  echo "==> build/Netwich.app is ready"
fi

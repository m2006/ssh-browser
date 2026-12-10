#!/usr/bin/env bash
# Builds an unsigned iPhone IPA for SSHBrowser.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

select_xcode_26() {
  local candidate=""
  for path in \
    /Applications/Xcode_26.3.app/Contents/Developer \
    /Applications/Xcode_26.2.app/Contents/Developer \
    /Applications/Xcode_26.1.app/Contents/Developer \
    /Applications/Xcode_26.0.app/Contents/Developer \
    /Applications/Xcode_26.app/Contents/Developer
  do
    if [[ -d "$path" ]]; then
      candidate="$path"
      break
    fi
  done
  if [[ -z "$candidate" ]]; then
    echo "Xcode 26.x is required to compile glassEffect." >&2
    ls -1 /Applications | grep -i xcode || true
    exit 1
  fi
  echo "Selecting Xcode developer dir: $candidate"
  sudo xcode-select -s "$candidate"
}

select_xcode_26
echo "=== xcodebuild -version ==="
xcodebuild -version > /tmp/xcode-version.txt
cat /tmp/xcode-version.txt
VERSION_LINE="$(head -n 1 /tmp/xcode-version.txt)"
case "$VERSION_LINE" in
  Xcode\ 26*|Xcode\ 27*) ;;
  *) echo "Expected Xcode 26+, got: $VERSION_LINE" >&2; exit 1 ;;
esac

DERIVED="$ROOT/build/DerivedData"
STAGE="$ROOT/build/ipa-stage"
IPA="$ROOT/build/SSHBrowser-unsigned.ipa"

rm -rf "$STAGE" "$IPA"
mkdir -p "$ROOT/build"

xcodebuild \
  -project "$ROOT/SSHBrowser.xcodeproj" \
  -scheme SSHBrowser \
  -configuration Release \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGN_ENTITLEMENTS="" \
  DEVELOPMENT_TEAM="" \
  build

APP_SRC="$(find "$DERIVED" -path '*Release-iphoneos/SSHBrowser.app' -type d | head -n 1)"
if [[ -z "$APP_SRC" ]]; then
  echo "SSHBrowser.app was not produced" >&2
  exit 1
fi

mkdir -p "$STAGE/Payload"
ditto "$APP_SRC" "$STAGE/Payload/SSHBrowser.app"
rm -rf "$STAGE/Payload/SSHBrowser.app/_CodeSignature" \
  "$STAGE/Payload/SSHBrowser.app/embedded.mobileprovision"
if command -v codesign >/dev/null 2>&1; then
  codesign --remove-signature "$STAGE/Payload/SSHBrowser.app" || true
fi

INFO="$STAGE/Payload/SSHBrowser.app/Info.plist"
EXEC="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$INFO")"
NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$INFO")"
DISP="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$INFO")"
VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$INFO")"
MINOS="$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$INFO" 2>/dev/null || true)"

[[ "$EXEC" == "SSHBrowser" ]]
[[ "$NAME" == "SSHBrowser" ]]
[[ "$DISP" == "澜浏览器" ]]
[[ -f "$STAGE/Payload/SSHBrowser.app/SSHBrowser" ]]

echo "Executable: $EXEC"
echo "Display: $DISP"
echo "Version: $VER ($BUILD)"
echo "MinimumOSVersion: ${MINOS:-unknown}"
file "$STAGE/Payload/SSHBrowser.app/SSHBrowser" || true
lipo -info "$STAGE/Payload/SSHBrowser.app/SSHBrowser" || true

(
  cd "$STAGE"
  zip -r -y -X "$IPA" Payload
)

python3 - "$IPA" << 'PY2'
import sys, zipfile
path = sys.argv[1]
with zipfile.ZipFile(path) as archive:
    bad = [name for name in archive.namelist() if any(ord(ch) > 127 for ch in name)]
    if bad:
        raise SystemExit("non-ascii zip entry names: " + repr(bad))
    print(f"zip entries: {len(archive.namelist())}")
PY2

ls -lh "$IPA"

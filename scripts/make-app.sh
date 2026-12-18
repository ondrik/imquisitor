#!/usr/bin/env bash
# Builds build/IMquisitor.app from the Swift package.
#
#   ./scripts/make-app.sh                 # release build for this Mac's architecture
#   UNIVERSAL=1 ./scripts/make-app.sh     # arm64 + x86_64
#   SIGN_IDENTITY="My Cert" ./scripts/make-app.sh
#
# Ad-hoc signing (the default) gives a new signature on every build, so macOS may ask
# again for microphone/camera access after an update. A stable self-signed certificate
# (Keychain Access → Certificate Assistant → Create a Certificate, type "Code Signing")
# passed as SIGN_IDENTITY avoids that.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
ARCH_FLAGS=()
if [[ "${UNIVERSAL:-0}" == 1 ]]; then
    ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi

swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN_DIR="$(swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

APP="build/IMquisitor.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/IMquisitor" "$APP/Contents/MacOS/IMquisitor"
cp Support/Info.plist "$APP/Contents/Info.plist"
# Stamp the build: CI run number as the build number, plus commit and date (shown in Settings).
PLIST="$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${GITHUB_RUN_NUMBER:-0}" "$PLIST"
# A release tag (v1.2.3) sets the version shown to users.
if [[ "${GITHUB_REF_TYPE:-}" == tag && "${GITHUB_REF_NAME:-}" =~ ^v([0-9]+(\.[0-9]+)*)$ ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${BASH_REMATCH[1]}" "$PLIST"
fi
/usr/libexec/PlistBuddy -c "Add :IMQCommit string $(git rev-parse --short HEAD 2>/dev/null || echo unknown)" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :IMQBuildDate string $(date -u '+%Y-%m-%d %H:%M UTC')" "$PLIST"
# App icon: Support/AppIcon.png (1024×1024, transparent margins per Apple's icon grid)
# is converted into an .icns with all required sizes.
if [[ -f Support/AppIcon.png ]]; then
    ICONSET="build/AppIcon.iconset"
    rm -rf "$ICONSET"
    mkdir -p "$ICONSET"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" Support/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
        double=$((size * 2))
        sips -z "$double" "$double" Support/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP"
echo "Built $APP"

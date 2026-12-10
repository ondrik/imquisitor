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
if [[ -f Support/AppIcon.icns ]]; then
    cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP"
echo "Built $APP"

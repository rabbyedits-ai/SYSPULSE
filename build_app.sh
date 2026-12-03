#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="SYSPULSE"
APP_BUNDLE="${PROJECT_DIR}/${APP_NAME}.app"
DMG_PATH="${PROJECT_DIR}/${APP_NAME}-macOS.dmg"
DMG_STAGING="${PROJECT_DIR}/.build/dmg-staging"
ICONSET_DIR="${PROJECT_DIR}/Resources/AppIcon.iconset"
ICNS_PATH="${PROJECT_DIR}/Resources/AppIcon.icns"

echo "==> [1/5] Generating minimalist SYSPULSE AppIcon.icns..."
rm -rf "${ICONSET_DIR}"
swift "${PROJECT_DIR}/scripts/generate_icon.swift" "${ICONSET_DIR}"
iconutil -c icns "${ICONSET_DIR}" -o "${ICNS_PATH}"
rm -rf "${ICONSET_DIR}"

echo "==> [2/5] Selecting compatible macOS SDK..."
ACTIVE_DEV_DIR="$(xcode-select -p 2>/dev/null || echo "")"
SDK_ARGS=()
if [[ "${ACTIVE_DEV_DIR}" == "/Library/Developer/CommandLineTools" ]]; then
    # CommandLineTools 27.2 SDK references SwiftUIMacros plugin which only ships with Xcode;
    # prefer MacOSX26.5.sdk when SwiftUIMacros is unavailable in CommandLineTools.
    if [[ ! -f "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" ]] && [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
        export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
        echo "    Using SDKROOT=${SDKROOT}"
    fi
fi

echo "==> [3/5] Building ${APP_NAME} (release, arm64, zero warnings)..."
cd "${PROJECT_DIR}"
swift build -c release --arch arm64 -Xswiftc -warnings-as-errors

BIN_PATH="$(swift build -c release --arch arm64 --show-bin-path)/${APP_NAME}"
if [[ ! -x "${BIN_PATH}" ]]; then
    echo "Error: Built executable not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "==> [4/5] Assembling standalone ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${PROJECT_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
cp "${ICNS_PATH}" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
printf "APPL????" > "${APP_BUNDLE}/Contents/PkgInfo"

chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
xattr -cr "${APP_BUNDLE}"

# Ad-hoc sign bundle so macOS Gatekeeper / SMAppService behave cleanly locally
codesign --force --deep --sign - "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

echo "==> [5/5] Creating distributable ${DMG_PATH}..."
rm -rf "${DMG_STAGING}" "${DMG_PATH}"
mkdir -p "${DMG_STAGING}"
cp -R "${APP_BUNDLE}" "${DMG_STAGING}/${APP_NAME}.app"
ln -s /Applications "${DMG_STAGING}/Applications"

cat > "${DMG_STAGING}/READ ME FIRST.txt" <<'TXT'
SYSPULSE — Native macOS System Monitor & Maintenance Suite
Apple Silicon (macOS 14+) · by @rabbyedits.ai

INSTALL:
1. Drag SYSPULSE.app into the Applications folder.
2. Launch SYSPULSE from Applications (it lives cleanly in your Menu Bar).

FIRST LAUNCH (macOS Gatekeeper note):
Because SYSPULSE is distributed independently outside the Mac App Store without paid Apple Developer ID notarization, macOS may show an unverified developer prompt after downloading from the internet.

To open it cleanly:
- Option A: Open System Settings -> Privacy & Security -> scroll down and click "Open Anyway" next to SYSPULSE.
- Option B: Run once in Terminal:
  xattr -cr /Applications/SYSPULSE.app
TXT

hdiutil create \
    -volname "${APP_NAME}" \
    -srcfolder "${DMG_STAGING}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}" >/dev/null

rm -rf "${DMG_STAGING}"

echo "==> Done!"
echo "    App Bundle: ${APP_BUNDLE}"
echo "    DMG Image:  ${DMG_PATH}"
du -sh "${APP_BUNDLE}" "${DMG_PATH}"

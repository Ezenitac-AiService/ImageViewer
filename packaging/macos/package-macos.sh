#!/usr/bin/env bash
# Packages the Apple Silicon (arm64) native Swift macOS .app bundle and .dmg.
# Enforces Hardened Runtime + least-privilege App Sandbox entitlements (Constitution v4.1.0).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
VERSION="${IMAGEVIEWER_VERSION:-1.1.0-alpha.2}"
SIGN_IDENTITY="${MACOS_SIGNING_IDENTITY:--}"
BUILD_DIR="${REPO_ROOT}/dist"
APP_DIR="${BUILD_DIR}/ImageViewer.app"
DMG_PATH="${BUILD_DIR}/ImageViewer-macos-arm64.dmg"
ENTITLEMENTS="${REPO_ROOT}/packaging/macos/ImageViewer.entitlements"
PLIST_IN="${REPO_ROOT}/packaging/macos/Info.plist.in"

cd "${REPO_ROOT}"

echo "Building ImageViewerMacApp (arm64, release, Swift 6)..."
swift build -c release --arch arm64 -Xswiftc -swift-version -Xswiftc 6

BIN_PATH="$(swift build -c release --arch arm64 --show-bin-path)/ImageViewerMacApp"
RES_BUNDLE="$(swift build -c release --arch arm64 --show-bin-path)/ImageViewer_ImageViewerMacApp.bundle"

rm -rf "${APP_DIR}" "${DMG_PATH}"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources"

cp "${BIN_PATH}" "${APP_DIR}/Contents/MacOS/ImageViewerMacApp"
if [[ -d "${RES_BUNDLE}" ]]; then
  cp -R "${RES_BUNDLE}" "${APP_DIR}/Contents/Resources/"
fi
cp -R "${REPO_ROOT}/Sources/ImageViewerMacApp/Resources/ko.lproj" "${APP_DIR}/Contents/Resources/"
cp -R "${REPO_ROOT}/Sources/ImageViewerMacApp/Resources/en.lproj" "${APP_DIR}/Contents/Resources/"

sed "s/@VERSION@/${VERSION}/g" "${PLIST_IN}" > "${APP_DIR}/Contents/Info.plist"
printf 'APPL????' > "${APP_DIR}/Contents/PkgInfo"

plutil -lint "${APP_DIR}/Contents/Info.plist"
plutil -lint "${ENTITLEMENTS}"

echo "Signing with Hardened Runtime + least-privilege App Sandbox (identity: ${SIGN_IDENTITY})..."
codesign --force --deep --options runtime \
  --sign "${SIGN_IDENTITY}" \
  --entitlements "${ENTITLEMENTS}" \
  "${APP_DIR}"

codesign --verify --deep --strict --verbose=2 "${APP_DIR}"

if [[ "${SIGN_IDENTITY}" == "-" ]]; then
  echo "NOTE: Ad-hoc signed build. Security-Scoped Bookmarks do not persist across rebuilds."
fi

mkdir -p "${BUILD_DIR}"
hdiutil create -volname "ImageViewer" -srcfolder "${APP_DIR}" -ov -format UDZO "${DMG_PATH}"
echo "Packaged: ${APP_DIR} and ${DMG_PATH}"

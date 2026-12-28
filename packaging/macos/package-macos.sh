#!/usr/bin/env bash
# Packages the Apple Silicon (arm64) native Swift macOS .app bundle and .dmg.
# Enforces Hardened Runtime + least-privilege App Sandbox entitlements (Constitution v4.2.0).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
VERSION="${IMAGEVIEWER_VERSION:-2.0.0-alpha.2}"
BUNDLE_VERSIONS="$("${REPO_ROOT}/packaging/macos/bundle-version.sh" "${VERSION}")"
SIGN_IDENTITY="${MACOS_SIGNING_IDENTITY:--}"
BUILD_DIR="${REPO_ROOT}/dist"
APP_DIR="${BUILD_DIR}/ImageViewer.app"
XPC_DIR="${APP_DIR}/Contents/XPCServices/DecoderService.xpc"
READER_XPC_DIR="${APP_DIR}/Contents/XPCServices/FileReaderService.xpc"
DMG_PATH="${BUILD_DIR}/ImageViewer-macos-arm64.dmg"
ENTITLEMENTS="${REPO_ROOT}/packaging/macos/ImageViewer.entitlements"
XPC_ENTITLEMENTS="${REPO_ROOT}/packaging/macos/DecoderService.entitlements"
READER_XPC_ENTITLEMENTS="${REPO_ROOT}/packaging/macos/FileReaderService.entitlements"
PLIST_IN="${REPO_ROOT}/packaging/macos/Info.plist.in"
XPC_PLIST_IN="${REPO_ROOT}/packaging/macos/DecoderService.Info.plist.in"
READER_XPC_PLIST_IN="${REPO_ROOT}/packaging/macos/FileReaderService.Info.plist.in"

cd "${REPO_ROOT}"

echo "Building ImageViewerMacApp, ImageViewerDecoderService & ImageViewerFileReaderService (arm64, release, Swift 6)..."
swift build -c release --arch arm64 -Xswiftc -swift-version -Xswiftc 6

BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
BIN_PATH="${BIN_DIR}/ImageViewerMacApp"
XPC_BIN_PATH="${BIN_DIR}/ImageViewerDecoderService"
READER_XPC_BIN_PATH="${BIN_DIR}/ImageViewerFileReaderService"
RES_BUNDLE="${BIN_DIR}/ImageViewer_ImageViewerMacApp.bundle"

# Also what the local full run left beside its app: they name a commit and a launch that are not those of the new app.
rm -rf "${APP_DIR}" "${DMG_PATH}" "${BUILD_DIR}/ImageViewer-commit.txt" "${BUILD_DIR}/launch-verification-local.json"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources" "${XPC_DIR}/Contents/MacOS" "${READER_XPC_DIR}/Contents/MacOS"

cp "${BIN_PATH}" "${APP_DIR}/Contents/MacOS/ImageViewerMacApp"
cp "${XPC_BIN_PATH}" "${XPC_DIR}/Contents/MacOS/ImageViewerDecoderService"
cp "${READER_XPC_BIN_PATH}" "${READER_XPC_DIR}/Contents/MacOS/ImageViewerFileReaderService"
# The debug information names the folder of the build, with the name of the user account (019 T165). The names of the functions stay, so a
# crash report can still be read.
strip -S "${APP_DIR}/Contents/MacOS/ImageViewerMacApp" "${XPC_DIR}/Contents/MacOS/ImageViewerDecoderService" "${READER_XPC_DIR}/Contents/MacOS/ImageViewerFileReaderService"
if [[ -d "${RES_BUNDLE}" ]]; then
  cp -R "${RES_BUNDLE}" "${APP_DIR}/Contents/Resources/"
fi
cp -R "${REPO_ROOT}/Sources/ImageViewerMacApp/Resources/ko.lproj" "${APP_DIR}/Contents/Resources/"
cp -R "${REPO_ROOT}/Sources/ImageViewerMacApp/Resources/en.lproj" "${APP_DIR}/Contents/Resources/"
if [[ -f "${REPO_ROOT}/packaging/macos/AppIcon.icns" ]]; then
  cp "${REPO_ROOT}/packaging/macos/AppIcon.icns" "${APP_DIR}/Contents/Resources/AppIcon.icns"
fi

sed -e "s/@SHORT_VERSION@/${BUNDLE_VERSIONS% *}/" -e "s/@BUILD_VERSION@/${BUNDLE_VERSIONS#* }/" "${PLIST_IN}" > "${APP_DIR}/Contents/Info.plist"
cp "${XPC_PLIST_IN}" "${XPC_DIR}/Contents/Info.plist"
cp "${READER_XPC_PLIST_IN}" "${READER_XPC_DIR}/Contents/Info.plist"
# The About window shows this file. It is the only place in the app with the full name of the release ("릴리스 / Release").
printf '{\\rtf1\\ansi\\uc1\\qc\\fs22 \\u-17996?\\u-18004?\\u-15708? / Release %s}\n' "${VERSION}" > "${APP_DIR}/Contents/Resources/Credits.rtf"
printf 'APPL????' > "${APP_DIR}/Contents/PkgInfo"

plutil -lint "${APP_DIR}/Contents/Info.plist"
plutil -lint "${XPC_DIR}/Contents/Info.plist"
plutil -lint "${READER_XPC_DIR}/Contents/Info.plist"
plutil -lint "${ENTITLEMENTS}"
plutil -lint "${XPC_ENTITLEMENTS}"
plutil -lint "${READER_XPC_ENTITLEMENTS}"

echo "Signing inside-out with Hardened Runtime + standalone XPC sandboxes (identity: ${SIGN_IDENTITY})..."
codesign --force --options runtime \
  --sign "${SIGN_IDENTITY}" \
  --entitlements "${XPC_ENTITLEMENTS}" \
  "${XPC_DIR}"

codesign --force --options runtime \
  --sign "${SIGN_IDENTITY}" \
  --entitlements "${READER_XPC_ENTITLEMENTS}" \
  "${READER_XPC_DIR}"

codesign --force --options runtime \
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

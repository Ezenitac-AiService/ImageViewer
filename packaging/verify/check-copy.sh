#!/usr/bin/env bash
# Makes the copy of the app that a launch check starts (019 T159). It has a name and a bundle identifier of its own, always the same
# ones, so it has its own container: the start of the app empties the list of saved windows and tabs, and the app in daily use must
# keep its list. Everything else is the same, the entitlements too, and the app itself is not changed.
set -euo pipefail

APP_PATH="${1:?Usage: check-copy.sh <ImageViewer.app> <new copy.app>}"
COPY_PATH="${2:?Usage: check-copy.sh <ImageViewer.app> <new copy.app>}"
PLIST="${COPY_PATH}/Contents/Info.plist"

[[ ! -e "${COPY_PATH}" ]] || { echo "FAIL: ${COPY_PATH} exists already" >&2; exit 1; }
# A new signature would hide that the app has a broken one.
codesign --verify --deep --strict "${APP_PATH}"

RIGHTS="$(mktemp)"
trap 'rm -f "${RIGHTS}"' EXIT
codesign -d --entitlements - --xml "${APP_PATH}" > "${RIGHTS}" 2>/dev/null
[[ -s "${RIGHTS}" ]] || { echo "FAIL: ${APP_PATH} has no entitlements" >&2; exit 1; }
IDENTIFIER="$(plutil -extract CFBundleIdentifier raw -o - "${APP_PATH}/Contents/Info.plist")"

cp -R "${APP_PATH}" "${COPY_PATH}"
plutil -replace CFBundleIdentifier -string "${IDENTIFIER}.check" "${PLIST}"
plutil -replace CFBundleName -string "ImageViewer Check" "${PLIST}"
codesign --force --options runtime --sign "${MACOS_SIGNING_IDENTITY:--}" --entitlements "${RIGHTS}" "${COPY_PATH}"
codesign --verify --deep --strict "${COPY_PATH}"
echo "Made ${COPY_PATH} (${IDENTIFIER}.check)"

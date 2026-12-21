#!/usr/bin/env bash
# Asserts arm64-only architecture, LSMinimumSystemVersion=15.0, strict codesign,
# and least-privilege App Sandbox entitlements (Constitution v4.1.0).
set -euo pipefail

APP_PATH="${1:?Usage: assert-macos-bundle.sh <path-to-ImageViewer.app>}"
BIN_PATH="${APP_PATH}/Contents/MacOS/ImageViewerMacApp"
PLIST_PATH="${APP_PATH}/Contents/Info.plist"

[[ -x "${BIN_PATH}" ]] || { echo "FAIL: missing executable ${BIN_PATH}" >&2; exit 1; }
[[ -f "${PLIST_PATH}" ]] || { echo "FAIL: missing Info.plist ${PLIST_PATH}" >&2; exit 1; }

ARCHS="$(lipo -archs "${BIN_PATH}")"
if [[ "${ARCHS}" != "arm64" ]]; then
  echo "FAIL: expected arm64-only binary, got '${ARCHS}'" >&2
  exit 1
fi

MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "${PLIST_PATH}")"
if [[ "${MIN_OS}" != "15.0" ]]; then
  echo "FAIL: expected LSMinimumSystemVersion 15.0, got '${MIN_OS}'" >&2
  exit 1
fi

codesign --verify --deep --strict "${APP_PATH}"

# Verify zero non-system dynamic library links (e.g. Homebrew /opt/homebrew).
NON_SYSTEM_DYLIBS="$(otool -L "${BIN_PATH}" | tail -n +2 | awk '{print $1}' | grep -vE '^(/System/Library/|/usr/lib/|@rpath/|@executable_path/)' || true)"
if [[ -n "${NON_SYSTEM_DYLIBS}" ]]; then
  echo "FAIL: non-system dynamic libraries linked:" >&2
  echo "${NON_SYSTEM_DYLIBS}" >&2
  exit 1
fi

ENTS="$(codesign -d --entitlements :- "${APP_PATH}" 2>/dev/null)"

for required in \
  "com.apple.security.app-sandbox" \
  "com.apple.security.files.user-selected.read-only" \
  "com.apple.security.files.bookmarks.app-scope"; do
  if ! grep -q "${required}" <<< "${ENTS}"; then
    echo "FAIL: missing required entitlement ${required}" >&2
    exit 1
  fi
done

for forbidden in \
  "com.apple.security.files.user-selected.read-write" \
  "com.apple.security.network.client" \
  "com.apple.security.network.server" \
  "com.apple.security.cs.disable-library-validation" \
  "com.apple.security.cs.allow-jit"; do
  if grep -q "${forbidden}" <<< "${ENTS}"; then
    echo "FAIL: forbidden entitlement present: ${forbidden}" >&2
    exit 1
  fi
done

echo "OK: bundle verified (arm64, macOS 15.0+, least-privilege App Sandbox)."

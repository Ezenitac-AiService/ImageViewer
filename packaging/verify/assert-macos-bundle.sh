#!/usr/bin/env bash
# Asserts arm64-only architecture, LSMinimumSystemVersion=27.3, strict codesign,
# and least-privilege App Sandbox entitlements (Constitution v7.0.0, macOS 27.3+ baseline).
set -euo pipefail
# It could let grep pass over the files that it has to read.
unset GREP_OPTIONS

EXPECTED_MIN_OS="27.3"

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
if [[ "${MIN_OS}" != "${EXPECTED_MIN_OS}" ]]; then
  echo "FAIL: expected LSMinimumSystemVersion ${EXPECTED_MIN_OS}, got '${MIN_OS}'" >&2
  exit 1
fi

# Apple allows only numbers and periods here. The full name of the release is in the About window.
for key in CFBundleShortVersionString CFBundleVersion; do
  VALUE="$(/usr/libexec/PlistBuddy -c "Print :${key}" "${PLIST_PATH}")"
  if [[ ! "${VALUE}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "FAIL: ${key} must be three numbers, got '${VALUE}'" >&2
    exit 1
  fi
done
[[ -s "${APP_PATH}/Contents/Resources/Credits.rtf" ]] || { echo "FAIL: missing Credits.rtf with the name of the release" >&2; exit 1; }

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
  "com.apple.security.files.user-selected.read-write" \
  "com.apple.security.files.bookmarks.app-scope"; do
  if ! grep -q "${required}" <<< "${ENTS}"; then
    echo "FAIL: missing required entitlement ${required}" >&2
    exit 1
  fi
done

for forbidden in \
  "com.apple.security.files.user-selected.read-only" \
  "com.apple.security.network.client" \
  "com.apple.security.network.server" \
  "com.apple.security.cs.disable-library-validation" \
  "com.apple.security.cs.allow-jit"; do
  if grep -q "${forbidden}" <<< "${ENTS}"; then
    echo "FAIL: forbidden entitlement present: ${forbidden}" >&2
    exit 1
  fi
done

# Verify embedded standalone-sandboxed XPC decoder helper (`009-xpc-decoder-isolation`, Constitution v4.2.0).
XPC_PATH="${APP_PATH}/Contents/XPCServices/DecoderService.xpc"
XPC_BIN="${XPC_PATH}/Contents/MacOS/ImageViewerDecoderService"
XPC_PLIST="${XPC_PATH}/Contents/Info.plist"

[[ -x "${XPC_BIN}" ]] || { echo "FAIL: missing XPC helper executable ${XPC_BIN}" >&2; exit 1; }
[[ -f "${XPC_PLIST}" ]] || { echo "FAIL: missing XPC helper Info.plist ${XPC_PLIST}" >&2; exit 1; }

XPC_ARCHS="$(lipo -archs "${XPC_BIN}")"
if [[ "${XPC_ARCHS}" != "arm64" ]]; then
  echo "FAIL: expected arm64-only XPC helper, got '${XPC_ARCHS}'" >&2
  exit 1
fi

XPC_MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "${XPC_PLIST}")"
if [[ "${XPC_MIN_OS}" != "${EXPECTED_MIN_OS}" ]]; then
  echo "FAIL: expected XPC LSMinimumSystemVersion ${EXPECTED_MIN_OS}, got '${XPC_MIN_OS}'" >&2
  exit 1
fi

XPC_NON_SYSTEM_DYLIBS="$(otool -L "${XPC_BIN}" | tail -n +2 | awk '{print $1}' | grep -vE '^(/System/Library/|/usr/lib/|@rpath/|@executable_path/)' || true)"
if [[ -n "${XPC_NON_SYSTEM_DYLIBS}" ]]; then
  echo "FAIL: non-system dynamic libraries linked in XPC helper:" >&2
  echo "${XPC_NON_SYSTEM_DYLIBS}" >&2
  exit 1
fi

XPC_ENTS="$(codesign -d --entitlements :- "${XPC_PATH}" 2>/dev/null)"
if ! grep -q "com.apple.security.app-sandbox" <<< "${XPC_ENTS}"; then
  echo "FAIL: XPC helper missing required com.apple.security.app-sandbox entitlement" >&2
  exit 1
fi

for xpc_forbidden in \
  "com.apple.security.inherit" \
  "com.apple.security.files.user-selected.read-only" \
  "com.apple.security.files.user-selected.read-write" \
  "com.apple.security.files.bookmarks.app-scope" \
  "com.apple.security.network.client" \
  "com.apple.security.network.server" \
  "com.apple.security.cs.disable-library-validation" \
  "com.apple.security.cs.allow-jit"; do
  if grep -q "${xpc_forbidden}" <<< "${XPC_ENTS}"; then
    echo "FAIL: forbidden entitlement present on XPC helper: ${xpc_forbidden}" >&2
    exit 1
  fi
done

# Verify embedded standalone-sandboxed FileReaderService XPC helper (027 R3, T060).
READER_PATH="${APP_PATH}/Contents/XPCServices/FileReaderService.xpc"
READER_BIN="${READER_PATH}/Contents/MacOS/ImageViewerFileReaderService"
READER_PLIST="${READER_PATH}/Contents/Info.plist"

[[ -x "${READER_BIN}" ]] || { echo "FAIL: missing FileReaderService executable ${READER_BIN}" >&2; exit 1; }
[[ -f "${READER_PLIST}" ]] || { echo "FAIL: missing FileReaderService Info.plist ${READER_PLIST}" >&2; exit 1; }

READER_ARCHS="$(lipo -archs "${READER_BIN}")"
if [[ "${READER_ARCHS}" != "arm64" ]]; then
  echo "FAIL: expected arm64-only FileReaderService, got '${READER_ARCHS}'" >&2
  exit 1
fi

READER_MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "${READER_PLIST}")"
if [[ "${READER_MIN_OS}" != "${EXPECTED_MIN_OS}" ]]; then
  echo "FAIL: expected FileReaderService LSMinimumSystemVersion ${EXPECTED_MIN_OS}, got '${READER_MIN_OS}'" >&2
  exit 1
fi

READER_NON_SYSTEM_DYLIBS="$(otool -L "${READER_BIN}" | tail -n +2 | awk '{print $1}' | grep -vE '^(/System/Library/|/usr/lib/|@rpath/|@executable_path/)' || true)"
if [[ -n "${READER_NON_SYSTEM_DYLIBS}" ]]; then
  echo "FAIL: non-system dynamic libraries linked in FileReaderService:" >&2
  echo "${READER_NON_SYSTEM_DYLIBS}" >&2
  exit 1
fi

READER_ENTS="$(codesign -d --entitlements :- "${READER_PATH}" 2>/dev/null)"
if ! grep -q "com.apple.security.app-sandbox" <<< "${READER_ENTS}"; then
  echo "FAIL: FileReaderService missing required com.apple.security.app-sandbox entitlement" >&2
  exit 1
fi

for reader_forbidden in \
  "com.apple.security.inherit" \
  "com.apple.security.files.user-selected.read-only" \
  "com.apple.security.files.user-selected.read-write" \
  "com.apple.security.files.bookmarks.app-scope" \
  "com.apple.security.network.client" \
  "com.apple.security.network.server" \
  "com.apple.security.cs.disable-library-validation" \
  "com.apple.security.cs.allow-jit"; do
  if grep -q "${reader_forbidden}" <<< "${READER_ENTS}"; then
    echo "FAIL: forbidden entitlement present on FileReaderService: ${reader_forbidden}" >&2
    exit 1
  fi
done

# No file names a folder of the Mac that built the app, because the name of the user account is one of them (019 T165).
APP_ABS="$(cd "${APP_PATH}" && pwd -P)"
LOCAL_PATHS=("/Users/" "/var/folders/" "/private/tmp/")
[[ "${#HOME}" -lt 2 ]] || LOCAL_PATHS+=("${HOME}")
[[ "$(basename "$(dirname "${APP_ABS}")")" != "dist" ]] || LOCAL_PATHS+=("$(dirname "$(dirname "${APP_ABS}")")")
PATTERNS=()
for local_path in "${LOCAL_PATHS[@]}"; do PATTERNS+=(-e "${local_path}"); done
FOUND=0
WITH_PATHS="$(cd "${APP_ABS}" && LC_ALL=C grep -rlaF "${PATTERNS[@]}" .)" || FOUND=$?
if [[ "${FOUND}" -ne 1 ]]; then
  echo "FAIL: these files name a folder of the Mac that built the app, or cannot be read:" >&2
  echo "${WITH_PATHS}" >&2
  exit 1
fi

echo "OK: bundle verified (arm64, macOS 27.3+, least-privilege App Sandbox + standalone XPC helper)."

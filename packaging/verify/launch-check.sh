#!/usr/bin/env bash
# TCC-free Launch Services E2E check (`open -a`) + CGWindowListCopyWindowInfo probe.
set -euo pipefail

APP_PATH="${1:?Usage: launch-check.sh <ImageViewer.app> <fixture> <output-json>}"
FIXTURE_PATH="${2:?Usage: launch-check.sh <ImageViewer.app> <fixture> <output-json>}"
OUT_JSON="${3:?Usage: launch-check.sh <ImageViewer.app> <fixture> <output-json>}"

# macOS Launch Services `open -a` requires absolute paths for non-installed bundles.
APP_ABS="$(cd "$(dirname "${APP_PATH}")" && pwd -P)/$(basename "${APP_PATH}")"
FIXTURE_ABS="$(cd "$(dirname "${FIXTURE_PATH}")" && pwd)/$(basename "${FIXTURE_PATH}")"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROBE_SWIFT="${SCRIPT_DIR}/window-probe.swift"

OS_VERSION="$(sw_vers -productVersion)"
MAC_MODEL="$(sysctl -n hw.model 2>/dev/null || echo unknown)"
ARCH="$(uname -m)"
SIGN_INFO="$(codesign -dvvv "${APP_ABS}" 2>&1 || true)"
SIGN_MODE="ad-hoc"
if grep -q "Developer ID Application" <<< "${SIGN_INFO}"; then
  SIGN_MODE="developer-id"
fi

if [[ "${APP_ABS}" == *$'\n'* ]]; then
  echo "FAIL: the path of the app has a line break" >&2
  exit 2
fi

APP_PID=""
STARTED=""
PROGRAM="${APP_ABS}/Contents/MacOS/ImageViewerMacApp"
# Only one whose command begins with this path. Another can have the path among its arguments.
programs() {
  local pid command
  # In the locale C, `ps` would write a path that is not ASCII in another way.
  env LC_ALL=en_US.UTF-8 ps -axww -o pid=,command= | while read -r pid command; do
    [[ "${command}" != "${PROGRAM}" && "${command}" != "${PROGRAM} "* ]] || echo "${pid}"
  done
}
# One that runs already belongs to somebody else.
BEFORE="$(programs)"
new_program() { programs | grep -vxF -e "${BEFORE:-none}" | tail -n 1 || true; }

# The app is no child of this script, so whoever stops the script does not stop the app. It can also appear a moment after `open`.
leave() {
  for _ in 1 2 3 4; do
    [[ -n "${STARTED}" && -z "${APP_PID}" ]] || break
    APP_PID="$(new_program)"
    [[ -n "${APP_PID}" ]] || sleep 0.5
  done
  [[ -z "${APP_PID}" ]] || kill -TERM "${APP_PID}" 2>/dev/null || true
}
trap leave EXIT
trap 'exit 1' HUP INT TERM

STARTED="true"
open -n -a "${APP_ABS}" "${FIXTURE_ABS}" || true

for _ in $(seq 1 15); do
  APP_PID="$(new_program)"
  if [[ -n "${APP_PID}" ]]; then
    break
  fi
  sleep 1
done

if [[ -z "${APP_PID}" ]]; then
  echo "FAIL: ImageViewerMacApp did not start via Launch Services" >&2
  ps aux | grep -i ImageViewer >&2 || true
  ls -t "${HOME}/Library/Logs/DiagnosticReports/"*ImageViewer* 2>/dev/null | head -n 3 >&2 || true
  exit 1
fi

WINDOW_OK="false"
for _ in $(seq 1 15); do
  PROBE_OUT="$(swift "${PROBE_SWIFT}" "${APP_PID}" 2>&1 || true)"
  if [[ "${PROBE_OUT}" == *"onscreen="* && "${PROBE_OUT}" != *"onscreen=0"* ]]; then
    WINDOW_OK="true"
    break
  fi
  sleep 1
done

kill -TERM "${APP_PID}" 2>/dev/null || true
APP_PID=""
STARTED=""
sleep 1

cat > "${OUT_JSON}" <<EOF
{
  "os_version": "${OS_VERSION}",
  "mac_model": "${MAC_MODEL}",
  "arch": "${ARCH}",
  "signing_mode": "${SIGN_MODE}",
  "launch_method": "launch_services_open_a",
  "window_onscreen": ${WINDOW_OK},
  "bookmark_persists_across_updates": $( [[ "${SIGN_MODE}" == "developer-id" ]] && echo "true" || echo "false" ),
  "status": "$( [[ "${WINDOW_OK}" == "true" ]] && echo "pass" || echo "fail" )"
}
EOF

cat "${OUT_JSON}"
[[ "${WINDOW_OK}" == "true" ]]

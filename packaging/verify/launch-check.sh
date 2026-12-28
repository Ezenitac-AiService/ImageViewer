#!/usr/bin/env bash
# Starts the app with a picture, as the user does (`open -a`), and proves three things without a permission of macOS (019 T164): a window
# is on screen, a picture was drawn, and the app quits cleanly. The record says `pass` only when all three are true.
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
  [[ -n "${APP_PID}" ]] || return 0
  kill -TERM "${APP_PID}" 2>/dev/null || return 0
  # One that does not even follow the signal may not stay.
  for _ in 1 2 3 4 5 6; do
    kill -0 "${APP_PID}" 2>/dev/null || return 0
    sleep 0.5
  done
  kill -KILL "${APP_PID}" 2>/dev/null || true
}
# Of the app and of its helper. Only the names.
reports() { (cd "${HOME}/Library/Logs/DiagnosticReports" 2>/dev/null && ls | grep -E '^ImageViewer(MacApp|DecoderService|FileReaderService)' || true) }
REPORTS_BEFORE="$(reports)"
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

WINDOW_OK="false"
PICTURE_OK="false"
END_OK="false"
record() {
  local status="fail"
  [[ "${WINDOW_OK} ${PICTURE_OK} ${END_OK}" != "true true true" ]] || status="pass"
  cat > "${OUT_JSON}" <<EOF
{
  "os_version": "${OS_VERSION}",
  "mac_model": "${MAC_MODEL}",
  "arch": "${ARCH}",
  "signing_mode": "${SIGN_MODE}",
  "launch_method": "launch_services_open_a",
  "window_onscreen": ${WINDOW_OK},
  "picture_shown": ${PICTURE_OK},
  "clean_end": ${END_OK},
  "bookmark_persists_across_updates": $( [[ "${SIGN_MODE}" == "developer-id" ]] && echo "true" || echo "false" ),
  "status": "${status}"
}
EOF
  cat "${OUT_JSON}"
  [[ "${status}" == "pass" ]]
}

if [[ -z "${APP_PID}" ]]; then
  echo "FAIL: ImageViewerMacApp did not start via Launch Services" >&2
  record || true
  exit 1
fi

for _ in $(seq 1 15); do
  if swift "${PROBE_SWIFT}" "${APP_PID}" >/dev/null 2>&1; then
    WINDOW_OK="true"
    break
  fi
  sleep 1
done
[[ "${WINDOW_OK}" == "true" ]] || echo "FAIL: no window of the app is on screen" >&2

# The app writes one entry into the log of the system after the GPU has drawn the first
# picture of what macOS asked it to open, not of a window that was restored (FirstPictureLog.swift). `log` alone is
# a command of zsh. Only an administrator can read the log.
ENTRY="processID == ${APP_PID} AND subsystem == \"com.ezenitac.imageviewer\" AND category == \"launch\" AND eventMessage == \"first picture drawn\""
LOG_OUT=""
for _ in $(seq 1 10); do
  LOG_OUT="$(/usr/bin/log show --style compact --last 3m --predicate "${ENTRY}" 2>&1 || true)"
  if grep -q "com.ezenitac.imageviewer:launch.*first picture drawn" <<< "${LOG_OUT}"; then
    PICTURE_OK="true"
    break
  fi
  sleep 1
done
if [[ "${PICTURE_OK}" != "true" ]]; then
  echo "FAIL: the log of the system has no entry about a picture. Only an administrator can read this log; it said:" >&2
  tail -n 2 <<< "${LOG_OUT}" >&2
fi

# As ⌘Q does it, so that the app can end its work and save its windows. A signal would prove nothing about that.
if ! kill -0 "${APP_PID}" 2>/dev/null; then
  echo "FAIL: the app ended by itself" >&2
elif ! swift "${PROBE_SWIFT}" "${APP_PID}" end; then
  echo "FAIL: macOS did not ask the app to quit" >&2
else
  for _ in $(seq 1 30); do
    if ! kill -0 "${APP_PID}" 2>/dev/null; then
      END_OK="true"
      break
    fi
    sleep 0.5
  done
  [[ "${END_OK}" == "true" ]] || echo "FAIL: the app did not quit within 15 s" >&2
fi
if [[ "${END_OK}" == "true" ]]; then
  APP_PID=""
  STARTED=""
  # macOS writes the report of a crash a moment later, within 0.6 s in three trials with a small program.
  sleep 3
fi
NEW_REPORTS="$(reports | grep -vxF -e "${REPORTS_BEFORE:-none}" || true)"
if [[ -n "${NEW_REPORTS}" ]]; then
  END_OK="false"
  echo "FAIL: there is a new crash report:" >&2
  echo "${NEW_REPORTS}" >&2
fi

record

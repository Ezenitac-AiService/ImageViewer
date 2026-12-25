#!/usr/bin/env bash
# Prints "<CFBundleShortVersionString> <CFBundleVersion>" for a release name such as 2.0.0-alpha.1.
# Apple allows only numbers and periods in both keys:
# https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleshortversionstring
# https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleversion
# The third number of the build is <patch> * 1000 + the stage (alpha 100, beta 200, rc 300, final 400) + its
# number, so that every release has a higher build than the one before: alpha.1 is 2.0.101, 2.0.0 is 2.0.400.
set -euo pipefail

RELEASE="${1:-}"
NUMBER='(0|[1-9][0-9]{0,3})'
if [[ ! "${RELEASE}" =~ ^${NUMBER}\.${NUMBER}\.${NUMBER}(-(alpha|beta|rc)\.([1-9][0-9]?))?$ ]]; then
  echo "FAIL: '${RELEASE}' is not X.Y.Z or X.Y.Z-(alpha|beta|rc).N with N from 1 to 99" >&2
  exit 1
fi

MAJOR="${BASH_REMATCH[1]}"
MINOR="${BASH_REMATCH[2]}"
PATCH="${BASH_REMATCH[3]}"
case "${BASH_REMATCH[5]}" in
  alpha) STAGE=100 ;;
  beta) STAGE=200 ;;
  rc) STAGE=300 ;;
  *) STAGE=400 ;;
esac
echo "${MAJOR}.${MINOR}.${PATCH} ${MAJOR}.${MINOR}.$((PATCH * 1000 + STAGE + ${BASH_REMATCH[6]:-0}))"

#!/usr/bin/env bash
# Wait until a job is waiting for approval, or the run ends first. Read-only.
#   wait-for-approval.sh RUN_ID JOB_NAME
set -euo pipefail
[ $# -eq 2 ] || { echo "usage: wait-for-approval.sh RUN_ID JOB_NAME" >&2; exit 2; }

while true; do
  state=$(gh run view "$1" --json status,jobs --jq \
    '.status + " " + (([.jobs[] | select(.name == "'"$2"'") | .status] | first) // "pending")')
  case "$state" in
    *" waiting") echo "WAITING"; exit 0 ;;
    "completed "*) echo "ENDED"; exit 1 ;;
  esac
  sleep 15
done

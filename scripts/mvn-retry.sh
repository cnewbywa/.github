#!/usr/bin/env bash
# Runs a Maven command again after a failed download, and only then: a compile or test failure fails
# at once. Maven Central answers 429 now and then, mostly when many builds start together, so the
# waits grow and differ from build to build. From the second try on, Maven itself (mvn, mvnw) is told
# to retry what it has noted as failed (-U); any other command, such as task, is run as it was.
set -uo pipefail
log=$(mktemp)
update=()
for attempt in 1 2 3 4 5 6; do
  "$@" ${update[@]+"${update[@]}"} 2>&1 | tee "$log"
  status=${PIPESTATUS[0]}
  if [[ $status -eq 0 ]]; then
    exit 0
  fi
  # Only the errors that ended the build count, not a warning about a mirror that was tried first.
  grep -qE '^\[ERROR\].*(Could not transfer|status code: (429|5[0-9][0-9])|Too Many Requests|Connection (reset|timed out)|Read timed out|Premature end of Content-Length|UnknownHostException)|^curl: Failed to fetch' "$log" || exit "$status"
  if [[ $attempt -lt 6 ]]; then
    delay=$((attempt * 30 + RANDOM % 30))
    echo "mvn-retry: a download failed (attempt $attempt of 6); trying again in ${delay}s" >&2
    sleep "$delay"
    case "$(basename "$1")" in mvn | mvnw) update=(-U) ;; esac
  fi
done
exit "$status"

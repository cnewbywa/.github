#!/usr/bin/env bash
# Runs a command again after a failed Maven download, and only then: a compile or test failure fails
# at once, and so does a download that cannot work (401, 403, 404). Maven Central answers 429 now and
# then, mostly when many builds start together, so the waits grow and differ from build to build.
# From the second try on, Maven is told (MAVEN_ARGS=-U) to retry what it has noted as failed.
# The image Dockerfiles carry a copy of this script (they cannot reach this folder); the test in
# test-mvn-retry.sh fails when a copy differs, so change all three together.
set -uo pipefail
log=$(mktemp)
trap 'rm -f "$log"' EXIT
for attempt in 1 2 3 4 5 6; do
  "$@" 2>&1 | tee "$log"
  status=${PIPESTATUS[0]}
  if [[ $status -eq 0 ]]; then
    exit 0
  fi
  # Only the errors that ended the build count (not a warning about a mirror that was tried first),
  # and of a failed transfer only one that may work the next time: not a 4xx other than 408 and 429.
  # The wrapper's message has no status code, so a wrong distributionUrl is tried too, in vain.
  grep -E '\[ERROR\].*Could not transfer|(curl|wget): Failed to fetch' "$log" |
    grep -vE 'status code: 4(0[0-79]|1[0-9]|2[0-8]|[3-9][0-9])' >/dev/null || exit "$status"
  if [[ $attempt -lt 6 ]]; then
    delay=$((attempt * 30 + RANDOM % 30))
    echo "mvn-retry: a download failed (attempt $attempt of 6); trying again in ${delay}s" >&2
    sleep "$delay"
    [[ ${MAVEN_ARGS:-} == *-U* ]] || export MAVEN_ARGS="-U ${MAVEN_ARGS:-}"
  fi
done
exit "$status"

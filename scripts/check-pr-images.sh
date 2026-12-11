#!/usr/bin/env bash
# Checks that the stack of the system-tests workflow uses the images built for the pull request.
# usage: check-pr-images.sh <implementation> <deploy dir> <images file>
# A tag that Compose does not read would leave the published image in the stack, and the job would
# pass without testing the pull request. An image the stack has no service for (a new service) is
# not started, and that is fine, as long as something of the pull request is in the stack.
set -euo pipefail

impl=${1:?usage: check-pr-images.sh <implementation> <deploy dir> <images file>}
deploy=${2:?}
images_file=${3:?}

[[ $impl =~ ^[a-z][a-z0-9-]*$ ]] || { echo "not an implementation name: $impl" >&2; exit 1; }
stack=$(COMPOSE_PROFILES='*' docker compose -f "$deploy/$impl/compose.yml" config --images)
found=0
while read -r image; do
  used=$(grep -F "${image%:*}:" <<<"$stack" || true)
  [[ -n $used ]] || continue
  if [[ $used != "$image" ]]; then
    echo "the stack uses $used, not $image" >&2
    exit 1
  fi
  found=$((found + 1))
done <"$images_file"
[[ $found -gt 0 ]] || { echo "the stack has none of the pull request's images" >&2; exit 1; }

#!/usr/bin/env bash
# Starts a service image and requires it to be non-root, healthy and answering.
# usage: smoke-image.sh <image> <http path on port 8080>
set -euo pipefail

image=$1 path=$2
user=$(docker image inspect "$image" --format '{{.Config.User}}')
[[ -n $user && $user != 0 && $user != root && $user != 0:* ]] ||
  { echo "$image would run as root (User='$user')" >&2; exit 1; }

id=$(docker run -d -p 127.0.0.1::8080 "$image")
trap 'docker stop "$id" >/dev/null' EXIT

fail() { echo "$image: $1" >&2; docker logs "$id" >&2; exit 1; }
# Plain HTTP on purpose: a throwaway container, reached over the loopback interface only.
url="http://$(docker port "$id" 8080)$path" # NOSONAR
curl -fsS --retry 30 --retry-delay 1 --retry-all-errors -m 3 -o /dev/null "$url" || fail "no answer from $path"

for _ in $(seq 1 60); do
  health=$(docker inspect "$id" --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}')
  case $health in
    healthy) echo "$image: user $user, healthy, $path answers"; exit 0 ;;
    none) fail "image has no health check" ;;
    unhealthy) fail "unhealthy" ;;
  esac
  sleep 1
done
fail "not healthy within 60 s"

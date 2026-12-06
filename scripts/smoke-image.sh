#!/usr/bin/env bash
# Starts a service image and requires it to be non-root, healthy and answering.
# usage: smoke-image.sh <image> <http path on port 8080> [env file]
# With an env file (a service's smoke.env) the image starts next to a throwaway PostgreSQL 18.7 that
# answers to the host name "smoke-postgres" (user postgres, password smoke, database postgres).
set -euo pipefail

image=$1 path=$2 env_file=${3:-}
user=$(docker image inspect "$image" --format '{{.Config.User}}')
[[ -n $user && $user != 0 && $user != root && $user != 0:* ]] ||
  { echo "$image would run as root (User='$user')" >&2; exit 1; }

run_args=(-p 127.0.0.1::8080)
postgres=""
network=""
id=""
# shellcheck disable=SC2329 # called through the EXIT trap
cleanup() {
  [[ -z $id ]] || docker stop "$id" >/dev/null || true
  [[ -z $postgres ]] || docker stop "$postgres" >/dev/null || true
  [[ -z $network ]] || docker network rm "$network" >/dev/null || true
}
trap cleanup EXIT

if [[ -n $env_file ]]; then
  network="smoke-$$-$RANDOM"
  docker network create "$network" >/dev/null
  postgres=$(docker run -d --rm --network "$network" --network-alias smoke-postgres -e POSTGRES_PASSWORD=smoke postgres:18.7)
  # Over TCP: the first-start init server listens on the unix socket only.
  for _ in $(seq 1 30); do
    docker exec "$postgres" pg_isready -h 127.0.0.1 -U postgres -q && break
    sleep 1
  done
  docker exec "$postgres" pg_isready -h 127.0.0.1 -U postgres -q || { echo "the smoke database did not start" >&2; exit 1; }
  run_args+=(--network "$network" --env-file "$env_file")
fi

id=$(docker run -d "${run_args[@]}" "$image")

fail() { echo "$image: $1" >&2; docker logs "$id" >&2; exit 1; }
# Plain HTTP on purpose: a throwaway container, reached over the loopback interface only.
curl -fsS --retry 30 --retry-delay 1 --retry-all-errors -m 3 -o /dev/null "http://$(docker port "$id" 8080)$path" || fail "no answer from $path" # NOSONAR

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

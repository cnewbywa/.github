#!/usr/bin/env bash
# Builds the images of a pull request for the system-tests workflow, tagged pr-check.
# usage: build-pr-images.sh <services|frontend> <implementation> <app dir> <env file> <images file>
# Appends to the env file the tag variables that the stack's Compose file reads (<SERVICE>_TAG,
# FRONTEND_TAG), and to the images file the names of the images built.
set -euo pipefail

build=${1:?usage: build-pr-images.sh <services|frontend> <implementation> <app dir> <env file> <images file>}
impl=${2:?}
app=${3:?}
env_file=${4:?}
images_file=${5:?}
docker_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../docker" && pwd)"
name='^[a-z][a-z0-9-]*$'

[[ $impl =~ $name ]] || { echo "not an implementation name: $impl" >&2; exit 1; }

case "$build" in
  services)
    shopt -s nullglob
    dirs=("$app"/services/*/)
    [[ ${#dirs[@]} -gt 0 ]] || { echo "no services in $app/services" >&2; exit 1; }
    for dir in "${dirs[@]}"; do
      service=$(basename "$dir")
      [[ $service =~ $name ]] || { echo "not a service name: $service" >&2; exit 1; }
      image="ghcr.io/cnewbywa/$impl/$service:pr-check"
      docker build -f "$docker_dir/java-jvm.Dockerfile" --build-arg "SERVICE=$service" -t "$image" "$app"
      echo "$(echo "$service" | tr 'a-z-' 'A-Z_')_TAG=pr-check" >>"$env_file"
      echo "$image" >>"$images_file"
    done
    ;;
  frontend)
    image="ghcr.io/cnewbywa/frontend:pr-check"
    docker build -f "$docker_dir/nginx.Dockerfile" -t "$image" "$app"
    echo "FRONTEND_TAG=pr-check" >>"$env_file"
    echo "$image" >>"$images_file"
    ;;
  *)
    echo "unknown build: $build" >&2
    exit 1
    ;;
esac

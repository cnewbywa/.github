#!/usr/bin/env bash
# Tests the scripts that build and check the images of a pull request, with a Docker that only
# writes down what it is asked to do.
set -euo pipefail

cd "$(dirname "$0")/.."
root=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failures=0

check() { # <what> <expected> <got>
  if [[ $3 == "$2" ]]; then
    echo "ok   $1"
  else
    echo "FAIL $1: expected '$2', got '$3'"
    failures=$((failures + 1))
  fi
}

mkdir "$tmp/bin"
cat >"$tmp/bin/docker" <<'F'
#!/usr/bin/env bash
if [[ $1 == build ]]; then
  echo "$*" >>"$FAKE_LOG"
else
  printf '%s\n' "$FAKE_CONFIG"
fi
F
chmod +x "$tmp/bin/docker"
export PATH="$tmp/bin:$PATH" FAKE_LOG="$tmp/log"

# status <command...>: the exit status
status() {
  local code=0
  "$@" >/dev/null 2>&1 || code=$?
  echo "$code"
}
build() {
  : >"$FAKE_LOG"
  : >"$tmp/env"
  : >"$tmp/images"
  status "$root/scripts/build-pr-images.sh" "$1" "${2:-micronaut}" "${3:-$tmp/app}" "$tmp/env" "$tmp/images"
}

mkdir -p "$tmp/app/services/account-service" "$tmp/app/services/bff-service"
check "services are built" 0 "$(build services)"
check "each service gets its tag variable" "ACCOUNT_SERVICE_TAG=pr-check BFF_SERVICE_TAG=pr-check" "$(paste -sd' ' "$tmp/env")"
check "and an image name" "ghcr.io/cnewbywa/micronaut/account-service:pr-check ghcr.io/cnewbywa/micronaut/bff-service:pr-check" "$(paste -sd' ' "$tmp/images")"
check "as JVM images of the service" 2 "$(grep -c "java-jvm.Dockerfile --build-arg SERVICE=.*-service -t ghcr.io/cnewbywa/micronaut/" "$FAKE_LOG")"

check "the frontend is built" 0 "$(build frontend)"
check "with its tag variable" "FRONTEND_TAG=pr-check" "$(cat "$tmp/env")"
check "from the nginx template" 1 "$(grep -c 'nginx.Dockerfile' "$FAKE_LOG")"

check "an unknown build fails" 1 "$(build desktop)"
check "a repository without services fails" 1 "$(build services micronaut "$tmp/none")"
mkdir "$tmp/empty"
mkdir "$tmp/empty/services"
check "an empty services folder fails" 1 "$(build services micronaut "$tmp/empty")"
mkdir -p "$tmp/odd/services/Bad_Name"
check "a service with an odd name fails" 1 "$(build services micronaut "$tmp/odd")"
check "an odd implementation fails" 1 "$(build services ../app)"

# The stack's images, as Compose prints them for the tags in the environment.
stack() { # <config> <images...>
  export FAKE_CONFIG=$1
  shift
  printf '%s\n' "$@" >"$tmp/images"
  status "$root/scripts/check-pr-images.sh" micronaut "$tmp/deploy" "$tmp/images"
}
pr="ghcr.io/cnewbywa/micronaut/bff-service:pr-check"
published="ghcr.io/cnewbywa/micronaut/bff-service:latest-native"
other="ghcr.io/cnewbywa/frontend:latest-nginx"
check "the stack uses the image of the pull request" 0 "$(stack "$pr
$other" "$pr")"
check "the stack still has the published image" 1 "$(stack "$published
$other" "$pr")"
check "a new service the stack does not know is fine next to one it does" 0 "$(stack "$pr
$other" "$pr" ghcr.io/cnewbywa/micronaut/new-service:pr-check)"
check "no image of the pull request in the stack at all fails" 1 "$(stack "$published
$other" ghcr.io/cnewbywa/micronaut/new-service:pr-check)"
check "an odd implementation fails the check too" 1 "$(status "$root/scripts/check-pr-images.sh" ../app "$tmp/deploy" "$tmp/images")"

if [[ $failures -gt 0 ]]; then
  echo "$failures check(s) failed" >&2
  exit 1
fi

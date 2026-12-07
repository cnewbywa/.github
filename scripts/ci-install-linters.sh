#!/usr/bin/env bash
# Installs the linters at pinned versions: shellcheck's below, the others' in setup.sh. For GitHub
# Actions only.
set -euo pipefail

# shellcheck source=/dev/null
. <(grep -E '^(GITLEAKS|ACTIONLINT)_VERSION=' "$(dirname "$0")/setup.sh")
# Pinned here because setup.sh takes the distribution's package. ShellCheck publishes no checksum
# file, so the checksum of the linux.x86_64.tar.gz must be changed together with the version.
# renovate: datasource=github-releases depName=koalaman/shellcheck
SHELLCHECK_VERSION=v0.12.0
SHELLCHECK_SHA256=11b3672390576d2dc9d7172d52d51a90f917100b07e0f840a1a96bcc6bc9294e

bin=${RUNNER_TEMP:?}/bin
mkdir -p "$bin"

# fetch <release-url> <archive> <checksum-file> <binary>
fetch() {
  (
    cd "$RUNNER_TEMP"
    curl --proto '=https' --retry 3 --retry-all-errors -fsSLO "$1/$2"
    # To a file, not a pipe: a retried download must start the file over.
    curl --proto '=https' --retry 3 --retry-all-errors -fsSLO "$1/$3"
    grep " $2\$" "$3" | sha256sum --check
    tar -xzf "$2" -C "$bin" "$4"
    rm "$2" "$3"
  )
}

fetch "https://github.com/gitleaks/gitleaks/releases/download/$GITLEAKS_VERSION" \
  "gitleaks_${GITLEAKS_VERSION#v}_linux_x64.tar.gz" "gitleaks_${GITLEAKS_VERSION#v}_checksums.txt" gitleaks
fetch "https://github.com/rhysd/actionlint/releases/download/$ACTIONLINT_VERSION" \
  "actionlint_${ACTIONLINT_VERSION#v}_linux_amd64.tar.gz" "actionlint_${ACTIONLINT_VERSION#v}_checksums.txt" actionlint
(
  cd "$RUNNER_TEMP"
  archive="shellcheck-$SHELLCHECK_VERSION.linux.x86_64.tar.gz"
  curl --proto '=https' --retry 3 --retry-all-errors -fsSLO \
    "https://github.com/koalaman/shellcheck/releases/download/$SHELLCHECK_VERSION/$archive"
  echo "$SHELLCHECK_SHA256  $archive" | sha256sum --check
  tar -xzf "$archive" -C "$bin" --strip-components=1 "shellcheck-$SHELLCHECK_VERSION/shellcheck"
  rm "$archive"
)
echo "$bin" >> "$GITHUB_PATH"

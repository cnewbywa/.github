#!/usr/bin/env bash
# Installs the linters at the versions pinned in setup.sh. For GitHub Actions only.
set -euo pipefail

# shellcheck source=/dev/null
. <(grep -E '^(GITLEAKS|ACTIONLINT)_VERSION=' "$(dirname "$0")/setup.sh")
bin=${RUNNER_TEMP:?}/bin
mkdir -p "$bin"

# fetch <release-url> <archive> <checksum-file> <binary>
fetch() {
  (
    cd "$RUNNER_TEMP"
    curl --retry 3 --retry-all-errors -fsSLO "$1/$2"
    # To a file, not a pipe: a retried download must start the file over.
    curl --retry 3 --retry-all-errors -fsSLO "$1/$3"
    grep " $2\$" "$3" | sha256sum --check
    tar -xzf "$2" -C "$bin" "$4"
    rm "$2" "$3"
  )
}

fetch "https://github.com/gitleaks/gitleaks/releases/download/$GITLEAKS_VERSION" \
  "gitleaks_${GITLEAKS_VERSION#v}_linux_x64.tar.gz" "gitleaks_${GITLEAKS_VERSION#v}_checksums.txt" gitleaks
fetch "https://github.com/rhysd/actionlint/releases/download/$ACTIONLINT_VERSION" \
  "actionlint_${ACTIONLINT_VERSION#v}_linux_amd64.tar.gz" "actionlint_${ACTIONLINT_VERSION#v}_checksums.txt" actionlint
echo "$bin" >> "$GITHUB_PATH"

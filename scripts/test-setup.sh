#!/usr/bin/env bash
# Tests what setup.sh decides on each system: which files it downloads and how it checks them.
# Nothing is downloaded or installed; the system, curl and the unpackers are stand-ins.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failures=0

check() { # <description> <expected> <actual>
  if [[ $2 == "$3" ]]; then echo "ok   $1"; else
    printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"
    failures=$((failures + 1))
  fi
}

# on <uname -s> <uname -m> <commands...>: runs them with setup.sh loaded as on that system.
on() {
  local system=$1 machine=$2
  shift 2
  FAKE_S=$system FAKE_M=$machine LOG="$tmp/log" bash -c '
    uname() { if [[ ${1:-} == -m ]]; then echo "$FAKE_M"; else echo "$FAKE_S"; fi; }
    script=$1 commands=$2
    set -- # setup.sh reads its options from here
    . "$script"
    eval "$commands"' _ "$root/scripts/setup.sh" "$@"
}

# The release file each tool would be fetched from, with the downloading replaced.
assets() { # <uname -s> <uname -m>
  on "$1" "$2" '
    fetch_archive() { printf "%s " "$2"; }
    fetch_binary() { printf "%s " "$2"; }
    for tool in task lefthook kind tilt gitleaks actionlint; do
      "get_$tool" || printf "no-%s " "$tool"
    done' | sed -E 's/[._]v?[0-9]+\.[0-9]+\.[0-9]+//g'
}

check "Linux x86_64" \
  "task_linux_amd64.tar.gz lefthook_Linux_x86_64 kind-linux-amd64 tilt.linux.x86_64.tar.gz gitleaks_linux_x64.tar.gz actionlint_linux_amd64.tar.gz " \
  "$(assets Linux x86_64)"
check "macOS on Apple silicon" \
  "task_darwin_arm64.tar.gz lefthook_MacOS_arm64 kind-darwin-arm64 tilt.mac.arm64.tar.gz gitleaks_darwin_arm64.tar.gz actionlint_darwin_arm64.tar.gz " \
  "$(assets Darwin arm64)"
check "Windows in Git Bash" \
  "task_windows_amd64.zip lefthook_Windows_x86_64.exe kind-windows-amd64 tilt.windows.x86_64.zip gitleaks_windows_x64.zip actionlint_windows_amd64.zip " \
  "$(assets MINGW64_NT-10.0-26100 x86_64)"
check "Windows on ARM has no kind or Tilt" \
  "task_windows_arm64.zip lefthook_Windows_arm64.exe no-kind no-tilt gitleaks_windows_arm64.zip actionlint_windows_arm64.zip " \
  "$(assets MINGW64_NT-10.0-26100 aarch64)"

# A download is installed only when its checksum matches.
printf 'content' >"$tmp/source"
sum=$({ if command -v sha256sum >/dev/null; then sha256sum "$tmp/source"; else shasum -a 256 "$tmp/source"; fi; } | awk '{print $1}')
fetch() { # <checksum the release publishes>
  rm -rf "${tmp:?}/bin"
  mkdir -p "$tmp/bin"
  on Linux x86_64 "BIN_DIR='$tmp/bin'
    curl() { if [[ \$* == *' -o '* ]]; then cp '$tmp/source' \"\${@: -1}\"; else printf '%s  tool-asset\r\n' '$1'; fi; }
    fetch_binary https://example.invalid tool-asset sums tool" >/dev/null 2>&1
  echo "$? $(ls "$tmp/bin")"
}
check "a matching checksum installs, CRLF in the list or not" "0 tool" "$(fetch "$sum")"
check "a wrong checksum installs nothing" "1 " "$(fetch 0000)"

check "empty AI_TOOLS is fine with arrays as old as macOS's bash" "0" \
  "$(on Darwin arm64 'set -u; BASH_SOURCE=(x); read_ai_tools_setting; echo $WITH_CLAUDE' 2>&1)"

check "macOS's LibreSSL is not enough" "no" \
  "$(on Darwin arm64 'openssl() { echo "LibreSSL 3.9.0"; }; new_enough_openssl && echo yes || echo no')"
check "OpenSSL 3.2 is" "yes" \
  "$(on Darwin arm64 'openssl() { echo "OpenSSL 3.2.0 1 Jan 2025"; }; new_enough_openssl && echo yes || echo no')"

packages() { # <uname -s> <stubs>
  on "$1" x86_64 "$2; PKG=\${PKG:-}; install_system_packages" | sed -E 's/^ +//' | tr '\n' '|'
}
check "macOS without Homebrew says what to do" \
  "ok    Xcode command line tools|TODO  install Homebrew (https://brew.sh), then run setup again (needed: jq shellcheck openssl@3)|" \
  "$(packages Darwin 'xcode-select() { :; }; have() { return 1; }; openssl() { :; }; PKG=')"
check "Windows installs what is missing with winget" \
  "done  jq (open a new terminal to find it)|done  shellcheck (open a new terminal to find it)|" \
  "$(packages MINGW64_NT-10.0 'have() { return 1; }; winget() { :; }; openssl() { echo "OpenSSL 3.5.0 x"; }; PKG=winget')"
check "Windows without winget says what to run" \
  "TODO  install jq: winget install --exact --id jqlang.jq|TODO  install shellcheck: winget install --exact --id koalaman.shellcheck|" \
  "$(packages MINGW64_NT-10.0 'have() { return 1; }; openssl() { echo "OpenSSL 3.5.0 x"; }; PKG=')"

[[ $failures -eq 0 ]] || { echo "$failures failed" >&2; exit 1; }

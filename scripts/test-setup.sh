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
  FAKE_S=$system FAKE_M=$machine bash -c '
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

# The other arguments of those calls: release address, checksum list and installed name.
calls=$(on Linux x86_64 '
  fetch_archive() { echo "$1 $3 $4"; }
  fetch_binary() { echo "$1 $3 $4"; }
  for tool in task lefthook kind tilt gitleaks actionlint; do "get_$tool"; done' |
  sed -E 's/([_/])v?[0-9]+\.[0-9]+\.[0-9]+/\1V/g; s|https://github.com/||' | tr '\n' '|')
check "release address, checksum list and binary name" \
  "go-task/task/releases/download/V task_checksums.txt task|evilmartians/lefthook/releases/download/V lefthook_checksums.txt lefthook|kubernetes-sigs/kind/releases/download/V kind-linux-amd64.sha256sum kind|tilt-dev/tilt/releases/download/V checksums.txt tilt|gitleaks/gitleaks/releases/download/V gitleaks_V_checksums.txt gitleaks|rhysd/actionlint/releases/download/V actionlint_V_checksums.txt actionlint|" \
  "$calls"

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

unpack() { # <uname -s> <archive>: which unpacker ran and what ended up installed
  rm -rf "${tmp:?}/bin"
  mkdir -p "$tmp/bin"
  on "$1" x86_64 "BIN_DIR='$tmp/bin'
    download() { :; }
    tar() { echo tar; : >\"\$4/\$5\"; }
    unzip() { echo unzip; : >\"\$6/\$4\"; }
    fetch_archive https://example.invalid $2 sums tool" 2>&1 | tr '\n' ' '
  ls "$tmp/bin"
}
check "a tar.gz is unpacked with tar" "tar tool" "$(unpack Linux a.tar.gz)"
check "a Windows zip is unpacked with unzip, as an .exe" "unzip tool.exe" "$(unpack MINGW64_NT-10.0 a.zip)"

# A copy of the script, so that the .env it reads is the test's and not this machine's.
mkdir -p "$tmp/copy/scripts"
cp "$root/scripts/setup.sh" "$tmp/copy/scripts/"
ai_tools_from() { # <.env line>
  echo "$1" >"$tmp/copy/.env"
  bash -c 'script=$1; set --; . "$script"; read_ai_tools_setting; echo "$WITH_CLAUDE"' \
    _ "$tmp/copy/scripts/setup.sh" 2>&1
}
check "an empty AI_TOOLS asks for nothing" "0" "$(ai_tools_from AI_TOOLS=)"
check "AI_TOOLS=claude asks for Claude Code" "1" "$(ai_tools_from AI_TOOLS=claude)"

check "macOS's LibreSSL is not enough" "no" \
  "$(on Darwin arm64 'openssl() { echo "LibreSSL 3.9.0"; }; new_enough_openssl && echo yes || echo no')"
check "OpenSSL 3.2 is" "yes" \
  "$(on Darwin arm64 'openssl() { echo "OpenSSL 3.2.0 1 Jan 2025"; }; new_enough_openssl && echo yes || echo no')"

check "OpenSSL 3.0 is too old" "no" \
  "$(on Linux x86_64 'openssl() { echo "OpenSSL 3.0.13 30 Jan 2024"; }; new_enough_openssl && echo yes || echo no')"

packages() { # <uname -s> <stubs>
  on "$1" x86_64 "$2; PKG=\${PKG:-}; install_system_packages" | sed -E 's/^ +//' | tr '\n' '|'
}
check "macOS without Homebrew says what to do" \
  "ok    Xcode command line tools|TODO  install Homebrew (https://brew.sh), then run setup again (needed: jq shellcheck openssl@3)|" \
  "$(packages Darwin 'xcode-select() { :; }; have() { return 1; }; brew() { return 1; }; openssl() { :; }; PKG=')"
check "Windows installs what is missing with winget" \
  "done  jq (open a new terminal before running setup again)|done  shellcheck (open a new terminal before running setup again)|" \
  "$(packages MINGW64_NT-10.0 'have() { return 1; }; winget() { :; }; openssl() { echo "OpenSSL 3.5.0 x"; }; PKG=winget')"
check "Windows without winget says what to run" \
  "TODO  install jq: winget install --exact --id jqlang.jq --source winget|TODO  install shellcheck: winget install --exact --id koalaman.shellcheck --source winget|" \
  "$(packages MINGW64_NT-10.0 'have() { return 1; }; winget() { return 1; }; openssl() { echo "OpenSSL 3.5.0 x"; }; PKG=')"

check "a failing brew says what to run" \
  "ok    Xcode command line tools|TODO  run: brew install jq|" \
  "$(packages Darwin 'xcode-select() { :; }; have() { [[ $1 != jq ]]; }; brew() { return 1; }; openssl() { echo "OpenSSL 3.5.0 x"; }; PKG=brew')"

check "each system looks for its own package manager" "brew winget pacman " \
  "$(for system in Darwin MINGW64_NT-10.0 Linux; do
    on "$system" x86_64 'have() { [[ $1 == brew || $1 == winget || $1 == pacman ]]; }
      sw_vers() { :; }; detect_system >/dev/null; printf "%s " "$PKG"'
  done)"

# An .exe in the tool directory is ours to upgrade; an unsupported system installs nothing.
upgrade() { # <uname -s> <where the old tool is>
  on "$1" x86_64 "BIN_DIR=/tools
    have() { :; }; old() { echo 'tool 1.0.0'; }; command() { echo '$2'; }; get_it() { :; }
    ensure_tool old 2.0.0 --version get_it" | sed -E 's/^ +//'
}
check "an old .exe of ours is replaced" "done  old 2.0.0" "$(upgrade MINGW64_NT-10.0 /tools/old.exe)"
check "an old tool elsewhere is left alone" \
  "TODO  upgrade old to 2.0.0 or newer (found 1.0.0 at /usr/bin/old)" "$(upgrade Linux /usr/bin/old)"
check "nothing is installed on an unsupported system" "" \
  "$(on FreeBSD x86_64 'have() { return 1; }; get_it() { echo installed; }; ensure_tool x 1.0.0 --version get_it')"

check "no native image setup on Windows" "1" \
  "$(on MINGW64_NT-10.0 x86_64 'install_nik' | grep -c 'not set up on Windows')"
check "Windows is pointed to Claude Code's own instructions" "1" \
  "$(on MINGW64_NT-10.0 x86_64 'read_ai_tools_setting() { WITH_CLAUDE=1; }; have() { return 1; }; curl() { echo "echo downloaded"; }; ai_tools' |
    grep -c 'code.claude.com')"

[[ $failures -eq 0 ]] || { echo "$failures failed" >&2; exit 1; }

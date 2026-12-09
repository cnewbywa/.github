#!/usr/bin/env bash
# Prepares a Linux, macOS or Windows (Git Bash) machine for the project. Safe to run again.
# First run (before Task exists): ./scripts/setup.sh   Afterwards: task setup
#
# Options: --with-claude installs Claude Code and checks its sign-in; so does
# AI_TOOLS=claude in the gitignored .env next to this script's repository root.
# AI tools are optional: nothing else needs them.
#
# It checks tools and their versions, not the distro. The reference setup is
# Ubuntu on WSL 3.0; on other machines the same tools are installed with the
# package manager found (apt, dnf, yum, zypper, pacman, Homebrew or winget), and
# the WSL-specific steps are skipped outside WSL. macOS and Windows are best
# effort: they are not tested on real machines.
#
# Keep it running on bash 3.2 (what macOS ships): an empty array is expanded as
# ${name[@]+"${name[@]}"}.
set -euo pipefail

# renovate: datasource=github-releases depName=go-task/task
TASK_VERSION=v3.55.0
# renovate: datasource=github-releases depName=evilmartians/lefthook
LEFTHOOK_VERSION=v2.3.1
# renovate: datasource=github-releases depName=kubernetes-sigs/kind
KIND_VERSION=v0.33.0
# renovate: datasource=github-releases depName=tilt-dev/tilt
TILT_VERSION=v0.38.0
# renovate: datasource=github-releases depName=gitleaks/gitleaks
GITLEAKS_VERSION=v8.30.1
# renovate: datasource=github-releases depName=rhysd/actionlint
ACTIONLINT_VERSION=v1.7.12
# renovate: datasource=npm depName=pnpm
PNPM_VERSION=12.26.0
NIK_SDKMAN_ID=25.0.5.1+1-nik

# Minimum versions of tools that are not installed here.
MIN_JAVA=25 MIN_NODE=26 MIN_GO=1.27 MIN_GIT=2.34

usage() { echo "usage: setup.sh [--with-claude]"; }
WITH_CLAUDE=0
for arg in "$@"; do
  case $arg in
    --with-claude) WITH_CLAUDE=1 ;;
    -h | --help) usage; exit 0 ;;
    *) echo "unknown option: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

OWNER=${OWNER:-cnewbywa}
REPOS=(.github micronaut-platform spring-platform frontend media-workers
  contracts system-tests deploy identity infra-aws ai-skills)
REPOS_DIR=${REPOS_DIR:-$HOME/code/repositories}
BIN_DIR=$HOME/.local/bin
SSH_KEY=${SSH_KEY:-$HOME/.ssh/id_ed25519}

TODO=()
ok() { printf '  ok    %s\n' "$*"; }
did() { printf '  done  %s\n' "$*"; }
note() { printf '  info  %s\n' "$*"; }
todo() { printf '  TODO  %s\n' "$*"; TODO+=("$*"); }
section() { printf '\n%s\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }
# SETUP_WSL=0 or 1 overrides the detection (containers on WSL share its kernel).
is_wsl() {
  case ${SETUP_WSL:-auto} in 0) return 1 ;; 1) return 0 ;; esac
  grep -qi microsoft /proc/version 2>/dev/null
}

# first dotted version number in the output of a command
first_version() { grep -oE '[0-9]+(\.[0-9]+)+' | head -n 1; }
# version_ge <have> <want>: true when have >= want
version_ge() { [[ -n $1 && $(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n 1) == "$2" ]]; }

case ":$PATH:" in
  *":$BIN_DIR:"*) PATH_HAD_BIN=1 ;;
  *) PATH_HAD_BIN=0; PATH="$BIN_DIR:$PATH" ;;
esac

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# linux, macos or windows (Git Bash, MSYS2 or Cygwin).
case $(uname -s) in
  Linux) OS=linux EXE="" ;;
  Darwin) OS=macos EXE="" ;;
  MINGW* | MSYS* | CYGWIN*) OS=windows EXE=.exe ;;
  *) OS=other EXE="" ;;
esac

# Names that release assets use for this machine's architecture.
case $(uname -m) in
  x86_64 | amd64) ARCH=amd64 ARCH_X=x86_64 ARCH_GL=x64 ;;
  aarch64 | arm64) ARCH=arm64 ARCH_X=arm64 ARCH_GL=arm64 ;;
  *) ARCH="" ARCH_X="" ARCH_GL="" ;;
esac

sha256_of() {
  if have sha256sum; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{print $1}'
}

# download <url> <checksum-url> <name-in-checksum-file> <output>
download() {
  local url=$1 sums=$2 name=$3 out=$4 expected
  curl -fsSL "$url" -o "$out"
  expected=$(curl -fsSL "$sums" | tr -d '\r' | awk -v n="$name" '$2 == n || $2 == "*" n {print $1}')
  [[ -n $expected ]] || { echo "no checksum for $name" >&2; return 1; }
  [[ $(sha256_of "$out") == "$expected" ]] || { echo "checksum mismatch for $name" >&2; return 1; }
}

# fetch_archive <release-url> <archive> <checksum-file> <binary>: downloads, checks and installs it.
fetch_archive() {
  local base=$1 archive=$2 sums=$3 binary=$4$EXE
  download "$base/$archive" "$base/$sums" "$archive" "$TMP/$archive" || return 1
  case $archive in
    *.zip) unzip -q -o "$TMP/$archive" "$binary" -d "$TMP" || return 1 ;;
    *) tar -xzf "$TMP/$archive" -C "$TMP" "$binary" || return 1 ;;
  esac
  install -m 755 "$TMP/$binary" "$BIN_DIR/$binary"
}

# fetch_binary <release-url> <asset> <checksum-file> <binary>: for assets that are not packed.
fetch_binary() {
  local base=$1 asset=$2 sums=$3 binary=$4$EXE
  download "$base/$asset" "$base/$sums" "$asset" "$TMP/$asset" || return 1
  install -m 755 "$TMP/$asset" "$BIN_DIR/$binary"
}

detect_system() {
  section "System"
  local pretty managers manager
  case $OS in
    linux)
      pretty="Linux" managers="apt-get dnf yum zypper pacman"
      if [[ -r /etc/os-release ]]; then
        # shellcheck source=/dev/null
        pretty=$(. /etc/os-release && echo "${PRETTY_NAME:-Linux}")
      fi
      ;;
    macos) pretty="macOS $(sw_vers -productVersion 2>/dev/null || true)" managers=brew ;;
    windows) pretty="Windows ($(uname -s))" managers=winget ;;
    *) pretty=$(uname -s) managers="" ;;
  esac
  PKG=""
  for manager in $managers; do
    if have "$manager"; then PKG=$manager; break; fi
  done
  note "$pretty, $(uname -m), package manager: ${PKG:-none found}"
  [[ $OS != other ]] || todo "unsupported system $(uname -s): install the tools yourself"
  [[ -n $ARCH ]] || todo "unsupported CPU architecture $(uname -m): install Task, lefthook, kind, Tilt, gitleaks and actionlint yourself"
}

# Windows-side and WSL-specific settings. Skipped outside WSL.
windows_ram_gb() {
  local bytes
  have powershell.exe || return 0
  bytes=$(cd /mnt/c && powershell.exe -NoProfile -Command \
    '(Get-CimInstance Win32_PhysicalMemory | Measure-Object Capacity -Sum).Sum' 2>/dev/null |
    tr -d ' \r') || return 0
  [[ $bytes =~ ^[1-9][0-9]*$ ]] || return 0
  echo $((bytes / 1073741824))
}

check_wsl() {
  if ! is_wsl; then
    section "WSL"
    note "not running on WSL: skipping .wslconfig and kernel settings"
    return
  fi
  section "WSL"
  grep -Eq '^\s*systemd\s*=\s*true' /etc/wsl.conf 2>/dev/null && ok "systemd enabled" ||
    todo "add to /etc/wsl.conf: [boot] systemd=true"

  local key want
  for key in vm.max_map_count:262144 fs.inotify.max_user_watches:524288; do
    want=${key#*:}; key=${key%:*}
    (($(sysctl -n "$key") >= want)) && ok "$key" ||
      todo "set $key=$want in /etc/sysctl.d/99-dev.conf, then: sudo sysctl --system"
  done

  local profile="" config
  if have cmd.exe; then
    profile=$(cd /mnt/c && cmd.exe /c 'echo %UserProfile%' 2>/dev/null | tr -d '\r') || true
  fi
  if [[ -z $profile ]]; then
    todo "could not find the Windows profile folder; check %UserProfile%\\.wslconfig by hand"
    return
  fi
  config="$(wslpath "$profile")/.wslconfig"
  local ram settings=(swap=8GB networkingMode=mirrored autoMemoryReclaim=gradual) wrong=0
  ram=$(windows_ram_gb)
  if [[ -n $ram ]]; then
    # 75% of the machine's RAM, rounded down to a whole GB.
    settings=("memory=$((ram * 3 / 4))GB" "${settings[@]}")
  else
    todo "could not read the machine's RAM; set memory in .wslconfig to 75% of it"
  fi
  for key in "${settings[@]}"; do
    if [[ -f $config ]] && grep -qix "$key" < <(tr -d ' \r' <"$config"); then
      ok ".wslconfig $key"
    else
      todo "set $key in $profile\\.wslconfig, then: wsl --shutdown"
      wrong=1
    fi
  done
  if ((wrong)) && [[ -n $ram ]]; then
    printf '\n  %s\\.wslconfig should contain (this machine has %s GB):\n\n' "$profile" "$ram"
    printf '    %s\n' '[wsl2]' "${settings[@]:0:3}" '' '[experimental]' "${settings[3]}"
  fi
}

check_toolchain() {
  section "Toolchain"
  local v
  v=$(java -version 2>&1 | first_version || true)
  version_ge "${v%%.*}" "$MIN_JAVA" && ok "Java $v" || todo "install Java $MIN_JAVA or newer (found: ${v:-none})"
  v=$(node --version 2>/dev/null | first_version || true)
  version_ge "${v%%.*}" "$MIN_NODE" && ok "Node $v" || todo "install Node $MIN_NODE LTS or newer (found: ${v:-none})"
  v=$(go version 2>/dev/null | first_version || true)
  version_ge "$v" "$MIN_GO" && ok "Go $v" || todo "install Go $MIN_GO or newer (found: ${v:-none})"
  v=$(git --version 2>/dev/null | first_version || true)
  version_ge "$v" "$MIN_GIT" && ok "git $v" || todo "install git $MIN_GIT or newer for SSH commit signing (found: ${v:-none})"
  if docker info >/dev/null 2>&1; then
    ok "Docker engine"
  elif is_wsl; then
    todo "start Docker: Docker Desktop (with WSL integration for this distro) or Docker Engine in WSL2"
  elif [[ $OS != linux ]]; then
    todo "install and start Docker Desktop (or another Docker engine)"
  else
    todo "start the Docker engine"
  fi
}

# Package names for what the native builds and the scripts need, per package manager.
# $1 = package manager, $2 = need (gcc, zlib, jq, shellcheck, unzip or curl)
package_for() {
  case $1:$2 in
    apt-get:gcc) echo build-essential ;;
    apt-get:zlib) echo zlib1g-dev ;;
    dnf:gcc | yum:gcc | zypper:gcc) echo gcc gcc-c++ make ;;
    dnf:zlib | yum:zlib | zypper:zlib) echo zlib-devel ;;
    dnf:shellcheck | yum:shellcheck | zypper:shellcheck) echo ShellCheck ;;
    pacman:gcc) echo base-devel ;;
    pacman:zlib) echo zlib ;;
    *) echo "$2" ;;
  esac
}

install_packages() {
  local sudo=(sudo)
  ((EUID == 0)) && sudo=()
  # Ask for a password only when someone is there to type it.
  if ! { ((EUID == 0)) || sudo -n true 2>/dev/null || [[ -t 0 && -t 1 ]]; }; then
    return 1
  fi
  case $PKG in
    apt-get) ${sudo[@]+"${sudo[@]}"} apt-get update -qq && ${sudo[@]+"${sudo[@]}"} apt-get install -y -qq "$@" >/dev/null ;;
    dnf | yum) ${sudo[@]+"${sudo[@]}"} "$PKG" install -y -q "$@" >/dev/null ;;
    zypper) ${sudo[@]+"${sudo[@]}"} zypper --non-interactive --quiet install "$@" >/dev/null ;;
    pacman) ${sudo[@]+"${sudo[@]}"} pacman -S --needed --noconfirm "$@" >/dev/null ;;
    *) return 1 ;;
  esac
}

# True for OpenSSL 3.2 or newer, which the local certificates need (macOS ships LibreSSL).
new_enough_openssl() {
  local version
  version=$(openssl version 2>/dev/null || true)
  [[ $version == OpenSSL\ * ]] && version_ge "$(first_version <<<"$version")" 3.2
}

# Xcode's command line tools bring the compiler and zlib; curl and unzip come with macOS.
install_macos_packages() {
  xcode-select -p >/dev/null 2>&1 && ok "Xcode command line tools" ||
    todo "run: xcode-select --install"
  local need needs=()
  for need in jq shellcheck; do have "$need" || needs+=("$need"); done
  new_enough_openssl || needs+=(openssl@3)
  if ((${#needs[@]} == 0)); then
    ok "system packages (jq, shellcheck, OpenSSL)"
    return
  fi
  if [[ $PKG != brew ]]; then
    todo "install Homebrew (https://brew.sh), then run setup again (needed: ${needs[*]})"
    return
  fi
  if brew install --quiet "${needs[@]}"; then
    did "system packages: ${needs[*]}"
  else
    todo "run: brew install ${needs[*]}"
  fi
  new_enough_openssl ||
    todo "put OpenSSL first on PATH: export PATH=\"$(brew --prefix openssl@3 2>/dev/null)/bin:\$PATH\""
}

# Git for Windows brings curl, unzip (see its package-versions list) and OpenSSL. Native images are not built on Windows.
install_windows_packages() {
  local need id missing=0
  for need in jq:jqlang.jq shellcheck:koalaman.shellcheck; do
    id=${need#*:} need=${need%:*}
    have "$need" && continue
    missing=1
    if [[ $PKG == winget ]] && winget install --exact --id "$id" --source winget --silent \
      --accept-source-agreements --accept-package-agreements >/dev/null; then
      did "$need (open a new terminal before running setup again)"
    else
      todo "install $need: winget install --exact --id $id --source winget"
    fi
  done
  ((missing)) || ok "system packages (jq, shellcheck)"
  new_enough_openssl || todo "update Git for Windows: OpenSSL 3.2 or newer is needed"
}

# gcc and the zlib headers are for native images; unzip is for the Maven wrapper.
install_system_packages() {
  case $OS in
    macos) install_macos_packages; return ;;
    windows) install_windows_packages; return ;;
  esac
  local needs=() need
  have gcc || needs+=(gcc)
  [[ -f /usr/include/zlib.h ]] || needs+=(zlib)
  for need in jq shellcheck unzip curl; do have "$need" || needs+=("$need"); done
  if ((${#needs[@]} == 0)); then
    ok "system packages (compiler, zlib headers, jq, shellcheck, unzip, curl)"
    return
  fi
  if [[ -z $PKG ]]; then
    todo "install with your package manager: ${needs[*]} (a C compiler and the zlib development headers for gcc and zlib)"
    return
  fi
  local packages=() failed=()
  for need in "${needs[@]}"; do
    # shellcheck disable=SC2207
    packages+=($(package_for "$PKG" "$need"))
  done
  if install_packages "${packages[@]}"; then
    did "system packages: ${packages[*]}"
    return
  fi
  # One missing package (ShellCheck needs EPEL on RHEL) must not block the rest.
  local package
  for package in "${packages[@]}"; do
    install_packages "$package" 2>/dev/null || failed+=("$package")
  done
  if ((${#failed[@]} == 0)); then
    did "system packages: ${packages[*]}"
  else
    local hint=""
    case $PKG in
      pacman) hint=" (if the package databases are out of date: sudo pacman -Syu first)" ;;
      dnf | yum) hint=" (ShellCheck is in EPEL on RHEL-compatible systems: install epel-release first)" ;;
    esac
    todo "install with your package manager: ${failed[*]}$hint"
  fi
}

install_nik() {
  if [[ $OS == windows ]]; then
    note "Liberica NIK is not set up on Windows: native images are for Linux (CI, or task image)"
  elif have native-image && grep -q 'native-image 25' < <(native-image --version 2>&1); then
    ok "Liberica NIK 25"
  elif [[ -s $HOME/.sdkman/bin/sdkman-init.sh ]]; then
    set +u
    # shellcheck source=/dev/null
    . "$HOME/.sdkman/bin/sdkman-init.sh"
    sdk install java "$NIK_SDKMAN_ID"
    set -u
    did "Liberica NIK 25 (make it current with: sdk default java $NIK_SDKMAN_ID)"
  else
    todo "install SDKMAN, then: sdk install java $NIK_SDKMAN_ID"
  fi
}

# Downloaders for the tools installed into ~/.local/bin, each at its pinned version. The projects
# name their systems and architectures differently, and Windows archives are mostly zip files.
packed() { if [[ $OS == windows ]]; then echo zip; else echo tar.gz; fi; }
go_os() { if [[ $OS == macos ]]; then echo darwin; else echo "$OS"; fi; }

get_task() {
  fetch_archive "https://github.com/go-task/task/releases/download/$TASK_VERSION" \
    "task_$(go_os)_$ARCH.$(packed)" task_checksums.txt task
}
get_lefthook() {
  local system
  case $OS in macos) system=MacOS ;; windows) system=Windows ;; *) system=Linux ;; esac
  fetch_binary "https://github.com/evilmartians/lefthook/releases/download/$LEFTHOOK_VERSION" \
    "lefthook_${LEFTHOOK_VERSION#v}_${system}_$ARCH_X$EXE" lefthook_checksums.txt lefthook
}
get_kind() {
  # No Windows build for ARM.
  [[ $OS:$ARCH != windows:arm64 ]] || return 1
  local asset
  asset=kind-$(go_os)-$ARCH
  fetch_binary "https://github.com/kubernetes-sigs/kind/releases/download/$KIND_VERSION" \
    "$asset" "$asset.sha256sum" kind
}
get_tilt() {
  [[ $OS:$ARCH != windows:arm64 ]] || return 1
  local system=$OS
  [[ $OS != macos ]] || system=mac
  fetch_archive "https://github.com/tilt-dev/tilt/releases/download/$TILT_VERSION" \
    "tilt.${TILT_VERSION#v}.$system.$ARCH_X.$(packed)" checksums.txt tilt
}
get_gitleaks() {
  fetch_archive "https://github.com/gitleaks/gitleaks/releases/download/$GITLEAKS_VERSION" \
    "gitleaks_${GITLEAKS_VERSION#v}_$(go_os)_$ARCH_GL.$(packed)" \
    "gitleaks_${GITLEAKS_VERSION#v}_checksums.txt" gitleaks
}
get_actionlint() {
  fetch_archive "https://github.com/rhysd/actionlint/releases/download/$ACTIONLINT_VERSION" \
    "actionlint_${ACTIONLINT_VERSION#v}_$(go_os)_$ARCH.$(packed)" \
    "actionlint_${ACTIONLINT_VERSION#v}_checksums.txt" actionlint
}
get_pnpm() { npm install --global --silent "pnpm@$PNPM_VERSION" > /dev/null; } # NOSONAR

# ensure_tool <command> <pinned version> <flag that prints the version> <installer function>
# Installs a missing tool, or replaces an older one in ~/.local/bin. An older one
# elsewhere is reported, not touched.
ensure_tool() {
  local cmd=$1 want=${2#v} flag=$3 installer=$4 found path
  if have "$cmd"; then
    found=$("$cmd" "$flag" 2>&1 | first_version || true)
    if version_ge "$found" "$want"; then
      ok "$cmd $found"
      return
    fi
    path=$(command -v "$cmd")
    if [[ ${path%.exe} != "$BIN_DIR/$cmd" && $cmd != pnpm ]]; then
      todo "upgrade $cmd to $want or newer (found $found at $path)"
      return
    fi
  fi
  if [[ (-z $ARCH || $OS == other) && $cmd != pnpm ]]; then
    return
  fi
  if "$installer"; then did "$cmd $want"; else todo "install $cmd $want yourself"; fi
}

install_tools() {
  section "Tools"
  mkdir -p "$BIN_DIR"
  # First: the downloads below need curl.
  install_system_packages
  install_nik

  if have npm; then
    ensure_tool pnpm "$PNPM_VERSION" --version get_pnpm
  else
    todo "install pnpm (needs npm)"
  fi
  ensure_tool task "$TASK_VERSION" --version get_task
  ensure_tool lefthook "$LEFTHOOK_VERSION" version get_lefthook
  ensure_tool kind "$KIND_VERSION" version get_kind
  ensure_tool tilt "$TILT_VERSION" version get_tilt
  ensure_tool gitleaks "$GITLEAKS_VERSION" version get_gitleaks
  ensure_tool actionlint "$ACTIONLINT_VERSION" -version get_actionlint

  ((PATH_HAD_BIN)) || todo "add $BIN_DIR to PATH (many distros do this at the next login)"
}

check_github() {
  section "GitHub"
  if ! have gh || ! gh auth status >/dev/null 2>&1; then
    todo "run: gh auth login (choose SSH)"
    return 1
  fi
  ok "gh signed in"
  # Ubuntu 22.04 ships a gh that cannot register signing keys.
  if ! grep -q -- '--type' < <(gh ssh-key add --help 2>/dev/null); then
    todo "upgrade the GitHub CLI (it must support gh ssh-key add --type): https://cli.github.com"
    return 1
  fi
  [[ -f $SSH_KEY.pub ]] || { todo "create an SSH key: ssh-keygen -t ed25519, then gh ssh-key add"; return 1; }
  local reply
  reply=$(ssh -T -o BatchMode=yes git@github.com 2>&1 || true)
  [[ $reply == *"successfully authenticated"* ]] && ok "SSH authentication" ||
    todo "SSH to github.com fails; register $SSH_KEY.pub and check ~/.ssh/known_hosts"
}

setup_signing() {
  section "Commit signing"
  [[ -f $SSH_KEY.pub ]] || { todo "no SSH key to sign with"; return; }
  local email signers=$HOME/.config/git/allowed_signers line public
  email=$(git config --global user.email || true)
  [[ -n $email ]] || { todo "set git config --global user.email"; return; }
  public=$(awk '{print $1" "$2}' "$SSH_KEY.pub")

  git config --global gpg.format ssh
  git config --global user.signingkey "$SSH_KEY.pub"
  git config --global commit.gpgsign true
  git config --global gpg.ssh.allowedSignersFile "$signers"
  mkdir -p "$(dirname "$signers")"
  line="$email $public"
  grep -qxF "$line" "$signers" 2>/dev/null || echo "$line" >>"$signers"
  ok "git signs commits with $SSH_KEY.pub"

  local keys
  if ! keys=$(gh api user/ssh_signing_keys --paginate --jq '.[].key' 2>/dev/null); then
    if [[ -t 0 && -t 1 ]]; then
      gh auth refresh -h github.com -s admin:ssh_signing_key
      keys=$(gh api user/ssh_signing_keys --paginate --jq '.[].key')
    else
      todo "run: gh auth refresh -h github.com -s admin:ssh_signing_key  (then run setup again)"
      return
    fi
  fi
  if grep -qF "$public" <<<"$keys"; then
    ok "signing key registered on GitHub"
  else
    gh ssh-key add "$SSH_KEY.pub" --type signing --title "$(hostname) signing"
    did "registered the signing key on GitHub"
  fi
}

# AI_TOOLS in the .env next to scripts/ (a per-machine setting, gitignored; not the
# stack's runtime .env). Read as data, never executed.
read_ai_tools_setting() {
  local env_file value tool requested=()
  env_file="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.env"
  [[ -f $env_file ]] || return 0
  value=$(sed -n -E 's/^[[:space:]]*AI_TOOLS[[:space:]]*=[[:space:]]*//p' "$env_file" | tail -n 1 | tr -d "\"'\r ")
  IFS=',' read -ra requested <<<"$value"
  for tool in ${requested[@]+"${requested[@]}"}; do
    case $tool in
      claude) WITH_CLAUDE=1 ;;
      "") ;;
      *) todo "unknown AI tool '$tool' in $env_file (known: claude)" ;;
    esac
  done
}

ai_tools() {
  section "AI tools (optional)"
  read_ai_tools_setting
  if ((!WITH_CLAUDE)); then
    note "none requested: nothing else needs them (task setup -- --with-claude, or AI_TOOLS=claude in .env)"
    return
  fi
  if have claude; then
    ok "Claude Code"
  elif [[ $OS == windows ]]; then
    todo "install Claude Code: https://code.claude.com/docs/en/setup"
  elif curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL https://claude.ai/install.sh | bash; then
    did "Claude Code"
  else
    todo "install Claude Code: https://claude.ai/install.sh"
  fi
  if have claude; then
    claude auth status >/dev/null 2>&1 && ok "Claude Code signed in" || todo "run: claude  (and sign in)"
  fi
}

clone_repos() {
  section "Repositories"
  mkdir -p "$REPOS_DIR"
  local repo dir missing=()
  for repo in "${REPOS[@]}"; do
    dir=$REPOS_DIR/$repo
    if [[ -d $dir/.git ]]; then
      ok "$repo"
    elif gh repo view "$OWNER/$repo" >/dev/null 2>&1; then
      # LF on every system: Git for Windows would otherwise add CRs that break the scripts.
      git clone --quiet -c core.autocrlf=false -c core.eol=lf "git@github.com:$OWNER/$repo.git" "$dir"
      did "cloned $repo"
    else
      missing+=("$repo")
      continue
    fi
    if compgen -G "$dir/lefthook.y*ml" >/dev/null; then
      (cd "$dir" && lefthook install >/dev/null)
      did "git hooks in $repo"
    fi
  done
  ((${#missing[@]} == 0)) || printf '  skip  not on GitHub yet: %s\n' "${missing[*]}"
}

main() {
  detect_system
  check_wsl
  check_toolchain
  install_tools
  if check_github; then
    setup_signing
    clone_repos
  fi
  ai_tools

  if ((${#TODO[@]})); then
    printf '\n%d thing(s) left to do:\n' "${#TODO[@]}"
    printf -- '- %s\n' "${TODO[@]}"
    exit 1
  fi
  printf '\nSetup complete.\n'
}

# Sourced by the tests, which call single functions.
[[ ${BASH_SOURCE[0]} != "$0" ]] || main

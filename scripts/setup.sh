#!/usr/bin/env bash
# Prepares an Ubuntu on WSL2 machine for the project. Safe to run again.
# First run (before Task exists): ./scripts/setup.sh   Afterwards: task setup
set -euo pipefail

# renovate: datasource=github-releases depName=go-task/task
TASK_VERSION=v3.54.0
# renovate: datasource=github-releases depName=evilmartians/lefthook
LEFTHOOK_VERSION=v2.2.4
# renovate: datasource=github-releases depName=kubernetes-sigs/kind
KIND_VERSION=v0.33.0
# renovate: datasource=github-releases depName=tilt-dev/tilt
TILT_VERSION=v0.37.9
# renovate: datasource=github-releases depName=gitleaks/gitleaks
GITLEAKS_VERSION=v8.30.1
# renovate: datasource=github-releases depName=rhysd/actionlint
ACTIONLINT_VERSION=v1.7.12
# renovate: datasource=npm depName=pnpm
PNPM_VERSION=12.23.0
NIK_SDKMAN_ID=25.0.5.1+1-nik

OWNER=${OWNER:-cnewbywa}
REPOS=(.github micronaut-platform spring-platform frontend media-workers
  contracts system-tests deploy infra-aws ai-skills)
REPOS_DIR=${REPOS_DIR:-$HOME/code/repositories}
BIN_DIR=$HOME/.local/bin
SSH_KEY=${SSH_KEY:-$HOME/.ssh/id_ed25519}

TODO=()
ok() { printf '  ok    %s\n' "$*"; }
did() { printf '  done  %s\n' "$*"; }
todo() { printf '  TODO  %s\n' "$*"; TODO+=("$*"); }
section() { printf '\n%s\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }

case ":$PATH:" in
  *":$BIN_DIR:"*) PATH_HAD_BIN=1 ;;
  *) PATH_HAD_BIN=0; PATH="$BIN_DIR:$PATH" ;;
esac

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# download <url> <checksum-url> <name-in-checksum-file> <output>
download() {
  local url=$1 sums=$2 name=$3 out=$4 expected
  curl -fsSL "$url" -o "$out"
  expected=$(curl -fsSL "$sums" | awk -v n="$name" '$2 == n || $2 == "*" n {print $1}')
  [[ -n $expected ]] || { echo "no checksum for $name" >&2; return 1; }
  echo "$expected  $out" | sha256sum --check --quiet
}

# Stops before anything is changed on a release the project does not support.
require_ubuntu() {
  local ID="" VERSION_ID=""
  # shellcheck source=/dev/null
  . /etc/os-release
  if [[ $ID != ubuntu ]] || ! dpkg --compare-versions "$VERSION_ID" ge 22.04; then
    printf 'This setup needs Ubuntu 22.04 or later; found %s %s.\n' "$ID" "$VERSION_ID" >&2
    exit 1
  fi
  UBUNTU_VERSION=$VERSION_ID
}

# Installed physical memory of the Windows machine, in whole GB. Empty if unknown.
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
  section "WSL2 and Ubuntu"
  grep -qi microsoft /proc/version && ok "running on WSL2" || todo "run this inside WSL2"
  ok "Ubuntu $UBUNTU_VERSION"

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
    if [[ -f $config ]] && tr -d ' \r' <"$config" | grep -qix "$key"; then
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
  section "Preinstalled toolchain"
  have java && java -version 2>&1 | grep -q 'version "25' && ok "Java 25" || todo "install Java 25"
  have node && [[ $(node --version) == v26.* ]] && ok "Node 26" || todo "install Node 26 LTS"
  have go && go version | grep -q 'go1\.27' && ok "Go 1.27" || todo "install Go 1.27"
  docker info >/dev/null 2>&1 && ok "Docker engine" ||
    todo "start Docker: Docker Desktop (with WSL integration for this distro) or Docker Engine in WSL2"
}

install_nik() {
  if have native-image && native-image --version 2>&1 | grep -q 'native-image 25'; then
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

# gcc and the zlib headers are for native images; unzip is for the Maven wrapper.
install_apt_packages() {
  local missing=() package
  for package in build-essential zlib1g-dev jq shellcheck unzip curl; do
    dpkg-query -W -f='${Status}' "$package" 2>/dev/null | grep -q 'ok installed' ||
      missing+=("$package")
  done
  if ((${#missing[@]} == 0)); then
    ok "apt packages"
    return
  fi

  local sudo=(sudo)
  ((EUID == 0)) && sudo=()
  # Ask for a password only when someone is there to type it.
  if ((EUID == 0)) || sudo -n true 2>/dev/null || [[ -t 0 && -t 1 ]]; then
    if "${sudo[@]}" apt-get update -qq &&
      "${sudo[@]}" apt-get install -y -qq "${missing[@]}" >/dev/null; then
      did "apt packages: ${missing[*]}"
      return
    fi
  fi
  todo "sudo apt install ${missing[*]}"
}

install_tools() {
  section "Tools"
  mkdir -p "$BIN_DIR"
  # First: the downloads below need curl.
  install_apt_packages
  install_nik

  if have pnpm; then ok "pnpm"
  # pnpm's own install script puts its native binary in place; without it pnpm fails under task.
  elif have npm; then npm install --global --silent "pnpm@$PNPM_VERSION"; did "pnpm $PNPM_VERSION" # NOSONAR
  else todo "install pnpm (needs npm)"; fi

  local base
  if have task; then ok "task"; else
    base=https://github.com/go-task/task/releases/download/$TASK_VERSION
    download "$base/task_linux_amd64.tar.gz" "$base/task_checksums.txt" task_linux_amd64.tar.gz "$TMP/task.tgz"
    tar -xzf "$TMP/task.tgz" -C "$TMP" task
    install -m 755 "$TMP/task" "$BIN_DIR/task"
    did "task $TASK_VERSION"
  fi

  if have lefthook; then ok "lefthook"; else
    base=https://github.com/evilmartians/lefthook/releases/download/$LEFTHOOK_VERSION
    local asset=lefthook_${LEFTHOOK_VERSION#v}_Linux_x86_64
    download "$base/$asset" "$base/lefthook_checksums.txt" "$asset" "$TMP/lefthook"
    install -m 755 "$TMP/lefthook" "$BIN_DIR/lefthook"
    did "lefthook $LEFTHOOK_VERSION"
  fi

  if have kind; then ok "kind"; else
    base=https://github.com/kubernetes-sigs/kind/releases/download/$KIND_VERSION
    download "$base/kind-linux-amd64" "$base/kind-linux-amd64.sha256sum" kind-linux-amd64 "$TMP/kind"
    install -m 755 "$TMP/kind" "$BIN_DIR/kind"
    did "kind $KIND_VERSION"
  fi

  if have tilt; then ok "tilt"; else
    base=https://github.com/tilt-dev/tilt/releases/download/$TILT_VERSION
    local archive=tilt.${TILT_VERSION#v}.linux.x86_64.tar.gz
    download "$base/$archive" "$base/checksums.txt" "$archive" "$TMP/tilt.tgz"
    tar -xzf "$TMP/tilt.tgz" -C "$TMP" tilt
    install -m 755 "$TMP/tilt" "$BIN_DIR/tilt"
    did "tilt $TILT_VERSION"
  fi

  if have gitleaks; then ok "gitleaks"; else
    base=https://github.com/gitleaks/gitleaks/releases/download/$GITLEAKS_VERSION
    local leaks=gitleaks_${GITLEAKS_VERSION#v}_linux_x64.tar.gz
    download "$base/$leaks" "$base/gitleaks_${GITLEAKS_VERSION#v}_checksums.txt" "$leaks" "$TMP/gitleaks.tgz"
    tar -xzf "$TMP/gitleaks.tgz" -C "$TMP" gitleaks
    install -m 755 "$TMP/gitleaks" "$BIN_DIR/gitleaks"
    did "gitleaks $GITLEAKS_VERSION"
  fi

  if have actionlint; then ok "actionlint"; else
    base=https://github.com/rhysd/actionlint/releases/download/$ACTIONLINT_VERSION
    local lint=actionlint_${ACTIONLINT_VERSION#v}_linux_amd64.tar.gz
    download "$base/$lint" "$base/actionlint_${ACTIONLINT_VERSION#v}_checksums.txt" "$lint" "$TMP/actionlint.tgz"
    tar -xzf "$TMP/actionlint.tgz" -C "$TMP" actionlint
    install -m 755 "$TMP/actionlint" "$BIN_DIR/actionlint"
    did "actionlint $ACTIONLINT_VERSION"
  fi

  if have claude; then ok "Claude Code"; else
    curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL https://claude.ai/install.sh | bash
    did "Claude Code"
  fi

  ((PATH_HAD_BIN)) || todo "add $BIN_DIR to PATH (Ubuntu's ~/.profile does this at next login)"
}

check_github() {
  section "GitHub"
  if ! have gh || ! gh auth status >/dev/null 2>&1; then
    todo "run: gh auth login (choose SSH)"
    return 1
  fi
  ok "gh signed in"
  # Ubuntu 22.04 ships a gh that cannot register signing keys.
  if ! gh ssh-key add --help 2>/dev/null | grep -q -- '--type'; then
    todo "upgrade the GitHub CLI from its apt repository: https://github.com/cli/cli/blob/trunk/docs/install_linux.md"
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

check_claude_login() {
  section "Claude Code sign-in"
  claude auth status >/dev/null 2>&1 && ok "signed in" || todo "run: claude  (and sign in)"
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
      git clone --quiet "git@github.com:$OWNER/$repo.git" "$dir"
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

require_ubuntu
check_wsl
check_toolchain
install_tools
if check_github; then
  setup_signing
  clone_repos
fi
check_claude_login

if ((${#TODO[@]})); then
  printf '\n%d thing(s) left to do:\n' "${#TODO[@]}"
  printf -- '- %s\n' "${TODO[@]}"
  exit 1
fi
printf '\nSetup complete.\n'

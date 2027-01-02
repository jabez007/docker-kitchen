#!/bin/bash
# Offline regression tests. Every installer path points into a disposable tree.
set -eu
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
cp -R .install "$root/"
cp install.sh "$root/"
cp meshtastic-bbs/install.sh "$root/pi.sh"
cd "$root"
export HOME="$root/home" TMPDIR="$root" PATH="$root/bin:/usr/bin:/bin"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
unset SUDO_USER XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME
mkdir -p "$HOME" bin
# Never write to the host, even when a test runs as root in a container.
sed -i "s|/usr/local|$root/local|g; s|/etc/apt|$root/apt|g" .install/modules/{go,docker,shell}.sh
source ./install.sh
get_user_home() { echo "$HOME"; }
run_as_user() { "$@"; }
run_as_admin() { echo "unexpected admin command $1" >&2; exit 99; }
github_latest_version() { echo v1.2.3; }

git_defaults() {
  git config --global pull.rebase false
  git config --global alias.co custom
  git config --global include.path "$HOME/preferences"
  git config --file "$HOME/preferences" user.name custom
  CONFIG[GIT_USER_NAME]=default
  setup_git_config
  test "$(git config --global pull.rebase)" = false
  test "$(git config --global alias.co)" = custom
  test "$(git config --global alias.st)" = status
  test "$(git config --global --includes user.name)" = custom
}

late_fish() {
  mkdir -p "$HOME/.nvm" "$HOME/.deno/bin" local/go/bin
  cp /bin/true "$HOME/.deno/bin/deno"
  cp /bin/true local/go/bin/go
  echo 'nvm() { echo "$HOME/runtime/bin/node"; }' > "$HOME/.nvm/nvm.sh"
  install_packages() { :; }
  should_install() { return 1; }
  atuin_installed_version() { echo 1; }
  configure_fish_shell() { :; }
  configure_tmux() { :; }
  configure_starship() { :; }
  configure_bash_atuin() { :; }
  configure_fish_atuin() { :; }
  configure_bash_integration() { :; }
  configure_fish_nvm() { :; }
  install_shell_stack
  grep -F "$HOME/runtime/bin" "$HOME/.config/fish/conf.d/nvm_default.fish"
  test "$(fish -c 'command -s go')" = "$root/local/go/bin/go"
  test "$(fish -c 'command -s deno')" = "$HOME/.deno/bin/deno"
  mv local/go local/earlier-go
}

partial_script() {
  cat > bin/curl <<'CURL'
#!/bin/bash
while (($#)); do
  if [[ $1 == -o ]]; then exec > "$2"; break; fi
  shift
done
echo 'touch "$HOME/partial"'
exit 18
CURL
  chmod +x bin/curl
  nvm_run() { return 1; }
  expect_failure install_node_stack
  test ! -e "$HOME/partial"
  expect_failure install_fisher
  test ! -e "$HOME/partial"
}

resume_download() {
  local tries=0
  curl() {
    tries=$((tries + 1))
    case "$tries" in
    1) echo partial > "${!#}"; return 18 ;;
    2) [[ " $* " == *" -C - "* ]] || return 1; return 33 ;;
    3) [[ " $* " != *" -C - "* ]] || return 1; echo complete > "${!#}" ;;
    *) return 1 ;;
    esac
  }
  download_file https://example.invalid/archive "$root/example.tar.gz"
  grep -qx complete example.tar.gz
  test "$tries" = 3
}

broken_binary() {
  printf '#!/bin/sh\nexit 127\n' > bin/broken
  chmod +x bin/broken
  expect_failure verify_installation broken
  echo previous > bin/installed
  expect_failure publish_file run_as_user bin/broken "$root/bin/installed"
  grep -qx previous bin/installed
  printf '#!/bin/sh\nexit 0\n' > bin/new
  publish_file run_as_user bin/new "$root/bin/installed"
  cmp bin/new bin/installed
}

check_preflight() {
  install_base_dependencies() { touch "$root/ran-base"; }
  expect_failure main base --git-name --dry-run
  test ! -e ran-base
  expect_failure main base ai --ai-tools invalid
  test ! -e ran-base
  expect_failure main base font --nerd-font ../bad
  test ! -e ran-base
  (main --dry-run ai base --ai-tools codex) > plan
  grep -F 'base ai' plan
  test ! -e ran-base
  uname() { echo unsupported; }
  expect_failure main base node
  test ! -e ran-base
}

module_download() {
  mkdir loader
  cp install.sh loader/
  # A successful transfer can still contain a truncated shell program.
  curl() { printf '%s\n' 'touch "$HOME/partial"' 'if true; then' > "${!#}"; }
  export -f curl
  expect_failure bash loader/install.sh --help
  test ! -e loader/.install/lib/utils.sh
  test ! -e "$HOME/partial"
  test -z "$(ls -A loader/.install/lib)"
}

docker_key() {
  mkdir -p apt/keyrings
  echo previous > apt/keyrings/docker.gpg
  command_exists() { [[ $1 != docker ]]; }
  get_package_manager() { echo apt; }
  install_packages() { :; }
  run_as_admin() { "$@"; }
  curl() { return 18; }
  expect_failure install_docker_stack
  grep -qx previous apt/keyrings/docker.gpg
}

go_upgrade() {
  mkdir -p local/go/bin
  echo previous > local/go/bin/go
  should_install() { return 0; }
  go_latest_version() { echo go1.2.3; }
  go_sha256() { sha256sum fixture | cut -d' ' -f1; }
  run_as_admin() { "$@"; }
  curl() { cp fixture "${!#}"; }
  echo 'invalid tar' > fixture
  expect_failure install_go
  grep -qx previous local/go/bin/go
  mkdir -p go/bin
  printf '#!/bin/sh\nexit 127\n' > go/bin/go
  chmod +x go/bin/go
  tar czf fixture go
  expect_failure install_go
  grep -qx previous local/go/bin/go
  printf '#!/bin/sh\necho "go version go1.2.3 linux/amd64"\n' > go/bin/go
  tar czf fixture go
  update_path() { export PATH="$1:$PATH"; }
  install_go
  cmp go/bin/go local/go/bin/go
}

pi_failure() {
  mkdir -p "$root/systemd"
  sed -i "s|/run/systemd/system|$root/systemd|" pi.sh
  source ./pi.sh
  check_root() { :; }
  check_tools() { :; }
  install_dependencies() { :; }
  enable_interfaces() { :; }
  wget() { return 8; }
  apt() { return 100; }
  systemctl() { return 1; }
  expect_failure main
  wget() { echo corrupt > "${!#}"; }
  apt() { touch "$root/apt-ran"; }
  expect_failure main
  test ! -e apt-ran
  install_meshtasticd() { :; }
  expect_failure main
  rmdir "$root/systemd"
  restart_service
}

# Checking a function in an if would silently disable errexit in that function.
expect_failure() {
  set +e
  (set -e; "$@")
  local rc=$?
  set -e
  [[ $rc != 0 && $rc != 99 ]]
}

failed=0
for check in git_defaults late_fish partial_script module_download resume_download broken_binary check_preflight docker_key go_upgrade pi_failure; do
  set +e
  (set -e; "$check") > "$root/output" 2>&1
  result=$?
  set -e
  if ((result)); then
    echo "FAIL $check"
    cat "$root/output"
    failed=1
  else
    echo "PASS $check"
  fi
done
exit "$failed"

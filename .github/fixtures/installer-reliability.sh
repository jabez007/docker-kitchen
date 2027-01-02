#!/bin/bash
# Offline regression tests. Every installer path points into a disposable tree.
set -eu
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
cp -R .install "$root/"
cp install.sh "$root/"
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

# Checking a function in an if would silently disable errexit in that function.
expect_failure() {
  set +e
  (set -e; "$@")
  local rc=$?
  set -e
  [[ $rc != 0 && $rc != 99 ]]
}

failed=0
for check in partial_script module_download; do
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

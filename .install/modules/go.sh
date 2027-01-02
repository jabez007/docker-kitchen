#!/bin/bash
# modules/go.sh - Go programming language installation

go_installed_version() {
  command_exists go && go version | awk '{print $3}'
}

go_latest_version() {
  curl -fsSL "https://go.dev/VERSION?m=text" | awk 'NR==1'
}

# SHA-256 of a release file, e.g. go1.27.1.linux-amd64.tar.gz, from the JSON
# list of current releases. (go.dev/dl/<file>.sha256 returns a web page.)
go_sha256() {
  curl -fsSL "https://go.dev/dl/?mode=json" | tr -d ' \n' |
    grep -o "\"filename\":\"$1\"[^}]*" | sed -n 's/.*"sha256":"\([0-9a-f]*\)".*/\1/p'
}

install_go() {
  should_install Go go_installed_version go_latest_version || return 0

  local go_ver go_file go_url os arch tmp_dir

  os=$(uname -s | tr '[:upper:]' '[:lower:]')
  arch=$(uname -m)
  case "$arch" in
  x86_64) arch="amd64" ;;
  aarch64 | arm64) arch="arm64" ;;
  armv6l | armv7l) arch="armv6l" ;;
  i386 | i686) arch="386" ;;
  esac

  go_ver=$(go_latest_version) || die "Unable to resolve latest Go version"
  [[ -n "$go_ver" ]] || die "Unable to resolve latest Go version"
  go_file="${go_ver}.${os}-${arch}.tar.gz"
  go_url="https://go.dev/dl/${go_file}"

  debug "Go download URL: $go_url"

  (
    tmp_dir=$(mktemp -d)
    trap 'rm -rf "$tmp_dir"' EXIT
    download_file "$go_url" "${tmp_dir}/go.tar.gz" || die "Failed to download Go"
    verify_sha256 "${tmp_dir}/go.tar.gz" "$(go_sha256 "$go_file" || true)"
    tar -C "$tmp_dir" -xzf "$tmp_dir/go.tar.gz" || die "Failed to extract Go"
    publish_tree run_as_admin "$tmp_dir/go" /usr/local/go run_as_user /usr/local/go/bin/go version
  )

  update_path "/usr/local/go/bin" "Go binaries"
  verify_installation go "Go"
}

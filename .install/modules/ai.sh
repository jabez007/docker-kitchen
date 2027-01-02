#!/bin/bash
# modules/ai.sh - AI coding agents and their Herdr integrations

readonly CLAUDE_RELEASES="https://downloads.claude.ai/claude-code-releases"
readonly ANTIGRAVITY_RELEASES="https://antigravity-cli-auto-updater-974169037036.us-central1.run.app"

parse_ai_tools() {
  local tool
  read -ra SELECTED_AI_TOOLS <<<"${CONFIG[AI_TOOLS]//,/ }"
  [[ -n "${SELECTED_AI_TOOLS[0]:-}" ]] || die "AI_TOOLS is empty; name at least one of: ${AI_TOOL_NAMES[*]}"
  for tool in "${SELECTED_AI_TOOLS[@]}"; do
    [[ " ${AI_TOOL_NAMES[*]} " == *" $tool "* ]] ||
      die "Unknown AI tool: $tool (pick from: ${AI_TOOL_NAMES[*]})"
  done
}

install_ai_stack() {
  local tool with_herdr=false
  parse_ai_tools
  # Keep agents in "$@". Bash 4.3 treats an empty array as unset under set -u.
  set --
  for tool in "${SELECTED_AI_TOOLS[@]}"; do
    if [[ "$tool" == herdr ]]; then
      with_herdr=true
    else
      set -- "$@" "$tool"
    fi
  done

  info "Installing AI tools (${SELECTED_AI_TOOLS[*]})..."
  if [[ "$with_herdr" == true ]]; then
    prepare_herdr "$@"
  fi

  for tool in "$@"; do
    case "$tool" in
    claude)
      if should_install "Claude Code" claude_installed_version claude_latest_version; then
        install_claude_code
      fi
      ;;
    codex) install_release_agent Codex openai/codex ;;
    antigravity-cli)
      if should_install "Antigravity CLI" antigravity_installed_version antigravity_latest_version; then
        install_antigravity_cli
      fi
      ;;
    opencode) install_release_agent OpenCode anomalyco/opencode ;;
    pi) install_release_agent Pi earendil-works/pi ;;
    esac
  done

  # Only Herdr has a system-wide binary. Never add a user directory to /etc/profile.
  if [[ $# -gt 0 || "${CONFIG[SYSTEM_WIDE]}" != true ]]; then
    update_path "$(get_user_home)/.local/bin" "User binaries" false
  fi

  if [[ "$with_herdr" == true ]]; then
    install_herdr_integrations "$@"
  fi
}

# Release names use Claude's platform spelling unless a tool maps it below.
ai_platform() {
  local os arch platform
  case "$(uname -s)" in
  Linux) os=linux ;;
  Darwin) os=darwin ;;
  *) die "Unsupported OS for AI agents: $(uname -s)" ;;
  esac
  case "$(uname -m)" in
  x86_64 | amd64) arch=x64 ;;
  aarch64 | arm64) arch=arm64 ;;
  *) die "Unsupported architecture for AI agents: $(uname -m)" ;;
  esac
  platform="${os}-${arch}"
  if [[ "$os" == linux ]] &&
    { [[ -f /lib/libc.musl-x86_64.so.1 || -f /lib/libc.musl-aarch64.so.1 ]] || ldd /bin/ls 2>&1 | grep -q musl; }; then
    platform+="-musl"
  fi

  echo "$platform"
}

# ============================================================================
# Claude Code
# ============================================================================

claude_installed_version() {
  local bin
  bin="$(get_user_home)/.local/bin/claude"
  [[ -x "$bin" ]] || return 0
  run_as_user "$bin" --version | awk 'NR==1 {print $1}'
}

claude_latest_version() {
  local version
  version=$(curl -fsSL "${CLAUDE_RELEASES}/latest") || return 1
  # Anything else is an error page, e.g. in a region Anthropic doesn't serve
  [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]] || return 1
  echo "$version"
}

# Download the native binary and check it against the SHA-256 in the
# release's manifest.json, as Anthropic's install.sh does. Then the binary's
# own `install` puts the launcher in ~/.local/bin and the release under
# ~/.local/share/claude, where Claude Code updates itself in the background.
# The user runs it, since Claude Code is a per-user install.
install_claude_code() (
  local platform version manifest sum tmp_dir

  platform=$(ai_platform)
  version=$(claude_latest_version) || die "Could not resolve the latest Claude Code release"
  manifest=$(curl -fsSL "${CLAUDE_RELEASES}/${version}/manifest.json") ||
    die "Failed to download the Claude Code manifest"
  # "<platform>": {..., "checksum": "<sha256>", ...}, read without jq. [^{}]
  # keeps the match inside that platform's own object.
  if [[ "$(tr -d ' \n\r\t' <<<"$manifest")" =~ \"${platform}\":\{[^{}]*\"checksum\":\"([0-9a-f]{64})\" ]]; then
    sum="${BASH_REMATCH[1]}"
  else
    die "Claude Code $version has no build for $platform"
  fi

  tmp_dir=$(run_as_user mktemp -d)
  trap 'run_as_user rm -rf "$tmp_dir"' EXIT
  download_file "${CLAUDE_RELEASES}/${version}/${platform}/claude" "${tmp_dir}/claude" run_as_user ||
    die "Failed to download Claude Code"
  verify_sha256 "${tmp_dir}/claude" "$sum"
  run_as_user chmod 0755 "${tmp_dir}/claude"
  run_as_user "${tmp_dir}/claude" install "$version" || die "Claude Code installation failed"
)

# ============================================================================
# Antigravity CLI
# ============================================================================

antigravity_installed_version() {
  local bin
  bin="$(get_user_home)/.local/bin/agy"
  [[ -x "$bin" ]] || return 0
  run_as_user "$bin" --version
}

# Use the same platform manifests as https://antigravity.google/cli/install.sh.
antigravity_manifest() {
  local platform
  platform=$(ai_platform) || return 1
  platform="${platform/x64/amd64}"
  curl -fsSL "${ANTIGRAVITY_RELEASES}/manifests/${platform//-/_}.json"
}

antigravity_latest_version() {
  antigravity_manifest | sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
}

install_antigravity_cli() (
  local manifest url sum actual tmp_dir dir
  manifest=$(antigravity_manifest) || die "Failed to download the Antigravity CLI manifest"
  url=$(sed -n 's/.*"url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' <<<"$manifest")
  sum=$(sed -n 's/.*"sha512"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' <<<"$manifest")
  [[ "$url" == https://* && "$sum" =~ ^[[:xdigit:]]{128}$ ]] ||
    die "Invalid Antigravity CLI manifest"

  tmp_dir=$(run_as_user mktemp -d)
  trap 'rm -rf "$tmp_dir"' EXIT
  download_file "$url" "$tmp_dir/agy" run_as_user || die "Failed to download Antigravity CLI"
  if command_exists sha512sum; then
    actual=$(sha512sum "$tmp_dir/agy")
  else
    actual=$(shasum -a 512 "$tmp_dir/agy")
  fi
  [[ "${actual%% *}" == "${sum,,}" ]] || die "SHA-512 mismatch for Antigravity CLI"

  if [[ "$url" == *.tar.gz* ]]; then
    run_as_user tar -xzf "$tmp_dir/agy" -C "$tmp_dir" antigravity
    run_as_user mv "$tmp_dir/antigravity" "$tmp_dir/agy"
  fi
  dir="$(get_user_home)/.local/bin"
  run_as_user mkdir -p "$dir"
  publish_file run_as_user "$tmp_dir/agy" "$dir/agy"
)

# ============================================================================
# Standalone GitHub releases (Codex, OpenCode, Pi)
# ============================================================================

# should_install calls this without arguments. The local agent name comes
# from install_release_agent. PATH may still point to an npm copy under NVM.
release_agent_installed_version() {
  local bin
  bin="$(get_user_home)/.local/bin/$agent"
  [[ -x "$bin" ]] || return 0
  run_as_user "$bin" --version | awk 'NR==1 {print $NF}'
}

release_agent_latest_version() {
  local tag
  tag=$(github_latest_version "$1") || return 1
  # Codex tags are rust-vX.Y.Z. should_install handles the remaining v.
  echo "${tag#rust-}"
}

release_agent_asset() {
  local platform arch
  platform=$(ai_platform) || return 1
  case "$1" in
  codex)
    case "$platform" in
    *-x64*) arch=x86_64 ;;
    *-arm64*) arch=aarch64 ;;
    esac
    case "$platform" in
    linux-*) echo "codex-$arch-unknown-linux-musl.tar.gz" ;;
    darwin-*) echo "codex-$arch-apple-darwin.tar.gz" ;;
    esac
    ;;
  opencode)
    # Older x64 processors need the baseline build, including on musl.
    case "$platform" in
    linux-x64*)
      if ! grep -qwi avx2 /proc/cpuinfo 2>/dev/null; then
        platform="${platform/x64/x64-baseline}"
      fi
      ;;
    darwin-x64)
      if [[ "$(sysctl -n hw.optional.avx2_0 2>/dev/null)" != 1 ]]; then
        platform=darwin-x64-baseline
      fi
      ;;
    esac
    case "$platform" in
    linux-*) echo "opencode-$platform.tar.gz" ;;
    darwin-*) echo "opencode-$platform.zip" ;;
    esac
    ;;
  pi) echo "pi-${platform%-musl}.tar.gz" ;;
  esac
}

install_release_agent() (
  local name="$1" agent="${1,,}" repo="$2" home tag asset url tmp_dir binary bundle
  should_install "$name" release_agent_installed_version release_agent_latest_version "$repo" || return 0

  home=$(get_user_home)
  tag=$(github_latest_version "$repo") || die "Could not resolve the latest $name release"
  asset=$(release_agent_asset "$agent") || die "No $name release for this platform"
  url="https://github.com/$repo/releases/download/$tag/$asset"
  tmp_dir=$(run_as_user mktemp -d)
  trap 'rm -rf "$tmp_dir"' EXIT
  download_file "$url" "$tmp_dir/$asset" run_as_user || die "Failed to download $name"
  verify_sha256 "$tmp_dir/$asset" "$(github_asset_sha256 "$url")"

  run_as_user mkdir -p "$home/.local/bin"
  if [[ "$asset" == *.zip ]]; then
    run_as_user unzip -q "$tmp_dir/$asset" -d "$tmp_dir"
  else
    run_as_user tar -xzf "$tmp_dir/$asset" -C "$tmp_dir"
  fi
  case "$agent" in
  codex) binary="${asset%.tar.gz}" ;;
  opencode) binary=opencode ;;
  pi)
    # Pi loads themes, native modules, and other assets next to its executable.
    [[ -x "$tmp_dir/pi/pi" && -f "$tmp_dir/pi/package.json" ]] ||
      die "Incomplete Pi release archive"
    bundle="$home/.local/share/pi/$tag"
    publish_tree run_as_user "$tmp_dir/pi" "$bundle" run_as_user "$bundle/pi" --version
    run_as_user ln -sfn "$bundle/pi" "$home/.local/bin/pi"
    return
    ;;
  esac
  publish_file run_as_user "$tmp_dir/$binary" "$home/.local/bin/$agent"
)

# ============================================================================
# Herdr
# ============================================================================

# ~/.local/bin, so `herdr update` can replace itself, or /usr/local/bin with
# --system-wide
herdr_dir() {
  if [[ "${CONFIG[SYSTEM_WIDE]}" == "true" ]]; then
    echo /usr/local/bin
  else
    echo "$(get_user_home)/.local/bin"
  fi
}

herdr_installed_version() {
  local bin
  bin="$(herdr_dir)/herdr"
  [[ -x "$bin" ]] || return 0
  run_as_user "$bin" --version | awk 'NR==1 {print $2}'
}

# Match Herdr's expand_tilde_path, including a bare ~. The target user's
# home can differ from the installer's HOME under sudo.
herdr_config_path() {
  local home="$1" path="$2"
  case "$path" in
  \~) path="$home" ;;
  \~/* | \~\\*) path="$home/${path:2}" ;;
  \~*) path="$home/${path:1}" ;;
  esac
  # Assign directly because command substitution strips trailing newlines.
  printf -v "$3" '%s' "$path"
}

# sudo and su can drop the overrides used to prepare the agent directories.
run_herdr_integration() {
  local home key value herdr_env=(env)
  home=$(get_user_home)
  for key in CLAUDE_CONFIG_DIR CODEX_HOME ANTIGRAVITY_CLI_CONFIG_DIR PI_CODING_AGENT_DIR; do
    if [[ -n "${!key:-}" ]]; then
      herdr_config_path "$home" "${!key}" value
      herdr_env+=("$key=$value")
    fi
  done
  run_as_user "${herdr_env[@]}" "$(herdr_dir)/herdr" integration "$@"
}

prepare_herdr() {
  if should_install Herdr herdr_installed_version github_latest_version herdrdev/herdr; then
    install_herdr
  fi
  [[ $# -gt 0 ]] || return 0

  # Status lists every supported target, including those without hooks yet.
  local status agent upgrade="install.sh --upgrade --ai-tools herdr ai"
  if [[ "${CONFIG[SYSTEM_WIDE]}" == true ]]; then
    upgrade+=" --system-wide"
  fi
  status=$(run_herdr_integration status) ||
    die "Cannot check Herdr integrations. Run $upgrade and retry."
  for agent in "$@"; do
    grep -q "^${agent}:" <<<"$status" ||
      die "Herdr does not support $agent. Run $upgrade and retry."
  done
}

install_herdr_integrations() {
  local home agent dir
  home=$(get_user_home)
  for agent in "$@"; do
    # Herdr expects these directories to exist before the first agent launch.
    case "$agent" in
    claude) dir="${CLAUDE_CONFIG_DIR:-$home/.claude}" ;;
    codex) dir="${CODEX_HOME:-$home/.codex}" ;;
    antigravity-cli) dir="${ANTIGRAVITY_CLI_CONFIG_DIR:-$home/.gemini/config}" ;;
    opencode) dir="$home/.config/opencode" ;;
    pi) dir="${PI_CODING_AGENT_DIR:-$home/.pi/agent}/extensions" ;;
    esac
    herdr_config_path "$home" "$dir" dir
    run_as_user mkdir -p "$dir"
    # A current hook file can still lack its registration in the agent's config.
    run_herdr_integration install "$agent" ||
      die "Failed to install the Herdr integration for $agent. Check 'herdr integration status' and try install.sh --upgrade ai."
  done
}

# Herdr publishes bare binaries and no checksum file, so this checks the
# digest GitHub computed when each was uploaded
install_herdr() (
  local asset tag url tmp_dir dir

  case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) asset=herdr-linux-x86_64 ;;
  Linux-aarch64 | Linux-arm64) asset=herdr-linux-aarch64 ;;
  Darwin-x86_64) asset=herdr-macos-x86_64 ;;
  Darwin-arm64) asset=herdr-macos-aarch64 ;;
  *) die "Unsupported platform for Herdr: $(uname -s) $(uname -m)" ;;
  esac

  tag=$(github_latest_version herdrdev/herdr) || die "Could not resolve the latest Herdr release"
  url="https://github.com/herdrdev/herdr/releases/download/${tag}/${asset}"
  debug "Herdr download URL: $url"

  tmp_dir=$(run_as_user mktemp -d)
  trap 'run_as_user rm -rf "$tmp_dir"' EXIT
  download_file "$url" "${tmp_dir}/herdr" run_as_user || die "Failed to download Herdr"
  verify_sha256 "${tmp_dir}/herdr" "$(github_asset_sha256 "$url")"

  dir=$(herdr_dir)
  if [[ "${CONFIG[SYSTEM_WIDE]}" == "true" ]]; then
    publish_file run_as_admin "${tmp_dir}/herdr" "${dir}/herdr"
  else
    run_as_user mkdir -p "$dir"
    publish_file run_as_user "${tmp_dir}/herdr" "${dir}/herdr"
  fi
)

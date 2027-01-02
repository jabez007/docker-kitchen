#!/bin/bash
# Survey mode reports missing tools without assuming every module was wanted.
doctor_result() {
  local status=$1
  if [[ "$status" == FAIL ]]; then
    if [[ "$MODE" == survey ]]; then
      status=WARN
    else
      failures=$((failures + 1))
    fi
  fi
  if [[ "$status" == WARN ]]; then warnings=$((warnings + 1)); fi
  printf '  %-4s  %s\n' "$status" "$2"
}

doctor_probe() {
  local label=$1
  shift
  if run_as_user "$@" </dev/null >/dev/null 2>&1; then
    doctor_result PASS "$label"
  else
    doctor_result FAIL "$label failed"
  fi
}

# Compare the selected executable with what a new shell would run. A second
# installation earlier on PATH is worth reporting even when both versions work.
doctor_path() {
  local name=$1 expected=$2 shell actual
  for shell in bash fish; do
    if [[ "$shell" == fish ]]; then
      command_exists fish || continue
      actual=$(run_as_user fish -c 'command -s "$argv[1]"' "$name" </dev/null 2>/dev/null) || actual=""
    else
      actual=$(run_as_user bash -ic 'type -P "$1"' _ "$name" </dev/null 2>/dev/null) || actual=""
    fi
    if [[ -z "$actual" ]]; then
      doctor_result WARN "$shell cannot find $name"
    elif [[ ! "$actual" -ef "$expected" ]]; then
      doctor_result WARN "$shell resolves $name to $actual instead of $expected"
    fi
  done
}

doctor_ai() {
  local tool bin name status=""
  if [[ " ${SELECTED_AI_TOOLS[*]} " == *" herdr "* && ${#SELECTED_AI_TOOLS[@]} -gt 1 ]]; then
    status=$(run_herdr_integration status </dev/null 2>/dev/null) || status=""
  fi
  for tool in "${SELECTED_AI_TOOLS[@]}"; do
    name=$tool
    if [[ "$tool" == antigravity-cli ]]; then name=agy; fi
    bin="$home/.local/bin/$name"
    if [[ "$tool" == herdr ]]; then bin="$(herdr_dir)/herdr"; fi
    doctor_probe "$name --version" "$bin" --version
    if [[ -x "$bin" ]]; then doctor_path "$name" "$bin"; fi
    if [[ "$tool" == pi && -x "$bin" ]]; then
      doctor_probe "Pi bundle" test -f "$(dirname "$(readlink -f "$bin")")/package.json"
    fi
    if [[ "$tool" != herdr && " ${SELECTED_AI_TOOLS[*]} " == *" herdr "* ]]; then
      if grep -q "^${tool}: current" <<<"$status"; then
        doctor_result PASS "Herdr integration for $tool"
      else
        doctor_result FAIL "Check herdr integration status for $tool"
      fi
    fi
  done
}

doctor_node() {
  local node
  if node=$(nvm_run 'nvm which default' </dev/null 2>/dev/null) && [[ -x "$node" ]]; then
    doctor_probe "NVM default Node" "$node" --version
    doctor_path node "$node"
  else
    doctor_result FAIL "NVM has no working default Node"
  fi
  if [[ -x "$home/.deno/bin/deno" ]]; then
    doctor_probe Deno "$home/.deno/bin/deno" --version
    doctor_path deno "$home/.deno/bin/deno"
  else
    doctor_probe Deno deno --version
  fi
}

run_doctor() {
  local home component tool failures=0 warnings=0
  home=$(get_user_home)
  for component in "${SELECTED_COMPONENTS[@]}"; do
    printf '%s\n' "$component"
    case "$component" in
    base)
      for tool in bash curl git rg jq; do doctor_probe "$tool" "$tool" --version; done
      doctor_probe unzip unzip -v
      ;;
    shell)
      for tool in fish starship atuin; do doctor_probe "$tool" "$tool" --version; done
      doctor_probe tmux tmux -V
      doctor_probe "Fish configuration syntax" fish -n "$home/.config/fish/config.fish"
      doctor_probe "Herdr tmux guard" grep -q 'not set -q HERDR_ENV' "$home/.config/fish/config.fish"
      ;;
    go)
      if [[ -x /usr/local/go/bin/go ]]; then
        doctor_probe Go env GOTOOLCHAIN=local /usr/local/go/bin/go version
        doctor_path go /usr/local/go/bin/go
      else
        doctor_probe Go env GOTOOLCHAIN=local go version
      fi
      ;;
    node) doctor_node ;;
    ai) doctor_ai ;;
    python)
      doctor_probe pyenv "$home/.pyenv/bin/pyenv" --version
      doctor_probe pyenv-virtualenv test -x "$home/.pyenv/plugins/pyenv-virtualenv/bin/pyenv-virtualenv"
      ;;
    editor)
      for tool in nvim lazygit btm; do doctor_probe "$tool" "$tool" --version; done
      ;;
    docker)
      doctor_probe Docker docker --version
      doctor_probe "Docker Compose" docker compose version
      ;;
    config)
      doctor_probe "Global Git configuration" git config --global --list
      if command_exists nvim; then doctor_probe "Neovim config" test -d "$home/.config/nvim"; fi
      ;;
    font)
      if [[ $(uname -s) == Darwin ]]; then
        doctor_probe "${CONFIG[NERD_FONT]}" brew list --cask "font-${CONFIG[NERD_FONT],,}-nerd-font"
      elif run_as_user fc-list : file 2>/dev/null | grep -F "$(nerd_font_dir)/" >/dev/null; then
        doctor_result PASS "${CONFIG[NERD_FONT]}"
      else
        doctor_result FAIL "Fontconfig cannot find ${CONFIG[NERD_FONT]}"
      fi
      ;;
    esac
  done
  printf '%s failures, %s warnings\n' "$failures" "$warnings"
  ((failures == 0))
}

#!/bin/bash
# Validate the full request before any component changes the machine.
selected_component() {
  [[ " ${SELECTED_COMPONENTS[*]} " == *" $1 "* ]]
}

validate_selection() {
  if selected_component ai; then
    parse_ai_tools
  fi
  if selected_component font; then
    [[ "${CONFIG[NERD_FONT]}" =~ ^[A-Za-z0-9-]+$ ]] || die "Invalid Nerd Font name: ${CONFIG[NERD_FONT]}"
  fi
}

# Check the nearest existing parent when the destination is new.
check_user_destination() {
  local dir=$1
  while [[ ! -e "$dir" && "$dir" != / ]]; do
    dir=${dir%/*}
    [[ -n "$dir" ]] || dir=/
  done
  [[ -d "$dir" ]] && run_as_user test -w "$dir" || die "Cannot write to $dir"
}

require_tools() {
  local tool
  for tool in "$@"; do
    if selected_component base && [[ "$tool" != tar ]]; then continue; fi
    command_exists "$tool" || die "Missing $tool. Install it before running setup."
  done
}

preflight_platform() {
  local component=$1 platform=$2
  case "$component" in
  ai) ai_platform >/dev/null ;;
  node | shell | editor)
    case "$platform" in
    Linux-x86_64 | Linux-aarch64 | Linux-arm64) ;;
    Darwin-x86_64 | Darwin-arm64)
      [[ "$component" != editor ]] || die "The editor component requires Linux Neovim releases"
      ;;
    *) die "Unsupported platform for $component: $platform" ;;
    esac
    ;;
  docker)
    case "$(get_package_manager)" in
    apt | dnf | pacman | brew) ;;
    *) die "No supported Docker package manager found" ;;
    esac
    ;;
  esac
}

preflight() {
  local pm platform component home admin=false packages=false
  pm=$(get_package_manager)
  platform=$(uname -s)-$(uname -m)
  home=$(get_user_home)
  for component in "${SELECTED_COMPONENTS[@]}"; do
    preflight_platform "$component" "$platform"
    case "$component" in
    base | docker) packages=true ;;
    shell)
      require_tools curl tar git
      check_user_destination "$home/.config/fish"
      packages=true
      ;;
    python)
      require_tools curl git
      check_user_destination "$home/.pyenv"
      packages=true
      ;;
    config)
      check_user_destination "$home"
      if ! command_exists git; then packages=true; fi
      ;;
    go | editor)
      require_tools curl tar
      admin=true
      ;;
    node)
      require_tools curl
      check_user_destination "$home/.nvm"
      check_user_destination "$home/.deno/bin"
      if [[ -n "$(missing_node_packages)" ]]; then packages=true; fi
      ;;
    ai)
      require_tools curl
      if [[ " ${SELECTED_AI_TOOLS[*]} " =~ ' '(codex|pi|opencode|antigravity-cli)' ' ]]; then require_tools tar; fi
      if [[ "${CONFIG[SYSTEM_WIDE]}" == true && " ${SELECTED_AI_TOOLS[*]} " == *" herdr "* ]]; then
        admin=true
      fi
      if [[ "${CONFIG[SYSTEM_WIDE]}" != true || "${SELECTED_AI_TOOLS[*]}" != herdr ]]; then
        check_user_destination "$home/.local/bin"
      fi
      ;;
    font)
      if [[ "$platform" == Darwin-* ]]; then
        command_exists brew || die "Installing fonts on macOS requires Homebrew"
      else
        require_tools curl tar
        if ! command_exists fc-cache || ! command_exists xz; then packages=true; fi
        if [[ "${CONFIG[SYSTEM_WIDE]}" == true ]]; then
          admin=true
        else
          check_user_destination "$home/.local/share/fonts"
        fi
      fi
      ;;
    esac
  done
  if [[ "$packages" == true ]]; then
    [[ "$pm" != unknown ]] || die "No supported package manager found"
    if [[ "$pm" != brew ]]; then admin=true; fi
  fi
  if [[ "$admin" == true && $EUID != 0 && "$USE_SUDO" != true ]]; then
    die "The selected components require root or sudo"
  fi
}

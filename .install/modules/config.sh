#!/bin/bash
# modules/config.sh - User configs installation

install_user_configs() {
  info "Installing user configurations..."

  # Ensure git is present before using or configuring it
  if ! command_exists git; then
    warn "Git not found – installing base dependencies"
    install_base_dependencies # guarantees git
  fi

  # Configure git with best practices
  setup_git_config

  if command_exists nvim; then
    install_astronvim_config
  else
    info "Neovim not installed, skipping AstroNvim config (install the 'editor' component first)"
  fi

  info "User configurations installed successfully"
}

git_default() {
  local status
  if run_as_user git config --global --includes --get "$1" >/dev/null; then
    debug "Keeping existing Git setting $1"
  else
    status=$?
    [[ $status == 1 ]] || die "Cannot read Git setting $1"
    run_as_user git config --global "$1" "$2"
  fi
}

setup_git_config() {
  info "Setting up git configuration with best practices..."

  # Core settings
  git_default init.defaultBranch main
  git_default core.autocrlf input
  git_default core.safecrlf true
  git_default pull.rebase true
  git_default push.default simple
  git_default fetch.prune true
  git_default rebase.autoStash true

  # Better diff and merge tools
  git_default diff.algorithm patience
  git_default merge.conflictstyle diff3
  git_default rerere.enabled true

  # Security and performance
  git_default transfer.fsckobjects true
  git_default fetch.fsckobjects true
  git_default receive.fsckObjects true

  # Better output formatting
  git_default color.ui auto
  git_default branch.sort -committerdate
  git_default tag.sort version:refname

  # Useful aliases
  git_default alias.st status
  git_default alias.co checkout
  git_default alias.br branch
  git_default alias.ci commit
  git_default alias.unstage 'reset HEAD --'
  git_default alias.last 'log -1 HEAD'
  git_default alias.visual '!gitk'
  git_default alias.lg "log --color --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(%cr) %C(bold blue)<%an>%Creset' --abbrev-commit"

  if [[ -n "${CONFIG[GIT_USER_NAME]:-}" ]]; then
    git_default user.name "${CONFIG[GIT_USER_NAME]}"
  elif ! run_as_user git config --global --includes --get user.name >/dev/null; then
    warn "Git user.name not configured. Use --git-name or set GIT_USER_NAME in setup.conf."
  fi
  if [[ -n "${CONFIG[GIT_USER_EMAIL]:-}" ]]; then
    git_default user.email "${CONFIG[GIT_USER_EMAIL]}"
  elif ! run_as_user git config --global --includes --get user.email >/dev/null; then
    warn "Git user.email not configured. Use --git-email or set GIT_USER_EMAIL in setup.conf."
  fi

  info "Git configuration setup completed"
}

install_astronvim_config() {
  info "Installing AstroNvim configuration..."

  local user_home
  user_home=$(get_user_home)

  local config_dir="${user_home}/.config/nvim"

  if [[ -d "$config_dir" ]]; then
    if [[ "${CONFIG[UPGRADE]}" != "true" ]]; then
      info "Neovim config directory exists, skipping AstroNvim setup"
    elif [[ -d "${config_dir}/.git" ]]; then
      # --ff-only leaves local commits or edits alone; fix those by hand
      info "Updating AstroNvim configuration..."
      run_as_user git -C "$config_dir" pull --ff-only ||
        warn "Couldn't fast-forward $config_dir; update it by hand"
    else
      warn "$config_dir has no .git (KEEP_GIT=false), so it can't be updated"
    fi
    return 0
  fi

  [[ -n "${CONFIG[ASTRONVIM_REPO]:-}" ]] ||
    die "CONFIG[ASTRONVIM_REPO] is empty – specify --astronvim-repo URL"

  run_as_user git clone --depth 1 "${CONFIG[ASTRONVIM_REPO]}" "$config_dir" ||
    die "Failed to clone AstroNvim config"

  if [[ "${CONFIG[KEEP_GIT]}" != "true" ]]; then
    run_as_user rm -rf "${config_dir}/.git"
  fi

  info "AstroNvim configuration installed"
}

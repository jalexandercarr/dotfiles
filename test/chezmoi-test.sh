#!/bin/bash
# chezmoi-test.sh - Test chezmoi dotfiles installation
# This script is designed to run inside a Docker container with the dotfiles repo mounted
#
# Usage: ./test/chezmoi-test.sh [--skip-packages]
#
# Options:
#   --skip-packages    Skip package installation checks (faster, for dotfiles-only testing)

set -uo pipefail

# Trap to show where script failed
trap 'echo "[ERROR] Script failed at line $LINENO with exit code $?"' ERR

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

SKIP_PACKAGES=false
FAILED_CHECKS=0
PASSED_CHECKS=0

# Parse arguments
for arg in "$@"; do
    case $arg in
        --skip-packages)
            SKIP_PACKAGES=true
            shift
            ;;
    esac
done

log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

check_pass() {
    echo -e "${GREEN}[PASS]${NC} $1"
    ((PASSED_CHECKS++))
}

check_fail() {
    echo -e "${RED}[FAIL]${NC} $1"
    ((FAILED_CHECKS++))
}

# Check if a file exists
check_file() {
    local file="$1"
    local description="${2:-$file}"
    if [[ -f "$file" ]]; then
        check_pass "$description exists"
        return 0
    else
        check_fail "$description does not exist"
        return 1
    fi
}

# Check if a directory exists
check_dir() {
    local dir="$1"
    local description="${2:-$dir}"
    if [[ -d "$dir" ]]; then
        check_pass "$description exists"
        return 0
    else
        check_fail "$description does not exist"
        return 1
    fi
}

# Check if a command exists
check_command() {
    local cmd="$1"
    local description="${2:-$cmd}"
    if command -v "$cmd" &>/dev/null; then
        check_pass "$description is installed"
        return 0
    else
        check_fail "$description is not installed"
        return 1
    fi
}

# Check if a file contains a string
check_file_contains() {
    local file="$1"
    local pattern="$2"
    local description="${3:-$file contains $pattern}"
    if [[ -f "$file" ]] && grep -q "$pattern" "$file"; then
        check_pass "$description"
        return 0
    else
        check_fail "$description"
        return 1
    fi
}

# ============================================================================
# SETUP
# ============================================================================

log_info "Starting chezmoi dotfiles test..."
log_info "Running as user: $(whoami)"
log_info "Home directory: $HOME"

# Ensure we're in the dotfiles directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES_DIR="$(dirname "$SCRIPT_DIR")"
log_info "Dotfiles directory: $DOTFILES_DIR"

# ============================================================================
# INSTALL CHEZMOI
# ============================================================================

# Pinned so test results don't shift under a new chezmoi release; bumped by Renovate
CHEZMOI_VERSION="2.74.1"

log_info "Installing chezmoi..."
if ! command -v chezmoi &>/dev/null; then
    sh -c "$(curl -fsLS get.chezmoi.io)" -- -b "$HOME/.local/bin" -t "v${CHEZMOI_VERSION}"
    export PATH="$HOME/.local/bin:$PATH"
fi
check_command chezmoi "chezmoi"

# ============================================================================
# CONFIGURE CHEZMOI
# ============================================================================

log_info "Configuring chezmoi..."

# Create chezmoi config directory
mkdir -p "$HOME/.config/chezmoi"

# Create test configuration
# Enable packages that can be tested in a container (docker and fonts are excluded)
cat > "$HOME/.config/chezmoi/chezmoi.yaml" << 'EOF'
data:
  name: "Test User"
  email: "test@example.com"
  githubUsername: "testuser"
  sshSigningKey: "~/.ssh/id_ed25519.pub"
  generateSshKey: true
  sshKeyName: "id_github_test"
  packages:
    devtools: true
    docker: false
    go: true
    kubernetes: true
    node: true
    neovim: true
    python: true
  addons:
    fonts: false
    motd: true
    ai: true
    claudeProvider: "claude"
    vscode: true
    obsidian: true
EOF

check_file "$HOME/.config/chezmoi/chezmoi.yaml" "chezmoi config"

# ============================================================================
# SEED OLD SYSTEM MOTD FILES
# ============================================================================
# Files the old run_onchange_install-motd.sh created, so the check after apply
# proves run_once_cleanup-system-motd.sh removes them.
# TEMPORARY: remove along with run_once_cleanup-system-motd.sh.

OLD_DYNAMIC_MOTD=/etc/update-motd.d/99-custom-motd
OLD_STATIC_MOTD_SCRIPT="$HOME/.local/bin/motd-static"
mkdir -p "$HOME/.local/bin"
printf '#!/bin/bash\n# motd-static - Display lightweight message of the day with system info only\n' > "$OLD_STATIC_MOTD_SCRIPT"
if sudo -n mkdir -p /etc/update-motd.d 2>/dev/null; then
    printf '#!/bin/bash\n# motd - Display dynamic message of the day with live system stats\n' |
        sudo -n tee "$OLD_DYNAMIC_MOTD" >/dev/null
fi

# ============================================================================
# INITIALIZE CHEZMOI WITH LOCAL SOURCE
# ============================================================================

log_info "Initializing chezmoi with local dotfiles..."

# Copy dotfiles to chezmoi source directory
mkdir -p "$HOME/.local/share/chezmoi"
cp -r "$DOTFILES_DIR"/* "$HOME/.local/share/chezmoi/"
# Copy hidden files (like .chezmoiroot) - use find to avoid issues with globs
find "$DOTFILES_DIR" -maxdepth 1 -name ".*" -type f ! -name ".git*" -exec cp {} "$HOME/.local/share/chezmoi/" \; 2>/dev/null || true

check_dir "$HOME/.local/share/chezmoi" "chezmoi source directory"
check_dir "$HOME/.local/share/chezmoi/home" "chezmoi home directory"

# ============================================================================
# APPLY CHEZMOI
# ============================================================================

log_info "Applying chezmoi configuration..."
chezmoi apply --force --verbose --keep-going || log_warn "Some scripts failed during chezmoi apply"

# Source .profile now that it's installed — sets up PATH for the rest of this script
# shellcheck disable=SC1090
. "$HOME/.profile" 2>/dev/null || true

# ============================================================================
# VERIFY DOTFILES
# ============================================================================

log_info "Verifying dotfiles installation..."

# Shell configuration files
check_file "$HOME/.bashrc" "bashrc"
check_file "$HOME/.zshrc" "zshrc"
check_file "$HOME/.profile" "profile"
check_file "$HOME/.zprofile" "zprofile"
check_file "$HOME/.zshenv" "zshenv"

# Git configuration
check_file "$HOME/.gitconfig" "gitconfig"
check_file_contains "$HOME/.gitconfig" "Test User" "gitconfig contains user name"
check_file_contains "$HOME/.gitconfig" "test@example.com" "gitconfig contains user email"

# No URL rewrite: https:// and ssh:// clones should both work unmodified.
# Read the rendered ~/.gitconfig directly (-f), not the ambient config for
# the test script's cwd, and anchor to the "url." section specifically — an
# unanchored `--get-regexp url` also matches legitimate keys like
# remote.origin.url.
if git config -f "$HOME/.gitconfig" --get-regexp '^url\.' >/dev/null 2>&1; then
    check_fail "gitconfig has no url.*.insteadof rewrite"
else
    check_pass "gitconfig has no url.*.insteadof rewrite"
fi

# SSH key bootstrap (prompt-gated: generateSshKey/sshKeyName in the test config above)
check_file "$HOME/.ssh/id_github_test" "SSH private key"
check_file "$HOME/.ssh/id_github_test.pub" "SSH public key"
check_file_contains "$HOME/.ssh/config" "Host github.com" "ssh config has a github.com block"
if [[ "$(stat -c '%a' "$HOME/.ssh" 2>/dev/null || stat -f '%Lp' "$HOME/.ssh")" == "700" ]]; then
    check_pass "~/.ssh is mode 700"
else
    check_fail "~/.ssh is mode 700"
fi
if [[ "$(stat -c '%a' "$HOME/.ssh/id_github_test" 2>/dev/null || stat -f '%Lp' "$HOME/.ssh/id_github_test")" == "600" ]]; then
    check_pass "SSH private key is mode 600"
else
    check_fail "SSH private key is mode 600"
fi
# Running the script a second time must not duplicate the managed github.com
# block or replace the key. `chezmoi apply` won't re-run a run_once_ script
# whose content is unchanged, so render and execute it directly instead.
ssh_key_before="$(cat "$HOME/.ssh/id_github_test.pub" 2>/dev/null)"
if chezmoi execute-template < "$(chezmoi source-path)/run_once_setup-ssh.sh.tmpl" | bash; then
    check_pass "SSH setup script re-runs cleanly"
else
    check_fail "SSH setup script re-runs cleanly"
fi
if [[ "$(grep -c 'github.com (managed by chezmoi)' "$HOME/.ssh/config")" == "1" ]]; then
    check_pass "SSH config block is not duplicated on re-run"
else
    check_fail "SSH config block is not duplicated on re-run"
fi
if [[ -n "$ssh_key_before" && "$(cat "$HOME/.ssh/id_github_test.pub")" == "$ssh_key_before" ]]; then
    check_pass "SSH key is not regenerated on re-run"
else
    check_fail "SSH key is not regenerated on re-run"
fi
unset ssh_key_before

# Neovim configuration
check_file "$HOME/.config/nvim/init.vim" "nvim init.vim"
check_dir "$HOME/.config/nvim" "nvim config directory"
check_dir "$HOME/.local/share/nvim/site/autoload" "nvim autoload directory"
check_file "$HOME/.local/share/nvim/site/autoload/plug.vim" "vim-plug plugin manager"
check_file "$HOME/.local/bin/nvim" "nvim symlink at ~/.local/bin"

# Shell aliases and completions
check_file "$HOME/.aliases" "aliases"
check_file "$HOME/.bash_completion" "bash_completion"
check_file "$HOME/.zsh_completion" "zsh_completion"

# npm configuration
check_file "$HOME/.npmrc" "npmrc"
check_file_contains "$HOME/.npmrc" "min-release-age=7" "npmrc has min-release-age=7"

# Claude Code configuration
check_file "$HOME/.claude/CLAUDE.md"                    "Claude CLAUDE.md"
check_file "$HOME/.claude/settings.json"                "Claude settings.json"
check_file "$HOME/.config/ccstatusline/settings.json"   "ccstatusline settings.json"

# Obsidian vaults — personal
check_dir  "$HOME/vaults/personal/.obsidian"                                      "personal vault .obsidian dir"
check_file "$HOME/vaults/personal/.obsidian/community-plugins.json"               "personal community-plugins.json"
check_file "$HOME/vaults/personal/home.md"                                        "personal home.md"
check_file "$HOME/vaults/personal/templates/daily.md"                             "personal daily template"
check_file "$HOME/vaults/personal/templates/meeting.md"                           "personal meeting template"
check_file "$HOME/vaults/personal/templates/notecard.md"                          "personal notecard template"
check_file "$HOME/vaults/personal/bases/daily.base"                               "personal daily base"
check_file "$HOME/vaults/personal/bases/meetings.base"                            "personal meetings base"
check_file "$HOME/vaults/personal/bases/ai-review.base"                          "personal ai-review base"
check_dir  "$HOME/vaults/personal/notes/daily"                                   "personal daily notes dir"
check_dir  "$HOME/vaults/personal/notes/meetings"                                 "personal meeting notes dir"
check_dir  "$HOME/vaults/personal/boards/notecards"                               "personal notecards board dir"
check_dir  "$HOME/vaults/personal/ai/inbox"                                       "personal ai inbox dir"
check_dir  "$HOME/vaults/personal/ai/meetings"                                    "personal ai meetings dir"
check_dir  "$HOME/vaults/personal/ai/transcripts"                                 "personal ai transcripts dir"
# Obsidian vaults — libdex
check_dir  "$HOME/vaults/libdex/.obsidian"                                        "libdex vault .obsidian dir"
check_file "$HOME/vaults/libdex/.obsidian/community-plugins.json"                 "libdex community-plugins.json"
check_file "$HOME/vaults/libdex/CLAUDE.md"                                        "libdex CLAUDE.md"
check_dir  "$HOME/vaults/libdex/wiki"                                             "libdex wiki dir"
check_dir  "$HOME/vaults/libdex/inbox"                                            "libdex inbox dir"
# Verify user notes alongside managed files are not removed on re-apply
touch "$HOME/vaults/personal/My Note.md"
chezmoi apply --force --keep-going >/dev/null 2>&1 || true
check_file "$HOME/vaults/personal/My Note.md"                                     "user note preserved after re-apply"

# ============================================================================
# VERIFY PACKAGE INSTALLATIONS (if not skipped)
# ============================================================================

if [[ "$SKIP_PACKAGES" == "false" ]]; then
    log_info "Verifying package installations..."

    # Devtools - check for git, make, and tmux
    if command -v git &>/dev/null && command -v make &>/dev/null && command -v tmux &>/dev/null; then
        check_pass "Devtools installed (git, make, tmux)"
    else
        check_fail "Devtools not fully installed"
    fi

    # Go installation (via goenv) — PATH provided by .profile sourced above
    if command -v go &>/dev/null; then
        check_pass "Go is installed ($(go version 2>/dev/null | head -c 30)...)"
    else
        check_fail "Go is not installed"
    fi

    # Node.js (via NVM)
    if [[ -d "$HOME/.nvm" ]]; then
        check_pass "NVM directory exists"
        if command -v node &>/dev/null; then
            check_pass "node is installed ($(node --version 2>/dev/null))"
        else
            check_fail "node is not on PATH"
        fi
        if command -v npm &>/dev/null; then
            check_pass "npm is installed ($(npm --version 2>/dev/null))"
        else
            check_fail "npm is not on PATH"
        fi
    else
        check_fail "NVM directory does not exist"
    fi

    # Python installation (via pyenv) — PATH provided by .profile sourced above
    if command -v python3 &>/dev/null || command -v python &>/dev/null; then
        check_pass "Python is installed ($(python3 --version 2>/dev/null || python --version 2>/dev/null))"
    else
        check_fail "Python is not installed"
    fi

    # Kubernetes tools — installed via .chezmoiexternal.yaml.tmpl into
    # ~/.local, no sudo, no /usr/local/bin collisions
    check_file "$HOME/.local/bin/kubectl" "kubectl binary at ~/.local/bin"
    if command -v kubectl &>/dev/null; then
        check_pass "kubectl is installed"
    else
        check_fail "kubectl is not installed"
    fi

    check_file "$HOME/.local/bin/kind" "kind binary at ~/.local/bin"
    if command -v kind &>/dev/null; then
        check_pass "kind is installed"
    else
        check_fail "kind is not installed"
    fi

    check_file "$HOME/.local/bin/kubectx" "kubectx symlink at ~/.local/bin"
    check_file "$HOME/.local/kubectx/completion/kubectx.bash" "kubectx bash completion"
    if command -v kubectx &>/dev/null; then
        check_pass "kubectx is installed"
    else
        check_fail "kubectx is not installed"
    fi

    # MOTD dynamic script
    if [[ -f "$HOME/.local/bin/motd" ]]; then
        check_pass "MOTD script exists at ~/.local/bin/motd"
        if [[ -x "$HOME/.local/bin/motd" ]]; then
            check_pass "MOTD script is executable"
        else
            check_fail "MOTD script is not executable"
        fi
    else
        check_fail "MOTD script not found at ~/.local/bin/motd"
    fi

    # MOTD behavior: cache, background refresh, and the user line
    if "$DOTFILES_DIR/test/motd-test.sh" "$HOME/.local/bin/motd"; then
        check_pass "motd tests pass against the installed script"
    else
        check_fail "motd tests failed against the installed script"
    fi

    # MOTD runs from interactive login shells only, so scp/rsync stay clean
    if bash -lic 'true' 2>/dev/null | grep -q "User.*$(id -un)"; then
        check_pass "MOTD shows the logged-in user in an interactive login shell"
    else
        check_fail "MOTD missing or showing the wrong user in an interactive login shell"
    fi
    if [[ -z "$(bash -lc 'true' 2>/dev/null)" ]]; then
        check_pass "MOTD is silent in non-interactive login shells"
    else
        check_fail "MOTD prints in non-interactive login shells (breaks scp/rsync)"
    fi
    if [[ -z "$(env TMUX=test bash -lic 'true' 2>/dev/null)" ]]; then
        check_pass "MOTD is skipped inside tmux"
    else
        check_fail "MOTD prints inside tmux"
    fi

    # Old system-wide MOTD removed by run_once_cleanup-system-motd.sh
    # TEMPORARY: remove along with that script.
    if [[ ! -e "$OLD_DYNAMIC_MOTD" ]]; then
        check_pass "Old $OLD_DYNAMIC_MOTD removed"
    else
        check_fail "Old $OLD_DYNAMIC_MOTD still present"
    fi
    if [[ ! -e "$OLD_STATIC_MOTD_SCRIPT" ]]; then
        check_pass "Old motd-static script removed"
    else
        check_fail "Old motd-static script still present"
    fi

    # VSCode configuration
    VSCODE_CONFIG_DIR="$HOME/.config/Code/User"
    check_dir "$VSCODE_CONFIG_DIR" "VSCode config directory"
    check_file "$VSCODE_CONFIG_DIR/settings.json" "VSCode settings.json"
    check_file "$VSCODE_CONFIG_DIR/keybindings.json" "VSCode keybindings.json"
else
    log_info "Skipping package installation checks (--skip-packages)"
fi

# ============================================================================
# VERIFY PATH CONFIGURATION
# ============================================================================

log_info "Verifying PATH configuration for bash and zsh..."

# Helper: run a command in a clean bash subshell with only .profile sourced,
# simulating a login non-interactive shell (e.g. bash -l script.sh, cron, ssh).
_check_bash_profile_path() {
    local cmd="$1"
    local desc="$2"
    local result
    result=$(bash -c '. ~/.profile 2>/dev/null && '"$cmd" 2>/dev/null)
    if [[ -n "$result" ]]; then
        check_pass "$desc on PATH after sourcing .profile (bash)"
    else
        check_fail "$desc not on PATH after sourcing .profile (bash)"
    fi
}

# ~/.local/bin must be on PATH from .profile
if bash -c '. ~/.profile 2>/dev/null && echo "$PATH"' 2>/dev/null | grep -q "$HOME/.local/bin"; then
    check_pass ".profile adds ~/.local/bin to PATH"
else
    check_fail ".profile does not add ~/.local/bin to PATH"
fi

# NVM: node and npm reachable via default alias path in .profile
if [[ -d "$HOME/.nvm" ]]; then
    _check_bash_profile_path "command -v node" "node"
    _check_bash_profile_path "command -v npm" "npm"

    # NVM shell function must be loaded in interactive bash (.bashrc sources nvm.sh)
    _nvm_ver=$(bash -i -c 'nvm --version' 2>/dev/null)
    if [[ -n "$_nvm_ver" ]]; then
        check_pass "NVM is functional in interactive bash (v${_nvm_ver})"
    else
        check_fail "NVM is not functional in interactive bash (.bashrc may not load nvm.sh)"
    fi
    unset _nvm_ver
fi

# goenv: go reachable via shims added by .profile
if [[ -d "$HOME/.goenv" ]]; then
    _check_bash_profile_path "command -v go" "go"
fi

# pyenv: python3 reachable via shims added by .profile
if [[ -d "$HOME/.pyenv" ]]; then
    _check_bash_profile_path "command -v python3" "python3"
fi

unset -f _check_bash_profile_path

# Non-login bash must load .profile exactly once via .bashrc. `env -i` drops the
# PROFILE_LOADED this script inherited, and the SSH variables make bash and zsh
# treat a non-interactive command as they do under sshd.
_clean_env=(env -i "HOME=$HOME" "PATH=/usr/local/bin:/usr/bin:/bin" TERM=dumb)
_ssh_env=("${_clean_env[@]}" "SSH_CLIENT=127.0.0.1 1 22" "SSH_CONNECTION=127.0.0.1 1 127.0.0.1 22")
_print_env='printf "PATH=:%s:\nEDITOR=%s\n" "$PATH" "${EDITOR-}"'

# Asserts that output of $_print_env shows .profile was loaded exactly once
_check_profile_loaded_once() {
    local output="$1"
    local desc="$2"
    local count
    count=$(sed -n 's/^PATH=//p' <<< "$output" | tr ':' '\n' | grep -cFx "$HOME/.local/bin" || true)
    if [[ "$count" -eq 1 ]] && grep -q '^EDITOR=.' <<< "$output"; then
        check_pass ".profile loaded once in $desc"
    else
        check_fail ".profile not loaded exactly once in $desc (~/.local/bin on PATH $count times)"
    fi
}

_check_profile_loaded_once "$("${_ssh_env[@]}" bash -c "$_print_env" 2>/dev/null)" \
    "non-interactive bash over SSH"
_check_profile_loaded_once "$("${_clean_env[@]}" bash -i -c "$_print_env" 2>/dev/null)" \
    "interactive non-login bash"
_check_profile_loaded_once "$("${_clean_env[@]}" bash -l -c "$_print_env" 2>/dev/null)" \
    "non-interactive login bash"
_check_profile_loaded_once "$("${_clean_env[@]}" bash -l -i -c "$_print_env" 2>/dev/null)" \
    "interactive login bash"

# A parent shell that loaded .profile must stop child shells from reloading it
_check_profile_loaded_once \
    "$("${_ssh_env[@]}" bash -c '. "$HOME/.bashrc"; '"$_print_env" 2>/dev/null)" \
    "bash that sources .bashrc again"

# A .env that prints and reads stdin must not disturb a remote command's data
# channel, and its exports must still apply. Uses a scratch HOME so the real
# ~/.env is left alone.
_env_home=$(mktemp -d)
cp "$HOME/.profile" "$HOME/.bashrc" "$HOME/.zshenv" "$_env_home/"
cat > "$_env_home/.env" << 'EOF'
echo "noise from .env"
read -r _discarded
export ENV_MARKER=set
EOF
_check_env_isolated() {
    local shell="$1"
    local output
    output=$(echo payload | "${_ssh_env[@]}" "HOME=$_env_home" "$shell" -c 'echo "$(cat):$ENV_MARKER"' 2>/dev/null || true)
    if [[ "$output" == "payload:set" ]]; then
        check_pass ".env applies without touching stdin/stdout in $shell over SSH"
    else
        check_fail ".env disturbed stdin/stdout or was not loaded in $shell over SSH (got: $output)"
    fi
}
_check_env_isolated bash

# A login shell inside another re-runs .profile; PATH and LS_COLORS must not
# collect repeated entries
_print_lists='printf "%s\n%s\n" "$PATH" "${LS_COLORS-}"'
_check_no_repeats() {
    local output="$1"
    local desc="$2"
    local repeated
    repeated=$(tr ':' '\n' <<< "$output" | grep -v '^$' | sort | uniq -d | tr '\n' ' ')
    if [[ -n "$output" && -z "$repeated" ]]; then
        check_pass "No repeated PATH or LS_COLORS entries in $desc"
    else
        check_fail "Repeated PATH or LS_COLORS entries in $desc: ${repeated:-<no output>}"
    fi
}
_check_no_repeats "$("${_clean_env[@]}" bash -l -c 'bash -l -c "$1"' _ "$_print_lists" 2>/dev/null)" \
    "nested login bash"

# zsh PATH checks (if zsh is available)
if command -v zsh &>/dev/null; then
    # Interactive zsh sources .zshrc → NVM is loaded
    if [[ -d "$HOME/.nvm" ]]; then
        _zsh_node=$(zsh -i -c 'command -v node' 2>/dev/null)
        if [[ -n "$_zsh_node" ]]; then
            check_pass "node is on PATH in interactive zsh"
        else
            check_fail "node is not on PATH in interactive zsh (.zshrc may not load NVM)"
        fi
        unset _zsh_node
    fi

    # Interactive zsh must load .profile exactly once, whether via .zshrc
    # (non-login), .zprofile (login), or a parent bash
    _check_profile_loaded_once "$("${_clean_env[@]}" zsh -i -c "$_print_env" 2>/dev/null)" \
        "interactive non-login zsh"
    _check_profile_loaded_once "$("${_clean_env[@]}" zsh -l -i -c "$_print_env" 2>/dev/null)" \
        "interactive login zsh"
    _check_profile_loaded_once \
        "$("${_clean_env[@]}" bash -l -c 'zsh -i -c "$1"' _ "$_print_env" 2>/dev/null)" \
        "interactive zsh started from login bash"

    # Remote commands load .profile via .zshenv; other non-interactive zsh skips it
    _check_profile_loaded_once "$("${_ssh_env[@]}" zsh -c "$_print_env" 2>/dev/null)" \
        "non-interactive zsh over SSH"
    _check_profile_loaded_once "$("${_ssh_env[@]}" zsh -l -c "$_print_env" 2>/dev/null)" \
        "non-interactive login zsh over SSH"
    _check_profile_loaded_once "$("${_ssh_env[@]}" zsh -l -i -c "$_print_env" 2>/dev/null)" \
        "interactive login zsh over SSH"
    _check_profile_loaded_once \
        "$("${_ssh_env[@]}" zsh -c 'zsh -c "$1"' _ "$_print_env" 2>/dev/null)" \
        "zsh script run by a remote command"
    if [[ -z "$("${_clean_env[@]}" zsh -c 'echo "${PROFILE_LOADED-}"' 2>/dev/null)" ]]; then
        check_pass "Local non-interactive zsh does not load .profile"
    else
        check_fail "Local non-interactive zsh loads .profile"
    fi
    _check_env_isolated zsh

    # zsh keeps a PS1 exported by a parent shell even when non-interactive, so
    # .profile must detect interactive shells from $- instead
    if [[ -d "$HOME/.nvm" ]]; then
        if "${_clean_env[@]}" 'PS1=$ ' zsh -l -c '[[ ":$PATH:" == *"/.nvm/versions/node/"* ]]' 2>/dev/null; then
            check_pass "node is on PATH in non-interactive login zsh with an exported PS1"
        else
            check_fail "node is not on PATH in non-interactive login zsh with an exported PS1"
        fi
    fi
    _check_no_repeats "$("${_clean_env[@]}" zsh -l -c 'zsh -l -c "$1"' _ "$_print_lists" 2>/dev/null)" \
        "nested login zsh"

    # Login zsh sources .zprofile → .profile → goenv/pyenv shims are on PATH
    if [[ -d "$HOME/.goenv" ]]; then
        _zsh_go=$(zsh -l -c 'command -v go' 2>/dev/null)
        if [[ -n "$_zsh_go" ]]; then
            check_pass "go is on PATH in login zsh"
        else
            check_fail "go is not on PATH in login zsh (.zprofile/.profile may not add goenv shims)"
        fi
        unset _zsh_go
    fi

    if [[ -d "$HOME/.pyenv" ]]; then
        _zsh_py=$(zsh -l -c 'command -v python3' 2>/dev/null)
        if [[ -n "$_zsh_py" ]]; then
            check_pass "python3 is on PATH in login zsh"
        else
            check_fail "python3 is not on PATH in login zsh (.zprofile/.profile may not add pyenv shims)"
        fi
        unset _zsh_py
    fi
else
    log_warn "zsh not installed — skipping zsh PATH checks"
fi

rm -rf "$_env_home"
unset -f _check_profile_loaded_once _check_env_isolated _check_no_repeats
unset _clean_env _ssh_env _print_env _env_home _print_lists

# ============================================================================
# SUMMARY
# ============================================================================

echo ""
echo "============================================="
echo "  Test Summary"
echo "============================================="
echo -e "  ${GREEN}Passed:${NC} $PASSED_CHECKS"
echo -e "  ${RED}Failed:${NC} $FAILED_CHECKS"
echo "============================================="

if [[ $FAILED_CHECKS -gt 0 ]]; then
    log_error "Some checks failed!"
    exit 1
else
    log_info "All checks passed!"
    exit 0
fi

# Packages

Each package is prompted during `chezmoi init` and re-runs automatically when its install script changes.

## devtools

Core development tools and build utilities.

| Platform | Packages |
|----------|----------|
| macOS | git, gnu-tar, gnu-sed, bash-completion, pkg-config, openssh, fzf, tmux |
| Debian/Ubuntu | build-essential, libssl-dev, make, git, g++, curl, bash-completion, pkg-config, openssh-client, fzf, tmux |
| Fedora | @development-tools, openssl-devel, make, git, gcc-c++, curl, bash-completion, fzf, tmux |
| RHEL/CentOS | "Development Tools" group, openssl-devel, make, git, gcc-c++, curl, bash-completion, fzf, tmux |
| Arch | base-devel, openssl, make, git, gcc, curl, bash-completion, openssh, fzf, tmux |

## neovim

- Neovim (pre-built binary via `.chezmoiexternal.yaml.tmpl`, symlinked onto `~/.local/bin`, no sudo)
- vim-plug plugin manager
- Plugins auto-installed on first launch: LSP, completion, gitsigns, lualine, nvim-tree, which-key

## docker

| Platform | Method |
|----------|--------|
| macOS | Docker Desktop (Homebrew cask) |
| Debian/Ubuntu | Docker CE + CLI + containerd + buildx + compose (official repo) |
| Fedora / RHEL / CentOS | Docker CE + CLI + containerd (official repo) |
| Arch | docker |

## go

- goenv (Go version manager)
- Go installed and managed via goenv

## kubernetes

kind, kubectl, kubectx, and kubens are all installed via `.chezmoiexternal.yaml.tmpl` —
pinned binaries downloaded straight into `~/.local/bin` (kubectx/kubens are symlinked from
`~/.local/kubectx`), no sudo, on every platform.

## node

- NVM (Node Version Manager)
- Node.js installed and managed via NVM

## python

- pyenv + pyenv-virtualenv
- Python built from source via pyenv

## fonts

FiraMono Nerd Font (.otf/.ttf) installed to the system font directory.

## motd

Custom message of the day showing the logged-in user, OS, memory, disk, IP address, uptime, available package updates, and chezmoi status.

- Runs from `~/.profile` for interactive login shells (local terminals and SSH), so it shows the user who logged in. Run `motd` any time to see it again.
- Skipped inside tmux, and when `~/.hushlogin` exists.
- Live stats are gathered on every run. The slow checks — package updates (`apt`, `dnf`/`yum`, `brew`) and chezmoi upstream changes — are cached in `~/.cache/motd/` and refreshed in the background when older than 6 hours (updates) or 1 hour (chezmoi), so a login never waits on the network. Each line shows how old its result is. Run `motd --refresh` to refresh them now.
- The chezmoi check only fetches; it never pulls or applies.

Earlier versions installed into `/etc/update-motd.d/` or `/etc/motd`, which ran as root and showed the wrong user. A one-time script (`run_once_cleanup-system-motd.sh`) removes those files; without passwordless sudo it prints the commands to run instead.

## vscode

Copies settings, keybindings, and extensions list to the VS Code user directory. Installs extensions automatically if `code` CLI is available.

| Platform | Path |
|----------|------|
| macOS | `~/Library/Application Support/Code/User/` |
| Linux | `~/.config/Code/User/` |

## obsidian

Scaffolds two Obsidian vaults at `~/vaults/`:

| Vault | Purpose |
|-------|---------|
| `personal` | Personal notes, meeting notes, AI inbox workflow |
| `libdex` | Reference library and knowledge base |

Each vault includes pre-configured `.obsidian/` settings (plugins, appearance, hotkeys) and a `help/` directory with usage documentation.

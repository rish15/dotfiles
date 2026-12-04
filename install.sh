#!/usr/bin/env bash
# Rishu's Hyprland dotfiles installer (CachyOS / Arch)
#
# Fresh machine:
#   bash <(curl -fsSL https://raw.githubusercontent.com/rish15/dotfiles/main/install.sh)
# Already cloned:
#   ~/dotfiles/install.sh [--no-pkgs] [--dry-run]
#
# Safe to re-run: existing configs are backed up once, then symlinked.

set -euo pipefail

REPO_URL="${REPO_URL:-https://github.com/rish15/dotfiles.git}"
DOTFILES="${DOTFILES:-$HOME/dotfiles}"
BACKUP="$HOME/.dotfiles-backup/$(date +%Y%m%d-%H%M%S)"

INSTALL_PKGS=1
DRY=0
for arg in "$@"; do
    case "$arg" in
        --no-pkgs) INSTALL_PKGS=0 ;;
        --dry-run) DRY=1 ;;
        -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
        *) echo "unknown flag: $arg"; exit 1 ;;
    esac
done

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*"; }
run()  { if [[ $DRY == 1 ]]; then echo "  [dry] $*"; else "$@"; fi; }

PKGS=(
    # compositor + session
    hyprland hypridle hyprlock xdg-desktop-portal-hyprland polkit-kde-agent
    # bar / launcher / notifications / terminal
    waybar rofi-wayland swaync alacritty
    # wallpaper, clipboard, screenshots
    swaybg cliphist wl-clipboard grim slurp flameshot
    # fingerprint (lock screen / sudo) + its popup
    fprintd zenity
    # key remapping (Caps Lock -> Shift)
    keyd
    # night light, brightness, audio, media, network, bluetooth
    gammastep brightnessctl pipewire wireplumber pavucontrol playerctl
    network-manager-applet bluez bluez-utils blueman
    # bar helpers
    jq socat libnotify pacman-contrib btop git
    # calendar popup (click the date / Super+C)
    yad
    # desktop widget (clock + calendar on the wallpaper)
    python-gobject gtk3 gtk-layer-shell
    # office suite (Writer, Calc, Impress) + English spellcheck
    libreoffice-fresh hunspell hunspell-en_us
    # shell prompt
    zsh starship
    # editor (node: coc/prettier, rg: :Rg, go: vim-go, tree-sitter-cli+gcc: parsers)
    neovim curl ripgrep nodejs npm go tree-sitter-cli gcc
    # secrets (sops.nvim)
    sops age
    # theme: GTK, icons, Qt, fonts
    adw-gtk-theme papirus-icon-theme qt6ct ttf-jetbrains-mono-nerd noto-fonts noto-fonts-emoji
)

# 1. Clone (or update) the repo when run via curl
if [[ ! -d "$DOTFILES/.git" ]]; then
    command -v git >/dev/null || run sudo pacman -S --needed --noconfirm git
    log "Cloning $REPO_URL -> $DOTFILES"
    run git clone "$REPO_URL" "$DOTFILES"
else
    log "Updating $DOTFILES"
    run git -C "$DOTFILES" pull -q --ff-only 2>/dev/null || warn "git pull failed, using local copy"
fi

# 2. Packages
if [[ $INSTALL_PKGS == 1 ]]; then
    command -v pacman >/dev/null || { warn "pacman not found — use --no-pkgs on non-Arch"; exit 1; }

    # 2a. bootstrap: build tools + AUR helper (CachyOS ships paru in its repos)
    log "Bootstrapping base-devel, git, usbutils, paru"
    run sudo pacman -Syu --needed --noconfirm base-devel git usbutils
    if ! command -v paru >/dev/null; then
        run sudo pacman -S --needed --noconfirm paru 2>/dev/null || {
            log "Building paru-bin from the AUR"
            tmp=$(mktemp -d)
            run git clone https://aur.archlinux.org/paru-bin.git "$tmp/paru-bin"
            [[ $DRY == 1 ]] || (cd "$tmp/paru-bin" && makepkg -si --noconfirm)
        }
    fi

    # 2b. hardware-specific AUR drivers (installed before fprintd so it links
    #     against the TOD build of libfprint). --ask 4 auto-accepts replacing
    #     the stock libfprint if it's already there.
    if lsusb 2>/dev/null | grep -qi '27c6:550a'; then
        log "Goodix 27c6:550a fingerprint reader found: installing Lenovo TOD driver (AUR)"
        run paru -S --needed --noconfirm --ask 4 libfprint-tod libfprint-2-tod1-goodix
    fi

    # 2c. everything else from the official repos
    log "Installing packages"
    run sudo pacman -S --needed --noconfirm --ask 4 "${PKGS[@]}"
fi

# 3. Symlink every dir in config/ into ~/.config
log "Linking configs"
mkdir -p "$HOME/.config"
for src in "$DOTFILES"/config/*; do
    name=$(basename "$src")
    dest="$HOME/.config/$name"

    if [[ -L "$dest" && "$(readlink "$dest")" == "$src" ]]; then
        echo "  ok      $name"
        continue
    fi
    if [[ -e "$dest" || -L "$dest" ]]; then
        run mkdir -p "$BACKUP"
        run mv "$dest" "$BACKUP/"
        echo "  backup  $name -> $BACKUP/"
    fi
    run ln -s "$src" "$dest"
    echo "  linked  $name"
done

# 3b. Small commands in bin/ -> ~/.local/bin (e.g. `relock`)
run mkdir -p "$HOME/.local/bin"
for src in "$DOTFILES"/bin/*; do
    [[ -e "$src" ]] || continue
    run ln -sf "$src" "$HOME/.local/bin/$(basename "$src")"
    echo "  linked  bin/$(basename "$src")"
done

# 4. Scripts executable, folders the config expects
run chmod +x "$DOTFILES"/config/hypr/scripts/*.sh "$DOTFILES"/config/waybar/scripts/*.sh "$DOTFILES"/bin/*
run mkdir -p "$HOME/Pictures"

# 4b. Neovim: vim-plug + plugins from config/nvim
PLUG="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/site/autoload/plug.vim"
if [[ ! -f "$PLUG" ]]; then
    log "Installing vim-plug"
    run curl -fsSLo "$PLUG" --create-dirs https://raw.githubusercontent.com/junegunn/vim-plug/master/plug.vim
fi
if command -v nvim >/dev/null; then
    log "Installing nvim plugins"
    run nvim --headless +PlugInstall +qall || warn "PlugInstall failed, run :PlugInstall inside nvim"
fi

# 4c. Claude Code CLI (used by claudecode.nvim: <leader>ai in nvim)
if ! command -v claude >/dev/null; then
    log "Installing Claude Code CLI"
    run bash -c 'curl -fsSL https://claude.ai/install.sh | bash' || warn "Claude Code install failed, see https://docs.claude.com/en/docs/claude-code"
fi

# 5. Theme: GTK apps + icons (Catppuccin colors come from gtk-3.0/gtk-4.0 gtk.css)
if command -v gsettings >/dev/null; then
    log "Applying GTK theme"
    run gsettings set org.gnome.desktop.interface gtk-theme    'adw-gtk3-dark'
    run gsettings set org.gnome.desktop.interface icon-theme   'Papirus-Dark'
    run gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
    run gsettings set org.gnome.desktop.interface font-name    'Noto Sans 10'
    run gsettings set org.gnome.desktop.interface monospace-font-name 'JetBrainsMono Nerd Font 11'
fi

# Noctalia (CachyOS's default shell) draws its own bar + wallpaper on top of ours
if pgrep -f noctalia >/dev/null; then
    warn "Noctalia shell is running — it will overlap waybar. Disable its autostart, e.g.:"
    warn "  grep -ril noctalia ~/.config/autostart /etc/xdg/autostart ~/.config/systemd/user 2>/dev/null"
fi

# 5b. SSH: let the per-login ssh-agent remember key passphrases after first use
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
if ! grep -qi '^\s*AddKeysToAgent' "$HOME/.ssh/config" 2>/dev/null; then
    log "Adding 'AddKeysToAgent yes' to ~/.ssh/config"
    [[ $DRY == 1 ]] || { printf '\nHost *\n    AddKeysToAgent yes\n' >> "$HOME/.ssh/config"; chmod 600 "$HOME/.ssh/config"; }
fi

# 5c. No lockout after wrong passwords (Arch default: 3 tries -> 10 min lock)
if [[ -f /etc/security/faillock.conf ]] && ! grep -qE '^\s*deny\s*=\s*0' /etc/security/faillock.conf; then
    log "Disabling faillock lockout (deny = 0)"
    run sudo sed -i -E 's/^#?\s*deny\s*=.*/deny = 0/' /etc/security/faillock.conf
    grep -qE '^\s*deny' /etc/security/faillock.conf || [[ $DRY == 1 ]] || echo 'deny = 0' | sudo tee -a /etc/security/faillock.conf >/dev/null
fi

# 5c2. Fingerprint reader: never USB-autosuspend it (it stops responding after idle)
if lsusb 2>/dev/null | grep -qi '27c6:550a'; then
    log "Fingerprint reader: disabling USB autosuspend"
    run sudo install -m 644 "$DOTFILES/system/99-fingerprint-no-autosuspend.rules" /etc/udev/rules.d/
    run sudo udevadm control --reload
    run sudo udevadm trigger --subsystem-match=usb --attr-match=idVendor=27c6
fi

# 5d. Fingerprint for sudo + an on-screen "touch the sensor" prompt
#     (needs fprintd and an enrolled finger; skipped otherwise)
if [[ -f /usr/lib/security/pam_fprintd.so && -f /etc/pam.d/sudo ]]; then
    log "sudo: fingerprint first (with desktop prompt), password fallback"
    # root-owned copy: PAM runs it as root, so it must not live in $HOME
    run sudo install -m 755 -o root -g root "$DOTFILES/system/fingerprint-prompt" /usr/local/bin/fingerprint-prompt
    run sudo sed -i -e '/pam_fprintd\.so/d' -e '/fingerprint-prompt/d' /etc/pam.d/sudo
    run sudo sed -i '1a auth      sufficient   pam_fprintd.so timeout=300 max-tries=5' /etc/pam.d/sudo
    run sudo sed -i '1a auth      optional     pam_exec.so quiet /usr/local/bin/fingerprint-prompt' /etc/pam.d/sudo
    [[ $DRY == 1 ]] || echo 'session   optional     pam_exec.so quiet /usr/local/bin/fingerprint-prompt done' | sudo tee -a /etc/pam.d/sudo >/dev/null
fi

# 5e. Caps Lock acts as Shift (keyd)
if command -v keyd >/dev/null; then
    log "keyd: Caps Lock -> Shift"
    run sudo install -D -m 644 "$DOTFILES/system/keyd.conf" /etc/keyd/default.conf
    run sudo systemctl enable keyd
    run sudo systemctl restart keyd   # (re)reads /etc/keyd/default.conf
fi

# 6. Services
run systemctl --user enable --now pipewire pipewire-pulse wireplumber 2>/dev/null || true
run sudo systemctl enable --now bluetooth 2>/dev/null || true

# 7. Reload if we're already inside Hyprland
if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
    log "Reloading Hyprland, waybar, swaync"
    run hyprctl reload >/dev/null
    run pkill waybar || true
    run pkill swaync || true
    [[ $DRY == 1 ]] || { (waybar >/dev/null 2>&1 & disown); (swaync >/dev/null 2>&1 & disown); }
fi

log "Done. Log out and pick Hyprland at the login screen if you're not in it yet."
cat <<'NOTE'

One-time manual steps (can't be automated):
  fprintd-enroll                        register a finger (lock screen + sudo)
  fish_add_path ~/.local/bin            so fish finds relock / lockdebug
  ssh-add / first git push              enter your SSH key passphrase once per login
NOTE

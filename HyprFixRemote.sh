#!/usr/bin/env bash
#
# HyprFixRemote.sh
#
# Make RustDesk and other screen sharing / remote control tools work on Hyprland.
#
# Run it inside a terminal without options to get the interactive TUI menu.
#
# Why: xdg-desktop-portal-hyprland does NOT implement the
# org.freedesktop.impl.portal.RemoteDesktop interface. RustDesk needs ScreenCast
# and RemoteDesktop in one session. This script installs
# xdg-desktop-portal-luminous (a backend for wlroots-based compositors that
# implements both) and routes those two interfaces to it.
#
# License: MIT (see LICENSE)
# Project: https://github.com/waycrate/xdg-desktop-portal-luminous
#
set -Eeuo pipefail

SCRIPT_VERSION="0.1.0"
# Name shown in hints. When the script runs from a pipe (curl | bash) there is
# no file path, so fall back to the script file name.
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]:-}" ]; then
  SELF_CMD="${BASH_SOURCE[0]}"
else
  SELF_CMD="HyprFixRemote.sh"
fi
LUMINOUS_REPO="https://github.com/waycrate/xdg-desktop-portal-luminous.git"
LUMINOUS_MIN_CARGO="1.99"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/HyprFixRemote"
CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/xdg-desktop-portal"
PORTALS_CONF="$CONF_DIR/hyprland-portals.conf"
RUSTDESK_DROPIN_DIR="/etc/systemd/system/rustdesk.service.d"
RUSTDESK_DROPIN="$RUSTDESK_DROPIN_DIR/session-env.conf"
RUSTDESK_WRAPPER="/usr/local/bin/HyprFixRemote-rustdesk-service"
RUSTDESK_OPENRC="/etc/init.d/rustdesk"

ACTION="menu"
DRY_RUN=0
DO_RESTART=1
RUSTDESK_MODE="auto"
INSTALL_RC=0

FAMILY="unknown"
INIT_SYSTEM="unknown"
PM_NAME="none"
ID=""
ID_LIKE=""
PRETTY_NAME="unknown"
SUDO=()
PKG_INSTALL=()
RUNTIME_PKGS=()
BUILD_PKGS=()
MISSING_RUNTIME=()
MISSING_BUILD=()

# ---------------------------------------------------------------------------
# Output helpers
# ---------------------------------------------------------------------------
if [ -t 1 ]; then
  C_BLUE=$'\033[1;34m'
  C_GREEN=$'\033[1;32m'
  C_YELLOW=$'\033[1;33m'
  C_RED=$'\033[1;31m'
  C_DIM=$'\033[2m'
  C_RESET=$'\033[0m'
else
  C_BLUE=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_DIM=""; C_RESET=""
fi

info() { printf '%s==>%s %s\n' "$C_BLUE" "$C_RESET" "$*"; }
ok()   { printf '  %sok%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
note() { printf '  %s%s%s\n' "$C_DIM" "$*" "$C_RESET"; }
warn() { printf '%swarning:%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
die()  { printf '%serror:%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; exit 1; }

trap 'st=$?; printf "error: command failed (line %s, exit %s): %s\n" "$LINENO" "$st" "$BASH_COMMAND" >&2; exit "$st"' ERR

run() {
  if (( DRY_RUN )); then
    printf '  %s[dry-run]%s' "$C_DIM" "$C_RESET"
    printf ' %s' "$@"
    printf '\n'
    return 0
  fi
  printf '  %s$%s' "$C_DIM" "$C_RESET"
  printf ' %s' "$@"
  printf '\n'
  # stdin is redirected so a child command cannot eat the script when it runs
  # from a pipe (for example curl -fsSL ... | bash).
  "$@" </dev/null
}

usage() {
  cat <<'EOF'
HyprFixRemote.sh - make RustDesk / screen sharing work on Hyprland

Hyprland's portal backend does not provide RemoteDesktop. This script installs
xdg-desktop-portal-luminous and routes ScreenCast + RemoteDesktop to it, so
RustDesk and similar tools can capture the screen and control input on Wayland.

Usage:
  HyprFixRemote.sh [options]

Without options, inside a terminal, the script opens an interactive TUI menu.
When the output is not a terminal, it runs the classic install instead.

TUI keys:
  Arrow keys   Move the selection.
  Enter        Run the selected item.
  Esc, Ctrl-C  Go back from a question, or quit.

The TUI uses gum (https://github.com/charmbracelet/gum). When the script runs
from a pipe (curl ... | bash) and gum is missing, a temporary gum is downloaded
and removed when the script exits. In a local run, the script asks before it
downloads the temporary gum.

Options:
  --install       Run the classic install without the TUI.
  --tui           Force the TUI (needs gum and an interactive terminal).
  --download-gum  Download a temporary gum binary when gum is missing.
  --no-download-gum  Never download gum.
  --status        Show the current state and exit. Changes nothing.
  --uninstall     Revert the portal config and the RustDesk service files.
  --dry-run       Print the commands, do not run them or change files.
  --no-restart    Do not restart the portal processes.
  --rustdesk      Always configure the RustDesk service.
  --no-rustdesk   Never configure the RustDesk system service.
  -h, --help      Show this help.
  --version       Show the script version.

What the default run does:
  1. Installs the portal packages (xdg-desktop-portal, the Hyprland backend,
     the GTK backend, pipewire) when your package manager can find them.
  2. Installs xdg-desktop-portal-luminous: from the AUR on Arch with an AUR
     helper, otherwise it builds it from source. Source builds need Rust 1.99+
     and the build packages (installed automatically when possible).
  3. Writes ~/.config/xdg-desktop-portal/hyprland-portals.conf (with a backup):
       [preferred]
       default=hyprland;gtk
       org.freedesktop.impl.portal.RemoteDesktop=luminous
       org.freedesktop.impl.portal.ScreenCast=luminous
  4. If RustDesk is installed: writes the session variables for its root
     service and enables it. On systemd it writes a service drop-in. On OpenRC
     it writes /etc/init.d/rustdesk and enables it. On other init systems it
     writes a wrapper script and prints the command to run as root.
  5. Restarts the portal processes and checks the RemoteDesktop interface.

Run it as your normal user, inside your Hyprland session. It uses sudo/doas.
The portal setup works with or without systemd (for example on Artix Linux).

It also works when piped, for example:
  curl -fsSL <url>/HyprFixRemote.sh | bash
  curl -fsSL <url>/HyprFixRemote.sh | bash -s -- --status
In a terminal the gum menu still works, and gum is downloaded temporarily if it
is missing.
EOF
}

# ---------------------------------------------------------------------------
# Generic helpers
# ---------------------------------------------------------------------------
has_file_any() {
  local f
  for f in "$@"; do
    [ -e "$f" ] && return 0
  done
  return 1
}

# version_ge VERSION_A VERSION_B -> true when A >= B (dot-separated numbers)
version_ge() {
  local IFS='.'
  local -a a=($1)
  local -a b=($2)
  local i x y
  for i in 0 1 2; do
    x="${a[i]:-0}"; y="${b[i]:-0}"
    x="${x//[^0-9]/}"; y="${y//[^0-9]/}"
    x="${x:-0}"; y="${y:-0}"
    if (( 10#$x > 10#$y )); then return 0; fi
    if (( 10#$x < 10#$y )); then return 1; fi
  done
  return 0
}

require_sudo() {
  if [ "${#SUDO[@]}" -eq 0 ]; then
    die "this step needs root. Install sudo or doas and run the script again as your normal user."
  fi
}

SUDO_KEEPALIVE_PID=""

sudo_keepalive_stop() {
  if [ -n "${SUDO_KEEPALIVE_PID:-}" ]; then
    kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
    wait "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
    SUDO_KEEPALIVE_PID=""
  fi
}

# The progress screen sends stdout and stderr to the log file. sudo writes its
# password prompt to stderr, so the prompt would be invisible there. Ask for
# the password on the real terminal before the progress screen starts, then
# keep the sudo timestamp fresh while the install runs.
sudo_keepalive_start() {
  [ "${SUDO[0]:-}" = "sudo" ] || return 0
  (( DRY_RUN )) && return 0
  sudo_keepalive_stop
  (
    while sleep 45; do
      "${SUDO[@]}" -n -v >/dev/null 2>&1 || exit 0
    done
  ) &
  SUDO_KEEPALIVE_PID=$!
}

sudo_preauth() {
  [ "${#SUDO[@]}" -gt 0 ] || return 0
  (( DRY_RUN )) && return 0
  info "sudo needs your password to install packages and files."
  case "${SUDO[0]##*/}" in
    sudo) "${SUDO[@]}" -v </dev/tty || return 1 ;;
    *)    "${SUDO[@]}" true </dev/tty || return 1 ;;
  esac
  sudo_keepalive_start
  return 0
}

# ---------------------------------------------------------------------------
# Distro detection and package manager
# ---------------------------------------------------------------------------
detect_distro() {
  ID=""
  ID_LIKE=""
  PRETTY_NAME="unknown"
  if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
  fi
  local key
  key="${ID,,} ${ID_LIKE,,}"

  case "$key" in
    *nixos*)                                        FAMILY="nixos" ;;
    *gentoo*)                                       FAMILY="gentoo" ;;
    *arch*|*manjaro*|*endeavouros*|*garuda*|*cachyos*|*artix*) FAMILY="arch" ;;
    *debian*|*ubuntu*|*linuxmint*|*pop*)            FAMILY="debian" ;;
    *fedora*|*rhel*|*centos*|*nobara*|*ultramarine*|*bazzite*) FAMILY="fedora" ;;
    *suse*|*sles*)                                  FAMILY="suse" ;;
    *void*)                                         FAMILY="void" ;;
    *alpine*)                                       FAMILY="alpine" ;;
    *)                                              FAMILY="unknown" ;;
  esac

  case "$FAMILY" in
    gentoo)
      if command -v emerge >/dev/null 2>&1; then
        PM_NAME="portage (emerge)"
        PKG_INSTALL=(emerge --noreplace)
      else
        FAMILY="unknown"; PM_NAME="none"
      fi
      ;;
    arch)
      if command -v pacman >/dev/null 2>&1; then
        PM_NAME="pacman"
        PKG_INSTALL=(pacman -S --needed --noconfirm)
      else
        FAMILY="unknown"; PM_NAME="none"
      fi
      ;;
    debian)
      if command -v apt-get >/dev/null 2>&1; then
        PM_NAME="apt"
        PKG_INSTALL=(env DEBIAN_FRONTEND=noninteractive apt-get install -y)
      else
        FAMILY="unknown"; PM_NAME="none"
      fi
      ;;
    fedora)
      if command -v dnf >/dev/null 2>&1; then
        PM_NAME="dnf"
        PKG_INSTALL=(dnf install -y)
      else
        FAMILY="unknown"; PM_NAME="none"
      fi
      ;;
    suse)
      if command -v zypper >/dev/null 2>&1; then
        PM_NAME="zypper"
        PKG_INSTALL=(zypper --non-interactive install)
      else
        FAMILY="unknown"; PM_NAME="none"
      fi
      ;;
    void)
      if command -v xbps-install >/dev/null 2>&1; then
        PM_NAME="xbps"
        PKG_INSTALL=(xbps-install -S -y)
      else
        FAMILY="unknown"; PM_NAME="none"
      fi
      ;;
    alpine)
      if command -v apk >/dev/null 2>&1; then
        PM_NAME="apk"
        PKG_INSTALL=(apk add --no-cache)
      else
        FAMILY="unknown"; PM_NAME="none"
      fi
      ;;
    nixos)
      PM_NAME="nix (manual)"
      ;;
    *)
      FAMILY="unknown"; PM_NAME="none"
      ;;
  esac
}

detect_init() {
  INIT_SYSTEM="unknown"
  if [ -d /run/systemd/system ]; then
    INIT_SYSTEM="systemd"
  elif [ -d /run/openrc ]; then
    INIT_SYSTEM="openrc"
  elif command -v dinitctl >/dev/null 2>&1 && { [ -S /run/dinitctl ] || [ -d /run/dinit ]; }; then
    INIT_SYSTEM="dinit"
  elif command -v sv >/dev/null 2>&1 && { [ -d /run/runit ] || [ -d /run/service ]; }; then
    INIT_SYSTEM="runit"
  elif command -v s6-rc >/dev/null 2>&1; then
    INIT_SYSTEM="s6"
  fi
}

gentoo_has() {
  local atom="$1" repo
  for repo in /var/db/repos/*; do
    [ -d "$repo/$atom" ] && return 0
  done
  return 1
}

gentoo_pick() {
  local atom
  for atom in "$@"; do
    if gentoo_has "$atom"; then
      printf '%s\n' "$atom"
      return 0
    fi
  done
  return 1
}

pkg_available() {
  local pkg="$1"
  case "$FAMILY" in
    gentoo) gentoo_has "$pkg" ;;
    arch)   pacman -Si "$pkg" >/dev/null 2>&1 ;;
    debian) apt-cache show "$pkg" >/dev/null 2>&1 ;;
    fedora) dnf -q list "$pkg" >/dev/null 2>&1 ;;
    suse)   zypper -q se -x "$pkg" >/dev/null 2>&1 ;;
    void)   xbps-query -Rs "^${pkg}\$" >/dev/null 2>&1 ;;
    alpine) apk search -q -e "$pkg" >/dev/null 2>&1 ;;
    *)      return 1 ;;
  esac
}

# True when the package is already installed on this system.
pkg_installed() {
  local pkg="$1"
  case "$FAMILY" in
    gentoo) compgen -G "/var/db/pkg/${pkg}-*" >/dev/null 2>&1 ;;
    arch)   pacman -Q "$pkg" >/dev/null 2>&1 ;;
    debian) dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q 'install ok installed' ;;
    fedora) rpm -q "$pkg" >/dev/null 2>&1 ;;
    suse)   rpm -q "$pkg" >/dev/null 2>&1 ;;
    void)   xbps-query "$pkg" >/dev/null 2>&1 ;;
    alpine) apk info -e "$pkg" >/dev/null 2>&1 ;;
    *)      return 1 ;;
  esac
}

add_packages() {
  local kind="$1"; shift
  local p
  for p in "$@"; do
    if pkg_available "$p"; then
      if [ "$kind" = "runtime" ]; then RUNTIME_PKGS+=("$p"); else BUILD_PKGS+=("$p"); fi
    else
      if [ "$kind" = "runtime" ]; then MISSING_RUNTIME+=("$p"); else MISSING_BUILD+=("$p"); fi
    fi
  done
}

configure_distro() {
  RUNTIME_PKGS=(); BUILD_PKGS=(); MISSING_RUNTIME=(); MISSING_BUILD=()
  local hypr="xdg-desktop-portal-hyprland"
  if [ "$FAMILY" = "gentoo" ]; then
    hypr="$(gentoo_pick gui-libs/xdg-desktop-portal-hyprland sys-apps/xdg-desktop-portal-hyprland || true)"
    if [ -z "$hypr" ]; then
      # keep a name so add_packages reports it as missing with a clear hint
      hypr="sys-apps/xdg-desktop-portal-hyprland"
    fi
  fi

  case "$FAMILY" in
    arch)
      add_packages runtime xdg-desktop-portal "$hypr" xdg-desktop-portal-gtk pipewire
      add_packages build base-devel git meson ninja rust clang pkgconf \
        libxkbcommon wayland-protocols pipewire glib2 wayland cairo pango mesa
      ;;
    debian)
      add_packages runtime xdg-desktop-portal "$hypr" xdg-desktop-portal-gtk pipewire
      add_packages build build-essential git meson ninja-build rustc cargo clang \
        libclang-dev pkg-config libxkbcommon-dev wayland-protocols libpipewire-0.3-dev \
        libglib2.0-dev libwayland-dev libcairo2-dev libpango1.0-dev libgbm-dev
      ;;
    fedora)
      add_packages runtime xdg-desktop-portal "$hypr" xdg-desktop-portal-gtk pipewire
      add_packages build git meson ninja-build rust cargo clang libclang-devel \
        pkgconf-pkg-config libxkbcommon-devel wayland-protocols-devel pipewire-devel \
        glib2-devel wayland-devel cairo-devel pango-devel libgbm-devel
      ;;
    suse)
      add_packages runtime xdg-desktop-portal "$hypr" xdg-desktop-portal-gtk pipewire
      add_packages build git meson ninja rust cargo clang libclang-devel pkg-config \
        libxkbcommon-devel wayland-protocols-devel pipewire-devel glib2-devel \
        libwayland-devel cairo-devel pango-devel libgbm-devel
      ;;
    gentoo)
      add_packages runtime sys-apps/xdg-desktop-portal "$hypr" \
        sys-apps/xdg-desktop-portal-gtk media-video/pipewire
      add_packages build dev-build/meson dev-build/ninja dev-vcs/git dev-lang/rust \
        dev-util/pkgconf x11-libs/libxkbcommon dev-libs/wayland-protocols \
        dev-libs/wayland dev-libs/glib x11-libs/cairo x11-libs/pango \
        media-video/pipewire media-libs/mesa llvm-core/clang
      ;;
    void)
      add_packages runtime xdg-desktop-portal "$hypr" xdg-desktop-portal-gtk pipewire
      add_packages build git meson ninja rust cargo clang libclang pkg-config \
        libxkbcommon-devel wayland-protocols pipewire-devel glib-devel wayland-devel \
        cairo-devel pango-devel libgbm-devel
      ;;
    alpine)
      add_packages runtime xdg-desktop-portal "$hypr" xdg-desktop-portal-gtk pipewire
      add_packages build git build-base meson ninja rust cargo clang clang-dev pkgconf \
        libxkbcommon-dev wayland-protocols pipewire-dev glib-dev wayland-dev \
        cairo-dev pango-dev mesa-dev
      ;;
    *)
      ;;
  esac
}

print_missing_packages() {
  if ((${#MISSING_RUNTIME[@]})); then
    warn "runtime packages not found in your repositories: ${MISSING_RUNTIME[*]}"
  fi
  if ((${#MISSING_BUILD[@]})); then
    warn "build packages not found in your repositories: ${MISSING_BUILD[*]}"
  fi
}

install_packages() {
  local kind="$1"; shift
  local pkgs=("$@")
  if ((${#pkgs[@]} == 0)); then
    warn "no $kind packages to install (none found in your repositories)"
    return 0
  fi

  # Check every package first: install only the ones that are missing.
  local missing=() p
  for p in "${pkgs[@]}"; do
    if ! pkg_installed "$p"; then
      missing+=("$p")
    fi
  done
  if ((${#missing[@]} == 0)); then
    note "all $kind packages are already installed"
    return 0
  fi

  info "Installing $kind packages: ${missing[*]}"
  require_sudo
  run "${SUDO[@]}" "${PKG_INSTALL[@]}" "${missing[@]}"
}

manual_instructions() {
  warn "automatic package installation is not supported on this system ($FAMILY)."
  cat <<'EOF'
  Install these packages with your system configuration:
    - xdg-desktop-portal            portal frontend
    - xdg-desktop-portal-hyprland   Hyprland portal backend
    - xdg-desktop-portal-gtk        file picker (optional)
    - xdg-desktop-portal-luminous   ScreenCast + RemoteDesktop backend
    - pipewire                      screen capture

  On NixOS add to configuration.nix:
    xdg.portal.extraPortals = [
      pkgs.xdg-desktop-portal-hyprland
      pkgs.xdg-desktop-portal-gtk
      pkgs.xdg-desktop-portal-luminous
    ];
    xdg.portal.config.hyprland = {
      default = [ "hyprland" "gtk" ];
      "org.freedesktop.impl.portal.RemoteDesktop" = [ "luminous" ];
      "org.freedesktop.impl.portal.ScreenCast" = [ "luminous" ];
    };

  The script still writes the user portal config and restarts the portal.
EOF
}

# ---------------------------------------------------------------------------
# Luminous portal installation
# ---------------------------------------------------------------------------
luminous_installed() {
  if has_file_any \
    /usr/share/xdg-desktop-portal/portals/luminous.portal \
    /usr/local/share/xdg-desktop-portal/portals/luminous.portal \
    /usr/libexec/xdg-desktop-portal-luminous \
    /usr/lib/xdg-desktop-portal-luminous \
    /usr/local/libexec/xdg-desktop-portal-luminous; then
    return 0
  fi
  command -v xdg-desktop-portal-luminous >/dev/null 2>&1
}

install_luminous() {
  if luminous_installed; then
    ok "xdg-desktop-portal-luminous is already installed"
    return 0
  fi

  if [ "$FAMILY" = "arch" ]; then
    local helper="" h
    for h in yay paru; do
      if command -v "$h" >/dev/null 2>&1; then helper="$h"; break; fi
    done
    if [ -n "$helper" ]; then
      info "Installing xdg-desktop-portal-luminous from the AUR with $helper"
      if run "$helper" -S --needed --noconfirm xdg-desktop-portal-luminous; then
        if (( DRY_RUN )) || luminous_installed; then
          ok "xdg-desktop-portal-luminous installed"
          return 0
        fi
      fi
      warn "the AUR install did not work; building from source instead"
    fi
  fi

  install_luminous_from_source
}

install_luminous_from_source() {
  info "Building xdg-desktop-portal-luminous from source"
  install_packages "build" "${BUILD_PKGS[@]}"

  if (( ! DRY_RUN )); then
    local t
    for t in git meson ninja cargo rustc; do
      command -v "$t" >/dev/null 2>&1 || die "build tool '$t' is missing after package installation"
    done
    local cargo_version
    cargo_version="$(cargo --version | awk '{print $2}')"
    if ! version_ge "$cargo_version" "$LUMINOUS_MIN_CARGO"; then
      die "cargo $cargo_version is too old. xdg-desktop-portal-luminous needs Rust $LUMINOUS_MIN_CARGO or newer. Update Rust (for example with rustup) and run this script again."
    fi
  fi

  local src="$CACHE_DIR/xdg-desktop-portal-luminous"
  local build="$src/build"

  if [ -d "$src/.git" ]; then
    info "Updating source in $src"
    run git -C "$src" fetch --depth=1 origin master
    run git -C "$src" reset --hard FETCH_HEAD
  else
    run mkdir -p "$CACHE_DIR"
    run git clone --depth=1 "$LUMINOUS_REPO" "$src"
  fi

  if (( DRY_RUN )); then
    info "[dry-run] meson setup build --prefix=/usr --libexecdir=lib --datadir=share --libdir=lib"
    info "[dry-run] ninja -C build"
    info "[dry-run] sudo ninja -C build install"
    return 0
  fi

  if [ -f "$build/build.ninja" ]; then
    run meson setup --reconfigure "$build" "$src" --prefix=/usr --libexecdir=lib --datadir=share --libdir=lib
  else
    run meson setup "$build" "$src" --prefix=/usr --libexecdir=lib --datadir=share --libdir=lib
  fi
  run ninja -C "$build"
  require_sudo
  run "${SUDO[@]}" ninja -C "$build" install

  if ! luminous_installed; then
    die "the build finished, but the luminous portal file was not found (expected /usr/share/xdg-desktop-portal/portals/luminous.portal)"
  fi
  ok "xdg-desktop-portal-luminous built and installed"
}

# ---------------------------------------------------------------------------
# Portal routing config
# ---------------------------------------------------------------------------
write_portals_conf() {
  local content
  content="$(printf '%s\n' \
    '[preferred]' \
    'default=hyprland;gtk' \
    'org.freedesktop.impl.portal.RemoteDesktop=luminous' \
    'org.freedesktop.impl.portal.ScreenCast=luminous')"

  if [ -f "$PORTALS_CONF" ] && [ "$(cat "$PORTALS_CONF")" = "$content" ]; then
    ok "portal config already up to date: $PORTALS_CONF"
    return 0
  fi

  if (( DRY_RUN )); then
    info "[dry-run] would write $PORTALS_CONF:"
    printf '%s\n' "$content"
    return 0
  fi

  mkdir -p "$CONF_DIR"
  if [ -f "$PORTALS_CONF" ]; then
    local bak="$PORTALS_CONF.bak.$(date +%Y%m%d%H%M%S)"
    cp -a "$PORTALS_CONF" "$bak"
    info "Backed up the existing config to $bak"
  fi
  printf '%s\n' "$content" > "$PORTALS_CONF"
  ok "wrote $PORTALS_CONF"
}

# ---------------------------------------------------------------------------
# Restart and verify
# ---------------------------------------------------------------------------
restart_portals() {
  if (( ! DO_RESTART )); then
    info "Skipping the portal restart (--no-restart)"
    return 0
  fi

  if [ -z "${XDG_RUNTIME_DIR:-}" ] && [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
    warn "no user session bus found. Log out of Hyprland and log in again to apply the config."
    return 0
  fi

  if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
    info "Restarting the portal services (systemd user units)"
    run systemctl --user restart xdg-desktop-portal-hyprland || warn "could not restart xdg-desktop-portal-hyprland"
    run systemctl --user restart xdg-desktop-portal || warn "could not restart xdg-desktop-portal"
    return 0
  fi

  info "Restarting the portal processes (no systemd user session)"
  if command -v pkill >/dev/null 2>&1; then
    # On Linux the process name is cut to 15 characters: "xdg-desktop-por".
    # This matches the frontend and all portal backends; D-Bus starts them again.
    run pkill -u "$UID" -x xdg-desktop-por || true
    if (( ! DRY_RUN )); then sleep 2; fi
  elif command -v killall >/dev/null 2>&1; then
    run killall -u "$(id -un)" -q xdg-desktop-por || true
    if (( ! DRY_RUN )); then sleep 2; fi
  else
    warn "cannot restart the portal automatically. Log out and log in again."
  fi
}

portal_bus_introspection() {
  local out=""
  if command -v busctl >/dev/null 2>&1; then
    out="$(busctl --user introspect org.freedesktop.portal.Desktop /org/freedesktop/portal/desktop 2>/dev/null || true)"
  fi
  if [ -z "$out" ] && command -v gdbus >/dev/null 2>&1; then
    out="$(gdbus introspect --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop 2>/dev/null || true)"
  fi
  printf '%s' "$out"
}

# Print the XDG_CURRENT_DESKTOP that the running portal process sees.
# Prints nothing when no portal process is found or pgrep is missing.
# Prints "(unset)" when the process exists but has no XDG_CURRENT_DESKTOP.
portal_env_desktop() {
  local pid env found=""
  if ! command -v pgrep >/dev/null 2>&1; then
    return 0
  fi
  for pid in $(pgrep -u "$UID" -x xdg-desktop-por 2>/dev/null || true); do
    found="1"
    [ -r "/proc/$pid/environ" ] || continue
    env="$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | grep -m1 '^XDG_CURRENT_DESKTOP=' || true)"
    if [ -n "$env" ]; then
      printf '%s' "${env#XDG_CURRENT_DESKTOP=}"
      return 0
    fi
  done
  if [ -n "$found" ]; then
    printf '%s' "(unset)"
  fi
  return 0
}

verify_portal() {
  if (( DRY_RUN )); then
    info "Skipping the verification in dry-run mode"
    return 0
  fi
  sleep 1
  local out
  out="$(portal_bus_introspection)"
  if [ -z "$out" ]; then
    warn "could not query the desktop portal on the session bus."
    warn "Run this from inside your Hyprland session, or log out and back in."
    return 1
  fi
  if grep -q 'org.freedesktop.portal.RemoteDesktop' <<<"$out"; then
    ok "the desktop portal now exposes org.freedesktop.portal.RemoteDesktop"
    local pdesk
    pdesk="$(portal_env_desktop)"
    if [ "$pdesk" = "(unset)" ]; then
      warn "the portal process has no XDG_CURRENT_DESKTOP, so it may ignore $PORTALS_CONF."
      warn "Add to your Hyprland config: exec-once = dbus-update-activation-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP"
      warn "Then log out and back in (on systemd run: dbus-update-activation-environment --systemd --all)."
    elif [ -n "$pdesk" ] && [[ "$pdesk" != *[Hh]yprland* ]]; then
      warn "the portal process sees XDG_CURRENT_DESKTOP=$pdesk, not Hyprland. It may ignore $PORTALS_CONF."
    fi
    return 0
  fi
  warn "the desktop portal does not expose org.freedesktop.portal.RemoteDesktop yet."
  warn "Check that luminous is installed and that $PORTALS_CONF is correct, then log out and back in."
  warn "Logs: ~/.local/share/logs/RustDesk/ for RustDesk, and journalctl --user -u xdg-desktop-portal on systemd."
  return 1
}

# ---------------------------------------------------------------------------
# RustDesk system service
# ---------------------------------------------------------------------------
rustdesk_unit_found() {
  has_file_any \
    /etc/systemd/system/rustdesk.service \
    /usr/lib/systemd/system/rustdesk.service \
    /lib/systemd/system/rustdesk.service
}

rustdesk_bin() {
  local b
  b="$(command -v rustdesk 2>/dev/null || true)"
  if [ -n "$b" ]; then
    printf '%s' "$b"
    return 0
  fi
  for b in /usr/bin/rustdesk /usr/local/bin/rustdesk /opt/rustdesk/rustdesk; do
    if [ -x "$b" ]; then
      printf '%s' "$b"
      return 0
    fi
  done
  return 1
}

rustdesk_present() {
  if rustdesk_unit_found; then return 0; fi
  rustdesk_bin >/dev/null 2>&1
}

rustdesk_configured() {
  if [ -f "$RUSTDESK_DROPIN" ] || [ -f "$RUSTDESK_WRAPPER" ]; then
    return 0
  fi
  return 1
}

configure_rustdesk() {
  detect_init
  if [ "$INIT_SYSTEM" = "systemd" ]; then
    configure_rustdesk_systemd
  else
    configure_rustdesk_init
  fi
}

configure_rustdesk_systemd() {
  if ! rustdesk_unit_found; then
    note "RustDesk system service not found; skipping the RustDesk service setup."
    note "If you use RustDesk, install it with its system service and run this script again."
    return 0
  fi

  local wl="${WAYLAND_DISPLAY:-wayland-1}"
  local display="${DISPLAY:-:0}"
  local runtime="${XDG_RUNTIME_DIR:-/run/user/$UID}"
  local content
  content="$(cat <<EOF
[Service]
Environment=DISPLAY=${display}
Environment=WAYLAND_DISPLAY=${wl}
Environment=XDG_CURRENT_DESKTOP=Hyprland
Environment=XDG_SESSION_TYPE=wayland
Environment=XDG_RUNTIME_DIR=${runtime}
EOF
)"

  info "Writing the RustDesk service environment: $RUSTDESK_DROPIN"
  if (( DRY_RUN )); then
    printf '%s\n' "$content"
  else
    require_sudo
    "${SUDO[@]}" mkdir -p "$RUSTDESK_DROPIN_DIR"
    printf '%s\n' "$content" | "${SUDO[@]}" tee "$RUSTDESK_DROPIN" >/dev/null
    ok "wrote $RUSTDESK_DROPIN"
  fi

  run "${SUDO[@]}" systemctl daemon-reload
  if ! run "${SUDO[@]}" systemctl enable --now rustdesk.service; then
    warn "could not enable/start the RustDesk service; check: systemctl status rustdesk"
  fi
}

# Non-systemd: the service needs root for /dev/uinput and the session variables
# to find the Hyprland session. A small wrapper script holds both.
configure_rustdesk_init() {
  local bin=""
  bin="$(rustdesk_bin || true)"
  if [ -z "$bin" ]; then
    if ! rustdesk_unit_found; then
      note "RustDesk is not installed; skipping the RustDesk service setup."
      note "Install RustDesk first, then run this script again."
    else
      warn "the RustDesk binary was not found; cannot write the service wrapper."
    fi
    return 0
  fi

  local wl="${WAYLAND_DISPLAY:-wayland-1}"
  local display="${DISPLAY:-:0}"
  local runtime="${XDG_RUNTIME_DIR:-/run/user/$UID}"
  local content
  content="$(cat <<EOF
#!/bin/sh
# Generated by HyprFixRemote. Re-run HyprFixRemote to update this file.
export DISPLAY=${display}
export WAYLAND_DISPLAY=${wl}
export XDG_CURRENT_DESKTOP=Hyprland
export XDG_SESSION_TYPE=wayland
export XDG_RUNTIME_DIR=${runtime}
exec ${bin} --service
EOF
)"

  info "Writing the RustDesk service wrapper: $RUSTDESK_WRAPPER"
  if (( DRY_RUN )); then
    printf '%s\n' "$content"
  else
    require_sudo
    "${SUDO[@]}" mkdir -p "$(dirname "$RUSTDESK_WRAPPER")"
    printf '%s\n' "$content" | "${SUDO[@]}" tee "$RUSTDESK_WRAPPER" >/dev/null
    "${SUDO[@]}" chmod 755 "$RUSTDESK_WRAPPER"
    ok "wrote $RUSTDESK_WRAPPER"
  fi

  if [ "$INIT_SYSTEM" = "openrc" ]; then
    configure_rustdesk_openrc
    return 0
  fi

  note "init system: $INIT_SYSTEM. The RustDesk service is not installed automatically."
  note "Run it as root with: sudo $RUSTDESK_WRAPPER"
  case "$INIT_SYSTEM" in
    runit) note "runit: make a service whose run script execs $RUSTDESK_WRAPPER as root, then enable it with sv." ;;
    dinit) note "dinit: make a process service (command = $RUSTDESK_WRAPPER), then enable it with dinitctl." ;;
    s6)    note "s6: make an s6 service whose run script execs $RUSTDESK_WRAPPER as root." ;;
    *)     note "Add $RUSTDESK_WRAPPER as a root service in your init system." ;;
  esac
  note "Re-run HyprFixRemote after WAYLAND_DISPLAY changes, to update the wrapper."
}

configure_rustdesk_openrc() {
  if ! command -v rc-service >/dev/null 2>&1 || ! command -v rc-update >/dev/null 2>&1; then
    warn "OpenRC tools (rc-service, rc-update) not found; cannot install the RustDesk service."
    note "Run it as root with: sudo $RUSTDESK_WRAPPER"
    return 0
  fi

  local content
  content="$(cat <<EOF
#!/sbin/openrc-run
# Generated by HyprFixRemote.
name="rustdesk"
description="RustDesk remote desktop service"
command="${RUSTDESK_WRAPPER}"
command_background="yes"
pidfile="/run/rustdesk.pid"
output_log="/var/log/rustdesk.log"
error_log="/var/log/rustdesk.log"

depend() {
    after dbus
}
EOF
)"

  local can_write=1
  if [ -f "$RUSTDESK_OPENRC" ] && ! grep -q 'Generated by HyprFixRemote' "$RUSTDESK_OPENRC" 2>/dev/null; then
    warn "an existing $RUSTDESK_OPENRC was found and was not changed."
    warn "Set command=\"$RUSTDESK_WRAPPER\" in it, or export the variables yourself."
    can_write=0
  fi
  if (( DRY_RUN )); then
    info "[dry-run] would write $RUSTDESK_OPENRC:"
    printf '%s\n' "$content"
  elif (( can_write )); then
    require_sudo
    printf '%s\n' "$content" | "${SUDO[@]}" tee "$RUSTDESK_OPENRC" >/dev/null
    "${SUDO[@]}" chmod 755 "$RUSTDESK_OPENRC"
    ok "wrote $RUSTDESK_OPENRC"
  fi

  if (( can_write )); then
    run "${SUDO[@]}" rc-update add rustdesk default
    if ! run "${SUDO[@]}" rc-service rustdesk restart; then
      if ! run "${SUDO[@]}" rc-service rustdesk start; then
        warn "could not start the RustDesk service; check: rc-service rustdesk status"
      fi
    fi
  fi
}

# ---------------------------------------------------------------------------
# Status and uninstall
# ---------------------------------------------------------------------------
do_status() {
  info "HyprFixRemote status"
  printf '  distribution   : %s (%s)\n' "$FAMILY" "$PRETTY_NAME"
  printf '  package manager: %s\n' "$PM_NAME"
  printf '  init system    : %s\n' "$INIT_SYSTEM"
  printf '  desktop        : %s\n' "${XDG_CURRENT_DESKTOP:-unset}"
  printf '  wayland        : %s\n' "${WAYLAND_DISPLAY:-unset}"

  if command -v xdg-desktop-portal >/dev/null 2>&1 || \
     has_file_any /usr/libexec/xdg-desktop-portal /usr/lib/xdg-desktop-portal; then
    ok "portal frontend installed"
  else
    warn "portal frontend (xdg-desktop-portal) not found"
  fi

  if has_file_any \
    /usr/share/xdg-desktop-portal/portals/hyprland.portal \
    /usr/local/share/xdg-desktop-portal/portals/hyprland.portal; then
    ok "Hyprland portal backend installed"
  else
    warn "Hyprland portal backend (xdg-desktop-portal-hyprland) not found"
  fi

  if has_file_any \
    /usr/share/xdg-desktop-portal/portals/gtk.portal \
    /usr/local/share/xdg-desktop-portal/portals/gtk.portal; then
    ok "GTK portal backend installed (file picker)"
  else
    note "GTK portal backend not found (optional, used for file pickers)"
  fi

  if luminous_installed; then
    ok "luminous portal backend installed"
  else
    warn "luminous portal backend not installed (run the script without --status to install it)"
  fi

  if [ -f "$PORTALS_CONF" ]; then
    ok "portal config: $PORTALS_CONF"
    local line
    while IFS= read -r line; do
      note "  $line"
    done < "$PORTALS_CONF"
  else
    warn "portal config not found: $PORTALS_CONF"
  fi

  local out
  out="$(portal_bus_introspection)"
  if [ -z "$out" ]; then
    note "portal bus: no answer from the portal frontend (run inside your session to check it)"
  elif grep -q 'org.freedesktop.portal.RemoteDesktop' <<<"$out"; then
    ok "portal bus: RemoteDesktop is available"
  else
    warn "portal bus: RemoteDesktop is NOT available"
  fi

  local pdesk
  pdesk="$(portal_env_desktop)"
  if [ -n "$pdesk" ]; then
    note "portal XDG_CURRENT_DESKTOP: $pdesk"
  fi

  if rustdesk_present; then
    ok "RustDesk found"
    if rustdesk_configured; then
      ok "RustDesk service configured for this init system ($INIT_SYSTEM)"
    else
      note "RustDesk service not configured (run with --rustdesk)"
    fi
  else
    note "RustDesk not found"
  fi
}

do_uninstall() {
  info "Reverting the Hyprland remote desktop portal changes"

  local latest_bak=""
  if ls "$PORTALS_CONF".bak.* >/dev/null 2>&1; then
    latest_bak="$(ls -1t "$PORTALS_CONF".bak.* | head -n 1)"
  fi
  if [ -n "$latest_bak" ]; then
    run mv -f "$latest_bak" "$PORTALS_CONF"
    ok "restored $PORTALS_CONF from $latest_bak"
  elif [ -f "$PORTALS_CONF" ]; then
    run rm -f "$PORTALS_CONF"
    ok "removed $PORTALS_CONF"
  else
    ok "no user portal config to remove"
  fi

  if [ -f "$RUSTDESK_DROPIN" ]; then
    if [ "${#SUDO[@]}" -eq 0 ]; then
      warn "cannot remove $RUSTDESK_DROPIN without sudo or doas"
    else
      run "${SUDO[@]}" rm -f "$RUSTDESK_DROPIN"
      run "${SUDO[@]}" rmdir "$RUSTDESK_DROPIN_DIR" 2>/dev/null || true
      if [ -d /run/systemd/system ]; then
        run "${SUDO[@]}" systemctl daemon-reload || true
        note "The RustDesk service is still enabled. Stop it with: sudo systemctl disable --now rustdesk"
      fi
    fi
  fi

  if [ -f "$RUSTDESK_WRAPPER" ] && grep -q 'Generated by HyprFixRemote' "$RUSTDESK_WRAPPER" 2>/dev/null; then
    if [ "${#SUDO[@]}" -eq 0 ]; then
      warn "cannot remove $RUSTDESK_WRAPPER without sudo or doas"
    else
      if [ -f "$RUSTDESK_OPENRC" ] && grep -q 'Generated by HyprFixRemote' "$RUSTDESK_OPENRC" 2>/dev/null; then
        if command -v rc-service >/dev/null 2>&1; then
          run "${SUDO[@]}" rc-service rustdesk stop || true
        fi
        if command -v rc-update >/dev/null 2>&1; then
          run "${SUDO[@]}" rc-update del rustdesk default || true
        fi
        run "${SUDO[@]}" rm -f "$RUSTDESK_OPENRC"
        ok "removed $RUSTDESK_OPENRC"
      fi
      run "${SUDO[@]}" rm -f "$RUSTDESK_WRAPPER"
      ok "removed $RUSTDESK_WRAPPER"
    fi
  fi

  run rm -rf "$CACHE_DIR"
  restart_portals
  info "Uninstall done. The xdg-desktop-portal-luminous package is not removed; remove it with your package manager if you want."
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
parse_args() {
  while (($#)); do
    case "$1" in
      --install)   ACTION="install" ;;
      --tui)       ACTION="tui" ;;
      --download-gum)    GUM_DOWNLOAD="yes" ;;
      --no-download-gum) GUM_DOWNLOAD="no" ;;
      --status)    ACTION="status" ;;
      --uninstall) ACTION="uninstall" ;;
      --rustdesk)  RUSTDESK_MODE="yes" ;;
      --no-rustdesk) RUSTDESK_MODE="no" ;;
      --dry-run)   DRY_RUN=1 ;;
      --no-restart) DO_RESTART=0 ;;
      -h|--help)   usage; exit 0 ;;
      --version)   printf 'HyprFixRemote %s\n' "$SCRIPT_VERSION"; exit 0 ;;
      *)           die "unknown option: $1 (try --help)" ;;
    esac
    shift
  done
}

# ---------------------------------------------------------------------------
# Terminal UI (gum)
# ---------------------------------------------------------------------------
# A system gum is used when present. When the script comes from a pipe
# (curl ... | bash) and gum is missing, a temporary copy is downloaded into a
# temp directory and removed when the script exits.
TUI_LABELS=(
  "Fix portals (install, configure, restart, verify)"
  "Show full status"
  "Configure RustDesk service"
  "Revert changes (uninstall)"
  "Toggle dry-run mode"
  "Quit"
)
TUI_ACTIONS=(install status rustdesk uninstall toggle-dryrun quit)
TUI_BUS_STATE="unknown"
GUM_BIN=""
GUM_TMP_DIR=""
# When gum is missing: "yes" downloads a temporary binary, "no" never does,
# "ask" asks the user (local run in a terminal).
GUM_DOWNLOAD="ask"
if [ -z "${BASH_SOURCE[0]:-}" ]; then
  # The script came from stdin (pipe or curl): download gum without asking.
  GUM_DOWNLOAD="yes"
fi

have_tty() {
  [ -t 1 ] || return 1
  if [ -t 0 ]; then return 0; fi
  { : </dev/tty; } 2>/dev/null
}

gum_cleanup() {
  if [ -n "$GUM_TMP_DIR" ] && [ -d "$GUM_TMP_DIR" ]; then
    rm -rf "$GUM_TMP_DIR"
  fi
  GUM_TMP_DIR=""
}

gum_arch() {
  case "$(uname -m)" in
    x86_64|amd64)        printf '%s' "x86_64" ;;
    aarch64|arm64)       printf '%s' "arm64" ;;
    armv7l|armv7*)       printf '%s' "armv7" ;;
    armv6l|armv6*)       printf '%s' "armv6" ;;
    i386|i486|i586|i686)  printf '%s' "i386" ;;
    *)                   return 1 ;;
  esac
}

# Download gum from the latest GitHub release into a temp directory.
download_gum() {
  if ! command -v curl >/dev/null 2>&1; then
    warn "curl is not installed; cannot download gum"
    return 1
  fi
  if ! command -v tar >/dev/null 2>&1; then
    warn "tar is not installed; cannot extract gum"
    return 1
  fi
  local arch ver api url tmp bin
  arch="$(gum_arch || true)"
  if [ -z "$arch" ]; then
    warn "unsupported CPU architecture for gum: $(uname -m)"
    return 1
  fi
  info "gum is not installed; downloading a temporary copy from GitHub"
  api="$(curl -fsSL --max-time 30 https://api.github.com/repos/charmbracelet/gum/releases/latest 2>/dev/null || true)"
  ver="$(printf '%s\n' "$api" | grep -m1 '"tag_name"' | sed -E 's/.*"tag_name"[[:space:]]*:[[:space:]]*"v?([^"]+)".*/\1/' || true)"
  if [ -z "$ver" ]; then
    warn "could not read the latest gum version from GitHub"
    return 1
  fi
  tmp="$(mktemp -d)" || { warn "cannot create a temp directory"; return 1; }
  url="https://github.com/charmbracelet/gum/releases/download/v${ver}/gum_${ver}_Linux_${arch}.tar.gz"
  if ! curl -fsSL --max-time 60 "$url" -o "$tmp/gum.tar.gz"; then
    warn "could not download gum from $url"
    rm -rf "$tmp"
    return 1
  fi
  if ! tar -xzf "$tmp/gum.tar.gz" -C "$tmp"; then
    warn "could not extract the gum archive"
    rm -rf "$tmp"
    return 1
  fi
  bin="$tmp/gum"
  if [ ! -x "$bin" ]; then
    bin="$(ls -1 "$tmp"/gum*/gum 2>/dev/null | head -n 1 || true)"
  fi
  if [ -z "$bin" ] || [ ! -x "$bin" ]; then
    warn "the gum binary was not found in the archive"
    rm -rf "$tmp"
    return 1
  fi
  GUM_TMP_DIR="$tmp"
  GUM_BIN="$bin"
  ok "using temporary gum $ver, removed when the script exits"
  return 0
}

gum_ask_download() {
  local ans=""
  printf '\ngum is not installed. Download a temporary gum binary from GitHub?\n'
  printf 'The binary is removed when the script exits. [y/N] '
  IFS= read -r ans < /dev/tty || ans=""
  case "${ans,,}" in
    y|yes) return 0 ;;
    *)     return 1 ;;
  esac
}

# Make GUM_BIN ready. Returns 1 when gum is not available.
ensure_gum() {
  if [ -n "$GUM_BIN" ] && [ -x "$GUM_BIN" ]; then
    return 0
  fi
  if command -v gum >/dev/null 2>&1; then
    GUM_BIN="$(command -v gum)"
    return 0
  fi
  case "$GUM_DOWNLOAD" in
    yes)
      download_gum
      return $?
      ;;
    no)
      return 1
      ;;
    *)
      if [ -t 0 ] || { : </dev/tty; } 2>/dev/null; then
        if gum_ask_download; then
          download_gum
          return $?
        fi
      fi
      return 1
      ;;
  esac
}

# --- terminal primitives ----------------------------------------------------
TUI_ACTIVE=0
TUI_STTY=""
TUI_ROWS=24
TUI_COLS=80
TUI_PAD=0
TUI_TEXT_W=72
TUI_LOGO_W=105
TUI_USE_BIG=1
TUI_UTF8=0
TUI_LOGO_SPLIT=52
TUI_TAGLINE="remote desktop portals for Hyprland"
TUI_STATUS_LINES=()
TUI_STATUS_EXTRA=()
TUI_DIALOG_LINES=()
TUI_SUDO_ERR=0

TUI_ALT_ON=$'\033[?1049h'
TUI_ALT_OFF=$'\033[?1049l'
TUI_CURSOR_OFF=$'\033[?25l'
TUI_CURSOR_ON=$'\033[?25h'
TUI_WRAP_OFF=$'\033[?7l'
TUI_WRAP_ON=$'\033[?7h'
TUI_CLEAR=$'\033[2J\033[H'
TUI_RESET=$'\033[0m'
TUI_BOLD=$'\033[1m'
TUI_DIM=$'\033[2m'

tui_truecolor() {
  [[ ${COLORTERM:-} == *truecolor* || ${COLORTERM:-} == *24bit* ]] && return 0
  [[ ${TERM:-} == *direct* || ${TERM:-} == *truecolor* || ${TERM:-} == *24bit* ]] && return 0
  return 1
}

if tui_truecolor; then
  TUI_RED=$'\033[38;2;247;118;142m'
  TUI_GREEN=$'\033[38;2;158;206;106m'
  TUI_CYAN=$'\033[38;2;125;207;255m'
  TUI_PURPLE=$'\033[38;2;187;154;247m'
  TUI_TEXT=$'\033[38;2;192;202;245m'
  TUI_DARK=$'\033[38;2;86;95;137m'
  GUM_GREEN='#9ece6a'
  GUM_CYAN='#7dcfff'
  GUM_PURPLE='#bb9af7'
  GUM_TEXT='#c0caf5'
else
  TUI_RED=$'\033[31m'
  TUI_GREEN=$'\033[32m'
  TUI_CYAN=$'\033[36m'
  TUI_PURPLE=$'\033[35m'
  TUI_TEXT=$'\033[39m'
  TUI_DARK=$'\033[90m'
  GUM_GREEN='2'
  GUM_CYAN='6'
  GUM_PURPLE='5'
  GUM_TEXT='7'
fi
# Dark foreground on the green selection bar so the choice stays readable.
GUM_DARK='#1a1b26'

# Wordmark: "HYPRFIX" in green, "REMOTE" in purple (split at column 52).
TUI_LOGO_BIG=(
  '██╗  ██╗██╗   ██╗██████╗ ██████╗ ███████╗██╗██╗  ██╗██████╗ ███████╗███╗   ███╗ ██████╗ ████████╗███████╗'
  '██║  ██║╚██╗ ██╔╝██╔══██╗██╔══██╗██╔════╝██║╚██╗██╔╝██╔══██╗██╔════╝████╗ ████║██╔═══██╗╚══██╔══╝██╔════╝'
  '███████║ ╚████╔╝ ██████╔╝██████╔╝█████╗  ██║ ╚███╔╝ ██████╔╝█████╗  ██╔████╔██║██║   ██║   ██║   █████╗  '
  '██╔══██║  ╚██╔╝  ██╔═══╝ ██╔══██╗██╔══╝  ██║ ██╔██╗ ██╔══██╗██╔══╝  ██║╚██╔╝██║██║   ██║   ██║   ██╔══╝  '
  '██║  ██║   ██║   ██║     ██║  ██║██║     ██║██╔╝ ██╗██║  ██║███████╗██║ ╚═╝ ██║╚██████╔╝   ██║   ███████╗'
  '╚═╝  ╚═╝   ╚═╝   ╚═╝     ╚═╝  ╚═╝╚═╝     ╚═╝╚═╝  ╚═╝╚═╝  ╚═╝╚══════╝╚═╝     ╚═╝ ╚═════╝    ╚═╝   ╚══════╝'
)

# Progress screen state (used while the install runs inside the TUI).
TUI_PROGRESS_ACTIVE=0
TUI_PROGRESS_DIR=""
TUI_PROGRESS_RENDER_PID=""
TUI_LOG_REDIRECTED=0
TUI_LOG_FILE="${XDG_CACHE_HOME:-$HOME/.cache}/HyprFixRemote/install.log"

tui_utf8() {
  [[ $(locale charmap 2>/dev/null) == UTF-8 ]]
}

tui_measure() {
  local size rows cols
  size="$(stty size <&3 2>/dev/null || true)"
  rows="${size%% *}"
  cols="${size##* }"
  [[ $rows =~ ^[0-9]+$ ]] || rows="${LINES:-24}"
  [[ $cols =~ ^[0-9]+$ ]] || cols="${COLUMNS:-80}"
  if (( rows < 1 )); then rows=24; fi
  if (( cols < 1 )); then cols=80; fi
  if (( rows < 10 )); then rows=10; fi
  if (( cols < 40 )); then cols=40; fi
  TUI_ROWS=$rows
  TUI_COLS=$cols

  if (( TUI_UTF8 )) && (( cols >= ${#TUI_LOGO_BIG[0]} + 4 )); then
    TUI_USE_BIG=1
    TUI_LOGO_W=${#TUI_LOGO_BIG[0]}
  else
    TUI_USE_BIG=0
    TUI_LOGO_W=${#TUI_TAGLINE}
  fi
  if (( TUI_LOGO_W < 9 )); then TUI_LOGO_W=9; fi

  TUI_PAD=$(( (cols - TUI_LOGO_W) / 2 ))
  if (( TUI_PAD < 0 )); then TUI_PAD=0; fi

  TUI_TEXT_W=$(( cols - TUI_PAD - 3 ))
  if (( TUI_TEXT_W > 78 )); then TUI_TEXT_W=78; fi
  if (( TUI_TEXT_W < 30 )); then TUI_TEXT_W=30; fi
}

tui_clip() {
  local s="$1" w="$2" suffix='…'
  if (( ! TUI_UTF8 )); then suffix='...'; fi
  if (( w < 1 )); then return 0; fi
  if (( ${#s} <= w )); then
    printf '%s' "$s"
  else
    printf '%s%s' "${s:0:$(( w - ${#suffix} ))}" "$suffix"
  fi
}

tui_open() {
  [ -r /dev/tty ] && [ -w /dev/tty ] || return 1
  exec 3<>/dev/tty || return 1
  TUI_ACTIVE=1
  TUI_STTY="$(stty -g <&3 2>/dev/null || true)"
  TUI_UTF8=0
  if tui_utf8; then TUI_UTF8=1; fi
  export GUM_CHOOSE_SHOW_HELP=false
  export GUM_CONFIRM_SHOW_HELP=false
  export GUM_FILTER_SHOW_HELP=false
  export GUM_INPUT_SHOW_HELP=false
  printf '%s%s%s%s' "$TUI_ALT_ON" "$TUI_CURSOR_OFF" "$TUI_WRAP_OFF" "$TUI_CLEAR" >&3
  trap 'tui_close; exit 130' INT TERM
  return 0
}

tui_close() {
  (( TUI_ACTIVE )) || return 0
  printf '%s%s%s' "$TUI_CURSOR_ON" "$TUI_WRAP_ON" "$TUI_ALT_OFF" >&3 2>/dev/null || true
  if [ -n "$TUI_STTY" ]; then stty "$TUI_STTY" <&3 2>/dev/null || true; fi
  exec 3>&-
  TUI_ACTIVE=0
  trap - INT TERM
  return 0
}

# Writes a whole screen line to fd 3 (the terminal), folded to TUI_TEXT_W.
tui_say() {
  local line tag
  tui_measure
  {
    for line in "$@"; do
      while IFS= read -r tag; do
        printf '%*s%s%s%s\n' "$TUI_PAD" '' "$TUI_DIM" "$tag" "$TUI_RESET"
      done < <(printf '%s\n' "$line" | fold -s -w "$TUI_TEXT_W")
    done
  } >&3 2>/dev/null || true
}

tui_hint() {
  tui_measure
  printf '%*s%s%s%s\n' "$TUI_PAD" '' "$TUI_DIM" "$1" "$TUI_RESET" >&3 2>/dev/null || true
}

# Number of lines that fold produces for one text.
tui_wrap_count() {
  local n=0 line
  while IFS= read -r line; do n=$(( n + 1 )); done \
    < <(printf '%s\n' "$1" | fold -s -w "$2")
  printf '%s' "$n"
}

# Run a gum widget that draws below the current frame. When the terminal is
# resized, redraw with the redraw function and start the widget again.
# The widget answer (stdout) goes to the caller.
tui_widget_raw() {
  local redraw="$1"
  shift
  local pid rc resized=0

  trap 'resized=1' WINCH
  while :; do
    resized=0
    "$redraw"
    "$GUM_BIN" "$@" </dev/tty 2>&3 &
    pid=$!
    while :; do
      wait "$pid" 2>/dev/null
      rc=$?
      if ! kill -0 "$pid" 2>/dev/null; then break; fi
      if (( resized )); then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
        break
      fi
    done
    if (( resized )); then
      resized=0
      continue
    fi
    break
  done
  trap - WINCH
  return "$rc"
}

# Draw the wordmark, a question and description lines on the alternate screen.
#   tui_frame "question" "description line" ...
tui_frame() {
  local question="${1:-}"
  shift || true
  local line pad tag tpad big=0

  tui_measure
  if (( TUI_USE_BIG )) && (( TUI_ROWS >= 20 )); then big=1; fi
  {
    printf '%s' "$TUI_CLEAR"

    if (( big )); then
      local left right
      for line in "${TUI_LOGO_BIG[@]}"; do
        left="${line:0:TUI_LOGO_SPLIT}"
        right="${line:TUI_LOGO_SPLIT}"
        printf '%*s%s%s%s%s%s%s\n' "$TUI_PAD" '' \
          "$TUI_PURPLE$TUI_BOLD" "$left" \
          "$TUI_PURPLE$TUI_BOLD" "$right" \
          "$TUI_RESET"
      done
    else
      printf '%*s%s%sHyprFix%s%sRemote%s\n' "$TUI_PAD" '' \
        "$TUI_PURPLE$TUI_BOLD" "$TUI_RESET" \
        "$TUI_PURPLE$TUI_BOLD" "$TUI_RESET"
    fi

    if (( TUI_ROWS >= 14 )); then
      tag="$TUI_TAGLINE"
      tpad=$(( TUI_PAD + (TUI_LOGO_W - ${#tag}) / 2 ))
      if (( tpad < 0 )); then tpad=0; fi
      printf '%*s%s%s%s\n' "$tpad" '' "$TUI_DIM" "$tag" "$TUI_RESET"
    fi
    printf '\n'

    if [ -n "$question" ]; then
      while IFS= read -r line; do
        printf '%*s%s%s%s\n' "$TUI_PAD" '' "$TUI_PURPLE$TUI_BOLD" "$line" "$TUI_RESET"
      done < <(printf '%s\n' "$question" | fold -s -w "$TUI_TEXT_W")
      printf '\n'
    fi

    for line in "$@"; do
      while IFS= read -r tag; do
        printf '%*s%s%s%s\n' "$TUI_PAD" '' "$TUI_DIM" "$tag" "$TUI_RESET"
      done < <(printf '%s\n' "$line" | fold -s -w "$TUI_TEXT_W")
    done
  } >&3 2>/dev/null || true
}

# Redraw for the sudo password screen (tui_widget_raw calls it, also after a
# resize). No timeout: the input waits until Enter.
tui_draw_sudo_prompt() {
  local -a extra=()
  if (( TUI_SUDO_ERR )); then
    extra=("Wrong password, try again.")
  fi
  tui_frame "Insert Your Sudo Password" \
    "sudo needs your password to install packages and files." \
    "The password goes only to sudo and is not saved." \
    "${extra[@]}"
  tui_measure
  tui_hint 'Enter: confirm   Esc: back to the menu'
}

# Ask for the sudo password inside the TUI. There is no timeout. Repeats while
# sudo rejects the password. Returns 0 when sudo accepts it, 130 on cancel.
tui_sudo_password() {
  local pw status

  TUI_SUDO_ERR=0
  while :; do
    status=0
    pw="$(tui_widget_raw tui_draw_sudo_prompt \
      input \
        --password \
        --char-limit 0 \
        --prompt '> ' \
        --placeholder 'password' \
        --prompt.foreground "$GUM_PURPLE" \
        --cursor.foreground "$GUM_PURPLE" \
        --placeholder.foreground "$GUM_DARK")" || status=$?
    if (( status != 0 )); then
      return 130
    fi
    if printf '%s\n' "$pw" | "${SUDO[@]}" -S -v >/dev/null 2>&1; then
      pw=""
      return 0
    fi
    pw=""
    TUI_SUDO_ERR=1
  done
}

# Redraw for tui_yes_no (tui_widget_raw calls it, also after a resize).
tui_draw_yesno() {
  tui_frame "" "${TUI_DIALOG_LINES[@]}"
  tui_measure
  tui_hint 'Up/Down: move   Enter: confirm   Esc: back'
  export GUM_CHOOSE_PADDING="0 0 0 $TUI_PAD"
}

# Yes/No question. Yes is always listed first; the safe default is preselected.
# Returns 0 for Yes, 1 for No, 2 when the question was cancelled (Esc/Ctrl-C).
tui_yes_no() {
  local question="$1" default="$2"
  shift 2
  local selected="Yes" choice status=0

  [ "$default" = "no" ] && selected="No"
  TUI_DIALOG_LINES=("$@")

  choice="$(tui_widget_raw tui_draw_yesno \
    choose \
      --height 2 \
      --header "$question" \
      --header.foreground "$GUM_PURPLE" \
      --cursor.foreground "$GUM_PURPLE" \
      --item.foreground "$GUM_PURPLE" \
      --selected.foreground "$GUM_DARK" \
      --selected.background "$GUM_PURPLE" \
      --selected "$selected" \
      -- Yes No)" || status=$?

  (( status == 0 )) || return 2
  [ "$choice" = "Yes" ]
}

tui_probe_bus() {
  local out
  out="$(portal_bus_introspection)"
  if [ -z "$out" ]; then
    TUI_BUS_STATE="unknown"
  elif grep -q 'org.freedesktop.portal.RemoteDesktop' <<<"$out"; then
    TUI_BUS_STATE="yes"
  else
    TUI_BUS_STATE="no"
  fi
}

# Display name for the init system: "systemd" -> "SystemD".
tui_init_display() {
  case "$INIT_SYSTEM" in
    systemd) printf 'SystemD' ;;
    openrc)  printf 'OpenRC' ;;
    runit)   printf 'Runit' ;;
    s6)      printf 's6' ;;
    dinit)   printf 'Dinit' ;;
    *)       printf 'Unknown' ;;
  esac
}

# Status rows as "LABEL|value": core rows always fit, extra rows only when
# the window is tall enough.
tui_status_lines() {
  local kind
  TUI_STATUS_LINES=()
  TUI_STATUS_EXTRA=()
  TUI_STATUS_LINES+=("DISTRIBUTION|$FAMILY ($PRETTY_NAME)")
  TUI_STATUS_LINES+=("INIT SYSTEM|$(tui_init_display)")
  TUI_STATUS_LINES+=("DESKTOP|${XDG_CURRENT_DESKTOP:-unset}")
  case "$TUI_BUS_STATE" in
    yes) kind="RemoteDesktop available" ;;
    no)  kind="RemoteDesktop NOT available" ;;
    *)   kind="not checked" ;;
  esac
  TUI_STATUS_EXTRA+=("PORTAL|$kind")
  if (( DRY_RUN )); then
    kind="dry-run (nothing is changed)"
    # Keep the dry-run warning visible in small windows.
    TUI_STATUS_EXTRA=("MODE|$kind" "${TUI_STATUS_EXTRA[@]}")
  else
    kind="normal"
    TUI_STATUS_EXTRA+=("MODE|$kind")
  fi
}

# One status row: bold uppercase label in purple, value in light text.
tui_status_row() {
  local row="$1"
  local label="${row%%|*}"
  local value="${row#*|}" w
  w=$(( TUI_TEXT_W - 16 ))
  if (( w < 8 )); then w=8; fi
  value="$(tui_clip "$value" "$w")"
  printf '%*s%s%s%s  %s%s%s\n' "$TUI_PAD" '' \
    "$TUI_PURPLE$TUI_BOLD" "$(printf '%-14s' "$label")" "$TUI_RESET" \
    "$TUI_TEXT" "$value" "$TUI_RESET"
}

# Top part of the menu screen: wordmark, title, description and status rows.
# It adapts to the window: optional parts drop out on small terminals, and
# the area left for the widget below (question, header, items, one margin
# line) is always kept free.
tui_menu_frame() {
  local title="What do you want to do?"
  local -a desc=("ScreenCast and RemoteDesktop portals for Hyprland.")
  local line row i title_h desc_h=0

  tui_measure
  title_h="$(tui_wrap_count "$title" "$TUI_TEXT_W")"
  for line in "${desc[@]}"; do
    desc_h=$(( desc_h + $(tui_wrap_count "$line" "$TUI_TEXT_W") ))
  done
  local core=${#TUI_STATUS_LINES[@]} extra_n=${#TUI_STATUS_EXTRA[@]}
  local avail=$(( TUI_ROWS - 12 ))
  if (( avail < 5 )); then avail=5; fi

  # Fixed lines: logo, blank, title, blank, core status rows. The question,
  # widget block and the hint line below it are reserved outside this frame.
  local total=$(( 1 + 1 + title_h + 1 + core ))
  local show_desc=0 show_tag=0 big=0 extras=0
  if (( total + desc_h + 1 <= avail )); then
    show_desc=1
    total=$(( total + desc_h + 1 ))
  fi
  while (( extras < extra_n && total + 1 <= avail )); do
    extras=$(( extras + 1 ))
    total=$(( total + 1 ))
  done
  if (( total + 1 <= avail )); then show_tag=1; total=$(( total + 1 )); fi
  if (( TUI_USE_BIG )) && (( total + 5 <= avail )); then big=1; fi

  {
    printf '%s' "$TUI_CLEAR"
    if (( big )); then
      for line in "${TUI_LOGO_BIG[@]}"; do
        printf '%*s%s%s%s%s%s%s\n' "$TUI_PAD" '' \
          "$TUI_PURPLE$TUI_BOLD" "${line:0:TUI_LOGO_SPLIT}" \
          "$TUI_PURPLE$TUI_BOLD" "${line:TUI_LOGO_SPLIT}" "$TUI_RESET"
      done
    else
      printf '%*s%s%sHyprFix%s%sRemote%s\n' "$TUI_PAD" '' \
        "$TUI_PURPLE$TUI_BOLD" "$TUI_RESET" \
        "$TUI_PURPLE$TUI_BOLD" "$TUI_RESET"
    fi
    if (( show_tag )); then
      local tag="$TUI_TAGLINE" tpad
      tpad=$(( TUI_PAD + (TUI_LOGO_W - ${#tag}) / 2 ))
      if (( tpad < 0 )); then tpad=0; fi
      printf '%*s%s%s%s\n' "$tpad" '' "$TUI_DIM" "$tag" "$TUI_RESET"
    fi
    printf '\n'
    while IFS= read -r line; do
      printf '%*s%s%s%s\n' "$TUI_PAD" '' "$TUI_PURPLE$TUI_BOLD" "$line" "$TUI_RESET"
    done < <(printf '%s\n' "$title" | fold -s -w "$TUI_TEXT_W")
    printf '\n'
    if (( show_desc )); then
      for line in "${desc[@]}"; do
        while IFS= read -r row; do
          printf '%*s%s%s%s\n' "$TUI_PAD" '' "$TUI_DIM" "$row" "$TUI_RESET"
        done < <(printf '%s\n' "$line" | fold -s -w "$TUI_TEXT_W")
      done
      printf '\n'
    fi
    for row in "${TUI_STATUS_LINES[@]}"; do tui_status_row "$row"; done
    for (( i = 0; i < extras; i++ )); do tui_status_row "${TUI_STATUS_EXTRA[i]}"; done
  } >&3 2>/dev/null || true
}

# Draw the menu screen: frame, question, the choices (all purple) and the
# hint line below them. $1 is the selected index.
tui_draw_menu() {
  local sel="${1:-0}" i label
  tui_menu_frame
  tui_measure
  {
    printf '\n'
    printf '%*s%s%sWhat do you want to do?%s\n' "$TUI_PAD" '' "$TUI_PURPLE$TUI_BOLD" "$TUI_RESET"
    printf '\n'
    printf '%*s%s%sChoose an action:%s\n' "$TUI_PAD" '' "$TUI_PURPLE$TUI_BOLD" "$TUI_RESET"
    for (( i = 0; i < ${#TUI_LABELS[@]}; i++ )); do
      label="$(tui_clip "${TUI_LABELS[i]}" "$(( TUI_TEXT_W - 2 ))")"
      if (( i == sel )); then
        printf '%*s%s> %s%s\n' "$TUI_PAD" '' "$TUI_PURPLE$TUI_BOLD" "$label" "$TUI_RESET"
      else
        printf '%*s%s  %s%s\n' "$TUI_PAD" '' "$TUI_PURPLE" "$label" "$TUI_RESET"
      fi
    done
    printf '%*s%s%sUp/Down: move   Enter: choose   Esc: quit%s\n' "$TUI_PAD" '' "$TUI_DARK" "$TUI_RESET"
  } >&3 2>/dev/null || true
}

# Redraw only the choices, in place: no screen clear, so moving the selection
# does not flash. The cursor sits on the line after the hint; move up to the
# first choice, rewrite the choices, then go back below the hint.
tui_redraw_choices() {
  local sel="${1:-0}" i label
  tui_measure
  {
    printf '\033[%dA' "$(( ${#TUI_LABELS[@]} + 1 ))"
    for (( i = 0; i < ${#TUI_LABELS[@]}; i++ )); do
      label="$(tui_clip "${TUI_LABELS[i]}" "$(( TUI_TEXT_W - 2 ))")"
      if (( i == sel )); then
        printf '\r\033[K%*s%s> %s%s\n' "$TUI_PAD" '' "$TUI_PURPLE$TUI_BOLD" "$label" "$TUI_RESET"
      else
        printf '\r\033[K%*s%s  %s%s\n' "$TUI_PAD" '' "$TUI_PURPLE" "$label" "$TUI_RESET"
      fi
    done
    printf '\n'
  } >&3 2>/dev/null || true
}

# Menu keys: the menu is drawn by the script, so the hint line can sit below
# the choices (gum choose erases everything below its own cursor). Reads keys
# from fd 3; moving the selection redraws only the choices, a window resize
# redraws the whole screen. Sets TUI_MENU_CHOICE, returns 0, or returns 130 on
# Esc/Ctrl-C or when the terminal goes away.
tui_menu_select() {
  local count="$1" sel="${2:-0}" key c1 c2 rc saved

  saved="$(stty -g <&3 2>/dev/null || true)"
  TUI_RESIZED=0
  trap 'TUI_RESIZED=1' WINCH
  while :; do
    tui_draw_menu "$sel"
    stty -echo -icanon min 1 time 0 <&3 2>/dev/null || true
    while :; do
      if (( TUI_RESIZED )); then
        TUI_RESIZED=0
        break
      fi
      key=""
      rc=0
      IFS= read -rsn1 -t 0.2 key <&3 || rc=$?
      if (( rc != 0 )); then
        # 128+n: timeout, keep waiting. Any other error: terminal is gone.
        if (( rc <= 128 )); then
          if [ -n "$saved" ]; then stty "$saved" <&3 2>/dev/null || true; fi
          trap - WINCH
          return 130
        fi
        continue
      fi
      case "$key" in
        ''|$'\r'|$'\n')
          if [ -n "$saved" ]; then stty "$saved" <&3 2>/dev/null || true; fi
          trap - WINCH
          TUI_MENU_CHOICE=$sel
          return 0
          ;;
        $'\033')
          c1=""
          c2=""
          IFS= read -rsn1 -t 0.15 c1 <&3 || true
          if [ "$c1" = '[' ] || [ "$c1" = 'O' ]; then
            IFS= read -rsn1 -t 0.15 c2 <&3 || true
            case "$c2" in
              A) sel=$(( (sel - 1 + count) % count )); tui_redraw_choices "$sel" ;;
              B) sel=$(( (sel + 1) % count )); tui_redraw_choices "$sel" ;;
            esac
            continue
          fi
          if [ -n "$saved" ]; then stty "$saved" <&3 2>/dev/null || true; fi
          trap - WINCH
          return 130
          ;;
        k|K)
          sel=$(( (sel - 1 + count) % count ))
          tui_redraw_choices "$sel"
          ;;
        j|J)
          sel=$(( (sel + 1) % count ))
          tui_redraw_choices "$sel"
          ;;
        q|Q)
          if [ -n "$saved" ]; then stty "$saved" <&3 2>/dev/null || true; fi
          trap - WINCH
          return 130
          ;;
        [1-9])
          if (( key >= 1 && key <= count )); then
            if [ -n "$saved" ]; then stty "$saved" <&3 2>/dev/null || true; fi
            trap - WINCH
            TUI_MENU_CHOICE=$(( key - 1 ))
            return 0
          fi
          ;;
      esac
    done
  done
}

# Pause after an action ran with the TUI closed (normal terminal screen).
tui_pause_plain() {
  printf '\n%sPress Enter to return to the menu...%s' "$C_DIM" "$C_RESET"
  IFS= read -r _ </dev/tty || true
}

tui_run_action() {
  case "$1" in
    status)   do_status ;;
    rustdesk) configure_rustdesk ;;
  esac
}

# --- progress screen --------------------------------------------------------
# Used for the install action: stdout/stderr go to the log file, the renderer
# draws phases + last log line on fd 3.
progress_phase() {
  [ "${TUI_PROGRESS_ACTIVE:-0}" = "1" ] || return 0
  [ -n "${TUI_PROGRESS_DIR:-}" ] || return 0
  printf '%s\n' "$1" >>"$TUI_PROGRESS_DIR/phases"
  local n
  n="$(wc -l <"$TUI_PROGRESS_DIR/phases")"
  printf '%s\n' "$(( n - 1 ))" >"$TUI_PROGRESS_DIR/current"
}

# One screen line, padded to the same column as the wizard.
# Tags: A accent-bold, D dim, G green, R red, P plain.
tui_progress_line() {
  local tag="$1" text="$2" color=''
  case "$tag" in
    A) color="$TUI_PURPLE$TUI_BOLD" ;;
    D) color="$TUI_DIM" ;;
    G) color="$TUI_GREEN" ;;
    R) color="$TUI_RED" ;;
  esac
  text="$(tui_clip "$text" "$TUI_TEXT_W")"
  printf '%*s%s%s%s\033[K\n' "$TUI_PAD" '' "$color" "$text" "$TUI_RESET"
}

tui_progress_start() {
  [ "${TUI_PROGRESS_ACTIVE:-0}" = "1" ] && return 0
  [ -r /dev/tty ] && [ -w /dev/tty ] || return 1

  exec 3<>/dev/tty || return 1
  TUI_ACTIVE=1
  TUI_STTY="$(stty -g <&3 2>/dev/null || true)"
  TUI_UTF8=0
  if tui_utf8; then TUI_UTF8=1; fi
  printf '%s%s%s%s' "$TUI_ALT_ON" "$TUI_CURSOR_OFF" "$TUI_WRAP_OFF" "$TUI_CLEAR" >&3

  if ! mkdir -p "$(dirname "$TUI_LOG_FILE")" 2>/dev/null; then
    tui_close
    return 1
  fi
  : >"$TUI_LOG_FILE" 2>/dev/null || { tui_close; return 1; }
  TUI_PROGRESS_DIR="$(mktemp -d "${TMPDIR:-/tmp}/hyprfixremote-tui.XXXXXX")" || { tui_close; return 1; }
  : >"$TUI_PROGRESS_DIR/phases"
  printf '0\n' >"$TUI_PROGRESS_DIR/current"
  printf 'running\n' >"$TUI_PROGRESS_DIR/status"
  {
    printf 'HyprFixRemote %s install log\n' "$SCRIPT_VERSION"
    printf 'Date: %s\n' "$(date 2>/dev/null || true)"
    printf 'User: %s   Desktop: %s\n\n' "$(id -un 2>/dev/null || echo unknown)" "${XDG_CURRENT_DESKTOP:-unset}"
  } >>"$TUI_LOG_FILE" 2>/dev/null || true
  local offset
  offset="$(wc -c <"$TUI_LOG_FILE" 2>/dev/null | tr -d ' ' || echo 0)"

  ( tui_progress_renderer "$TUI_PROGRESS_DIR" "$offset" ) &
  TUI_PROGRESS_RENDER_PID=$!
  TUI_PROGRESS_ACTIVE=1

  # Keep the real terminal on fd 4/5, then send all output to the log file.
  exec 4>&1 5>&2
  exec >>"$TUI_LOG_FILE" 2>&1
  TUI_LOG_REDIRECTED=1
  trap 'exit 130' INT TERM
  return 0
}

tui_progress_renderer() {
  local dir="$1" offset="$2"
  local -a frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  local ok_mark='✓' fail_mark='✗' wait_mark='·' more_mark='…'
  if (( ! TUI_UTF8 )); then
    frames=('|' '/' '-' '\')
    ok_mark='OK'; fail_mark='XX'; wait_mark='-'; more_mark='...'
  fi
  local tick=0 start=$SECONDS elapsed last current status i mark tag
  local maxshow first n_lines
  set +e
  exec 2>/dev/null

  while [[ ! -e $dir/stop ]]; do
    local -a phases=()
    mapfile -t phases <"$dir/phases" 2>/dev/null
    current="$(cat "$dir/current" 2>/dev/null || echo 0)"
    status="$(cat "$dir/status" 2>/dev/null || echo running)"
    [[ $current =~ ^[0-9]+$ ]] || current=0
    elapsed=$(( SECONDS - start ))

    tui_measure
    n_lines=$(( TUI_ROWS - 4 ))
    (( n_lines < 6 )) && n_lines=6

    {
      printf '\033[H'

      if (( TUI_USE_BIG )) && (( TUI_ROWS >= 28 )); then
        local left right
        for i in "${TUI_LOGO_BIG[@]}"; do
          left="${i:0:TUI_LOGO_SPLIT}"
          right="${i:TUI_LOGO_SPLIT}"
          printf '%*s%s%s%s%s%s%s\033[K\n' "$TUI_PAD" '' \
            "$TUI_PURPLE$TUI_BOLD" "$left" \
            "$TUI_PURPLE$TUI_BOLD" "$right" \
            "$TUI_RESET"
        done
        tui_progress_line D "$TUI_TAGLINE"
        printf '\n'
        n_lines=$(( n_lines - ${#TUI_LOGO_BIG[@]} - 2 ))
      else
        printf '%*s%s%sHyprFix%s%sRemote%s\033[K\n' "$TUI_PAD" '' \
          "$TUI_PURPLE$TUI_BOLD" "$TUI_RESET" \
          "$TUI_PURPLE$TUI_BOLD" "$TUI_RESET"
        tui_progress_line D "$TUI_TAGLINE"
        printf '\n'
        n_lines=$(( n_lines - 3 ))
      fi

      maxshow=$(( n_lines - 5 ))
      (( maxshow < 3 )) && maxshow=3
      first=0
      (( ${#phases[@]} > maxshow )) && first=$(( ${#phases[@]} - maxshow ))
      if (( first > 0 )); then
        tui_progress_line D "$more_mark $first earlier phase(s)"
      fi

      for (( i = first; i < ${#phases[@]}; i++ )); do
        tag=P
        if (( i < current )); then
          mark=$ok_mark; tag=G
        elif (( i == current )); then
          if [[ $status == failed ]]; then mark=$fail_mark; tag=R
          elif [[ $status == done ]]; then mark=$ok_mark; tag=G
          else mark=${frames[tick % ${#frames[@]}]}; tag=A; fi
        else
          mark=$wait_mark; tag=D
        fi
        tui_progress_line "$tag" "$mark ${phases[i]}"
      done
      if (( ${#phases[@]} == 0 )); then
        tui_progress_line A "${frames[tick % ${#frames[@]}]} Preparing..."
      fi

      printf '\n'
      last="$(tail -c +$(( offset + 1 )) "$TUI_LOG_FILE" 2>/dev/null |
        sed -e $'s/\033\\[[0-9;?]*[A-Za-z]//g' |
        sed '/^[[:space:]]*$/d' | tail -n 1)"
      tui_progress_line D "  ${last:-working...}"

      printf '\n'
      if (( DRY_RUN )); then
        tui_progress_line D "dry run - nothing will be changed"
      fi
      tui_progress_line D "elapsed $(( elapsed / 60 ))m$(( elapsed % 60 ))s   log: $TUI_LOG_FILE"

      printf '\033[J'
    } >&3

    sleep 0.15
    tick=$(( tick + 1 ))
  done
}

tui_progress_exit() {
  local rc="${1:-0}"
  (( TUI_PROGRESS_ACTIVE )) || return 0
  TUI_PROGRESS_ACTIVE=0

  local dir="$TUI_PROGRESS_DIR"
  if [ -n "$dir" ]; then
    if (( rc == 0 )); then printf 'done\n' >"$dir/status" 2>/dev/null
    else printf 'failed\n' >"$dir/status" 2>/dev/null; fi
    : >"$dir/stop" 2>/dev/null
  fi

  if [ -n "$TUI_PROGRESS_RENDER_PID" ]; then
    kill "$TUI_PROGRESS_RENDER_PID" 2>/dev/null || true
    wait "$TUI_PROGRESS_RENDER_PID" 2>/dev/null || true
    TUI_PROGRESS_RENDER_PID=""
  fi

  # Restore the real stdout/stderr, then leave the alternate screen.
  if (( TUI_LOG_REDIRECTED )); then
    exec 1>&4 2>&5 4>&- 5>&-
    TUI_LOG_REDIRECTED=0
  fi
  printf '%s%s%s' "$TUI_CURSOR_ON" "$TUI_WRAP_ON" "$TUI_ALT_OFF" >&3 2>/dev/null || true
  if [ -n "$TUI_STTY" ]; then stty "$TUI_STTY" <&3 2>/dev/null || true; fi

  {
    printf '\n'
    if (( rc == 0 )); then
      if (( DRY_RUN )); then
        printf '%s%s%s HyprFixRemote: dry run finished. Nothing was changed.\n' "$TUI_GREEN" "$TUI_BOLD" "$TUI_RESET"
      else
        printf '%s%s%s HyprFixRemote: remote desktop portals are ready.\n' "$TUI_GREEN" "$TUI_BOLD" "$TUI_RESET"
        printf '  Next: start a RustDesk connection or screen sharing.\n'
        printf '  A screen picker appears: choose the monitor to share.\n'
      fi
      printf '  Log: %s\n' "$TUI_LOG_FILE"
    else
      printf '%s%s%s HyprFixRemote: setup did not finish (exit %s).\n' "$TUI_RED" "$TUI_BOLD" "$TUI_RESET" "$rc"
      printf '  Last log lines:\n'
      tail -n 12 "$TUI_LOG_FILE" 2>/dev/null | sed 's/^/    /'
      printf '  Full log: %s\n' "$TUI_LOG_FILE"
      printf '  See docs/troubleshooting.md for common fixes.\n'
    fi
    printf '\n'
  } >&3 2>/dev/null || true

  exec 3>&-
  TUI_ACTIVE=0
  trap - INT TERM
  if [ -n "$dir" ]; then rm -rf "$dir"; fi
  TUI_PROGRESS_DIR=""
  return 0
}

tui_run_install() {
  if ! tui_progress_start; then
    do_install || true
    return 0
  fi
  do_install || true
  tui_progress_exit "${INSTALL_RC:-0}"
}

tui_run_main() {
  local choice action sel=0 i yn=0 pw_rc=0
  while true; do
    tui_probe_bus
    if ! tui_open; then
      return 1
    fi
    tui_status_lines
    if ! tui_menu_select "${#TUI_LABELS[@]}" "$sel"; then
      tui_close
      return 0
    fi
    sel="${TUI_MENU_CHOICE:-0}"
    choice="${TUI_LABELS[$sel]}"
    action="${TUI_ACTIONS[$sel]}"
    case "$action" in
      quit)
        tui_close
        return 0
        ;;
      toggle-dryrun)
        DRY_RUN=$((1 - DRY_RUN))
        tui_close
        ;;
      uninstall)
        yn=0
        tui_yes_no "Revert the changes made by HyprFixRemote?" no \
          "This restores the previous portal config (when a backup exists)" \
          "and removes the RustDesk service files made by this script." \
          "" \
          "Packages stay installed. Nothing else is touched." || yn=$?
        tui_close
        if (( yn == 0 )); then
          do_uninstall || true
          tui_pause_plain
        fi
        ;;
      install)
        # Gentoo (and derivatives): ask whether to use prebuilt binary
        # packages instead of compiling from source.
        if [ "$FAMILY" = "gentoo" ]; then
          yn=0
          tui_yes_no "Do you want to install the packages with binary files?" yes \
            "Gentoo can use prebuilt binary packages (binpkgs) from your" \
            "binary repository instead of compiling them from source." \
            "" \
            "Yes: use binary packages when available (faster)." \
            "No: build from source with the normal emerge flags." || yn=$?
          if (( yn == 2 )); then
            tui_close
            continue
          fi
          if (( yn == 0 )); then
            PKG_INSTALL=(emerge --noreplace --getbinpkg)
          else
            PKG_INSTALL=(emerge --noreplace)
          fi
        fi
        # sudo: ask for the password inside the TUI (no timeout), then keep
        # the sudo timestamp fresh while the install runs.
        if [ "${#SUDO[@]}" -gt 0 ] && (( ! DRY_RUN )) && [ "${SUDO[0]##*/}" = "sudo" ]; then
          pw_rc=0
          tui_sudo_password || pw_rc=$?
          if (( pw_rc != 0 )); then
            tui_close
            continue
          fi
          sudo_keepalive_start
        fi
        tui_close
        # doas has no validate mode: ask on the normal terminal instead.
        if [ "${#SUDO[@]}" -gt 0 ] && (( ! DRY_RUN )) && [ "${SUDO[0]##*/}" != "sudo" ]; then
          if ! sudo_preauth; then
            warn "sudo authentication failed; nothing was changed."
            tui_pause_plain
            continue
          fi
        fi
        tui_run_install
        sudo_keepalive_stop
        tui_pause_plain
        ;;
      *)
        tui_close
        tui_run_action "$action" || true
        tui_pause_plain
        ;;
    esac
  done
}

# Runs on any exit: stop the progress screen, restore the terminal, remove the
# temporary gum.
hyprfix_on_exit() {
  local rc="${1:-0}"
  sudo_keepalive_stop
  if [ "${TUI_PROGRESS_ACTIVE:-0}" = "1" ]; then
    tui_progress_exit "$rc"
  fi
  if [ "${TUI_ACTIVE:-0}" = "1" ]; then
    tui_close
  fi
  gum_cleanup
}

# ---------------------------------------------------------------------------
# Install flow and entry point
# ---------------------------------------------------------------------------
do_install() {
  INSTALL_RC=0
  progress_phase "Checking the system"

  if [[ "${XDG_CURRENT_DESKTOP:-}" != *[Hh]yprland* ]]; then
    warn "this does not look like a Hyprland session (XDG_CURRENT_DESKTOP=${XDG_CURRENT_DESKTOP:-unset})"
  fi

  info "HyprFixRemote $SCRIPT_VERSION: remote desktop portals for Hyprland"

  progress_phase "Installing the portal packages"
  configure_distro

  if [ "$FAMILY" = "nixos" ] || [ "$FAMILY" = "unknown" ]; then
    manual_instructions
  else
    print_missing_packages
    install_packages "runtime" "${RUNTIME_PKGS[@]}"
  fi

  progress_phase "Installing xdg-desktop-portal-luminous"
  if [ "$FAMILY" != "nixos" ] && [ "$FAMILY" != "unknown" ]; then
    install_luminous
  fi

  progress_phase "Writing the portal config"
  write_portals_conf

  progress_phase "Setting up the RustDesk service"
  case "$RUSTDESK_MODE" in
    yes) configure_rustdesk ;;
    auto)
      if rustdesk_present; then
        configure_rustdesk
      else
        note "RustDesk is not installed; skipping the RustDesk service setup."
      fi
      ;;
    no) info "Skipping the RustDesk service setup (--no-rustdesk)" ;;
  esac

  progress_phase "Restarting the portal"
  restart_portals

  progress_phase "Checking the portal"

  if ! verify_portal; then
    printf '\n'
    warn "the setup is written, but the portal check did not pass yet."
    warn "Log out of Hyprland and log in again, then run: $SELF_CMD --status"
    INSTALL_RC=1
    return 0
  fi

  printf '\n'
  info "Done. Remote desktop portals are ready for Hyprland."
  note "When a remote session starts, a screen picker appears: choose the monitor to share."
  note "Browsers and OBS also use the luminous ScreenCast backend now (still works, different picker)."
  note "If something still fails, log out and back in, then check: $SELF_CMD --status"
  return 0
}

main() {
  parse_args "$@"

  if [ "${EUID:-$(id -u)}" -eq 0 ]; then
    die "run this script as your normal user, not as root. It asks for sudo (or doas) when needed."
  fi

  if command -v sudo >/dev/null 2>&1; then
    SUDO=(sudo)
  elif command -v doas >/dev/null 2>&1; then
    SUDO=(doas)
  else
    SUDO=()
  fi

  trap 'hyprfix_on_exit $?' EXIT

  detect_distro
  detect_init

  case "$ACTION" in
    status)    do_status; return 0 ;;
    uninstall) do_uninstall; return 0 ;;
  esac

  if [ "$ACTION" = "menu" ]; then
    if have_tty; then
      if ensure_gum; then
        ACTION="tui"
      else
        warn "gum is not available, so the TUI cannot start. Running the classic install."
        warn "Install gum (https://github.com/charmbracelet/gum), pass --download-gum, or run the script with curl."
        ACTION="install"
      fi
    else
      ACTION="install"
    fi
  fi

  if [ "$ACTION" = "tui" ]; then
    if ! have_tty; then
      die "the TUI needs an interactive terminal. Use --install for the non-interactive run."
    fi
    if ! ensure_gum; then
      die "gum is not installed. Install gum (https://github.com/charmbracelet/gum), pass --download-gum (temporary binary, removed at exit), run the script with curl, or use --install for the classic install."
    fi
    # The TUI opens /dev/tty itself, so it also works with curl ... | bash.
    tui_run_main || die "cannot open /dev/tty for the TUI"
    gum_cleanup
    return 0
  fi

  do_install
  return "${INSTALL_RC:-0}"
}

# Run main when executed directly or piped into bash (BASH_SOURCE is empty).
# Do not run main when the script is sourced.
if [[ -z "${BASH_SOURCE[0]:-}" || "${BASH_SOURCE[0]:-}" == "${0}" ]]; then
  main "$@"
fi

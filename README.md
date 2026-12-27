<p align="center">
  <img src="assets/icon.png" alt="HyprFixRemote logo" width="220">
</p>

<h1 align="center">HyprFixRemote</h1>

<p align="center">
  <strong>Make remote desktop work on Hyprland.</strong>
</p>

<p align="center">
  <a href="https://hypr.land"><img src="https://img.shields.io/badge/Hyprland-00D4AA?style=flat-square&logo=hyprland&logoColor=black" alt="Hyprland"></a>
  <a href="https://www.gnu.org/software/bash/"><img src="https://img.shields.io/badge/Bash-121011?style=flat-square&logo=gnubash&logoColor=white" alt="Bash"></a>
  <a href="https://kernel.org/"><img src="https://img.shields.io/badge/Linux-FCC624?style=flat-square&logo=linux&logoColor=black" alt="Linux"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow.svg?style=flat-square" alt="License: MIT"></a>
</p>

**HyprFixRemote** is a lightweight Bash utility for configuring remote desktop and screen sharing on **Hyprland**.

It sets up the required **XDG Desktop Portal** backends so remote desktop applications like **RustDesk** can capture your screen and handle remote keyboard and mouse input through Wayland.

It works across multiple Linux distributions and does not depend on **systemd**. It also includes a **user-friendly TUI** for managing portal configuration, checking system status and reverting changes.

## Requirements

- A working **Hyprland** session.
- A **Remote Desktop application** (e.g. RustDesk).
- `sudo` or `doas` for system-level operations.
- An internet connection for package installation and source builds.

## Installation

You can run HyprFixRemote directly using `curl`:

```bash
curl -fsSL https://raw.githubusercontent.com/pxradiso/hyprfixremote/main/HyprFixRemote.sh | bash
```

Or clone the repository:

```bash
git clone https://github.com/pxradiso/hyprfixremote
cd hyprfixremote
chmod +x HyprFixRemote.sh
./HyprFixRemote.sh
```

## Usage

Start HyprFixRemote inside an active Hyprland session:

```bash
./HyprFixRemote.sh
```

The script opens an interactive TUI made with [gum](https://github.com/charmbracelet/gum) with the following actions:

| Option | Description |
|---|---|
| `1` | Fix portals |
| `2` | Show system and portal status |
| `3` | Configure RustDesk service |
| `4` | Revert changes (asks a Yes/No question, default No) |
| `5` | Toggle dry-run mode |
| `6` | Quit |

The TUI uses the alternate screen, a centered wordmark (big block letters on UTF-8 terminals of at least 109 columns, the plain name otherwise), a purple palette (wordmark and text), and bold uppercase status labels (`DISTRIBUTION`, `INIT SYSTEM` shown as `SystemD`/`OpenRC`/..., `DESKTOP`, `PORTAL`, `MODE`). It adapts to small windows and redraws when the window is resized.

Use the arrow keys to move, `Enter` to confirm, and `Esc` or `Ctrl-C` to go back or quit.

"Fix portals" runs on a progress screen with phases, a spinner, the last log line and elapsed time; the full log is written to `~/.cache/HyprFixRemote/install.log`. Before installing, every package is checked: only the missing ones are installed (when all are present, no package command runs). On Gentoo and derivatives the TUI first asks `Do you want to install the packages with binary files?` (Yes = use prebuilt binary packages, `emerge --getbinpkg`; No = build from source).

If `gum` is not installed, the script uses a temporary gum binary downloaded from GitHub and removes it on exit. A local run asks first (`[y/N]`); the piped form downloads it without asking. The classic install (`--install`) does not need gum.

When stdout is not a terminal, the script runs the classic installation directly. Use `--install` to force this mode or `--tui` to explicitly open the menu.

## Options

```bash
./HyprFixRemote.sh [options]
```

| Option | Description |
|---|---|
| `--install` | Run the installation without the TUI |
| `--tui` | Force the interactive TUI |
| `--status` | Show the current state without making changes |
| `--dry-run` | Print commands without executing them |
| `--uninstall` | Restore the previous portal configuration and remove the RustDesk service drop-in |
| `--no-restart` | Skip restarting portal processes |
| `--rustdesk` | Always configure the RustDesk system service |
| `--no-rustdesk` | Skip RustDesk service configuration |
| `-h`, `--help` | Show help |
| `--version` | Show the script version |

By default, the RustDesk service is configured only when its systemd unit is detected.

## What it does

The problem comes from **`xdg-desktop-portal-hyprland`**, which does not implement the `org.freedesktop.impl.portal.RemoteDesktop` interface.

Remote desktop applications need two portal interfaces to provide remote desktop functionality:

- **ScreenCast** handles screen capture.
- **RemoteDesktop** handles keyboard and mouse input.

HyprFixRemote uses **`xdg-desktop-portal-luminous`** to provide both interfaces.

The script takes care of the following:

1. Installs or checks `xdg-desktop-portal`, `xdg-desktop-portal-hyprland`, `xdg-desktop-portal-gtk` and `pipewire`. Missing packages are reported.

2. Installs **`xdg-desktop-portal-luminous`**. On Arch Linux, it uses `yay` or `paru` if available. On other distributions, it builds the project from source and installs build dependencies when possible.

3. Configures `~/.config/xdg-desktop-portal/hyprland-portals.conf`, keeping a backup of any existing file.

   The resulting configuration routes both interfaces through Luminous:

   ```ini
   [preferred]
   default=hyprland;gtk
   org.freedesktop.impl.portal.RemoteDesktop=luminous
   org.freedesktop.impl.portal.ScreenCast=luminous
   ```

   Both interfaces need to use the same backend because the portal frontend routes the screen capture step of a remote desktop session through the global ScreenCast backend.

4. If the **RustDesk system service** is installed and systemd is available, creates a service drop-in containing the current Wayland session environment variables. It then enables and starts `rustdesk.service` when configured.

5. Restarts the portal processes and checks whether `org.freedesktop.portal.RemoteDesktop` is available.

The original **Hyprland portal backend stays installed**. It remains available for other functionality, including screenshots and global shortcuts.

## Troubleshooting

If screen sharing or remote input still does not work, start by checking the current portal state:

```bash
./HyprFixRemote.sh --status
```

If `RemoteDesktop` is unavailable after installation, log out of Hyprland and log in again. Portal configuration is loaded when the portal processes start.

You can also check the logs of the portal processes and verify that `xdg-desktop-portal-luminous` was installed correctly.

For more detailed troubleshooting, see the Markdown documentation included in the repository.

## AI Agent Support

HyprFixRemote includes dedicated **Markdown files for AI coding agents**.

They provide additional context about the project, development instructions and troubleshooting information. If you're using an AI coding assistant, let it read the relevant `.md` files before making changes or investigating issues.

This helps agents understand the existing implementation and avoid unnecessary changes.

## Limitations

- **Screen picker:** Luminous displays a monitor selection dialog whenever a session starts. It does not remember the previous selection, so unattended access without someone at the keyboard is not covered.

- **Application routing:** The portal configuration does not support per-application backend selection. Browsers and OBS also use Luminous for ScreenCast, including its monitor picker.

- **RustDesk service:** Automatic service configuration requires systemd. On other init systems, portal configuration still works, but the RustDesk system service is not configured automatically.

- **Source builds:** Building Luminous from source requires **Rust and Cargo 1.99 or newer**, along with the required build dependencies.

- **Testing:** The script has been checked for shell syntax, status reporting and dry-run behavior on Gentoo. The TUI was also tested with simulated key presses in a pseudo-terminal. A complete installation and a real RustDesk connection have not yet been tested on this machine.

## Supported distributions

HyprFixRemote detects the available package manager and uses the corresponding installation commands.

| Package manager | Distributions |
|---|---|
| `pacman` | Arch Linux and derivatives |
| `apt` | Debian and Ubuntu |
| `dnf` | Fedora |
| `zypper` | openSUSE |
| `emerge` | Gentoo |
| `xbps` | Void Linux |
| `apk` | Alpine Linux |

**NixOS and unknown distributions** receive manual package installation instructions. The script can still apply the portal configuration.

On Gentoo, the Hyprland portal package is available through overlays such as [hyproverlay](https://github.com/hyproverlay).

Package names may vary between distribution releases. Missing packages are reported as warnings.

## Sources

- [Hyprland Portal Wiki](https://wiki.hypr.land/hypr-ecosystem/user/xdg-desktop-portal-hyprland)
- [xdg-desktop-portal-luminous](https://github.com/waycrate/xdg-desktop-portal-luminous)
- [Hyprland RemoteDesktop Issue #252](https://github.com/hyprwm/xdg-desktop-portal-hyprland/issues/252)
- [RustDesk Linux Documentation](https://rustdesk.com/docs/en/client/linux)

## License

MIT. See [LICENSE](LICENSE). 

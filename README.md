 <div align="center">

<br/>
<br/>

<img src="assets/hyprfixremote.png" alt="HyprFixRemote Logo" width="600" />

**Make remote desktop work on Hyprland.**

[![Hyprland](https://img.shields.io/badge/Hyprland-00D4AA?style=flat-square&logo=hyprland&logoColor=black)](https://hypr.land)
[![Bash](https://img.shields.io/badge/Bash-121011?style=flat-square&logo=gnubash&logoColor=white)](https://www.gnu.org/software/bash/)
[![Linux](https://img.shields.io/badge/Linux-FCC624?style=flat-square&logo=linux&logoColor=black)](https://kernel.org/)
[![Works without systemd](https://img.shields.io/badge/Works%20without-systemd-2ea44f?style=flat-square)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg?style=flat-square)](LICENSE)

</div>

HyprFixRemote configures the XDG Desktop Portal on Hyprland to enable screen sharing and remote input in applications such as **RustDesk**.

It installs and configures the required portal backends, handles the session environment for the RustDesk system service, and verifies that the required interfaces are available.

HyprFixRemote works across multiple Linux distributions and does not require systemd. The portal configuration works with different init systems, while automatic RustDesk service integration is available on systemd-based systems.

> [!NOTE]
> HyprFixRemote keeps `xdg-desktop-portal-hyprland` installed. It uses `xdg-desktop-portal-luminous` for `ScreenCast` and `RemoteDesktop`, while Hyprland's original backend remains available for other portal interfaces.

## Installation

Clone the repository:

```bash
git clone <repository-url>
cd HyprFixRemote
```

Make the script executable:

```bash
chmod +x HyprFixRemote.sh
```

Run the script directly from the repository directory.

## Usage

Run the script inside an active Hyprland session:

```bash
./HyprFixRemote.sh
```

When launched from an interactive terminal, HyprFixRemote opens a TUI with the following options:

| Option | Description |
|---|---|
| `1` | Fix portals: install, configure, restart and verify. |
| `2` | Show the current system and portal status. |
| `3` | Configure the RustDesk system service. |
| `4` | Revert changes and restore the previous configuration. |
| `5` | Toggle dry-run mode. |
| `6` | Quit. |

Navigate using the arrow keys or `j` / `k`. Press `Enter` or select an item using its number to execute it. Press `q` to exit.

The TUI is built entirely with Bash and does not require additional interface libraries.

When the script is executed without an interactive terminal, it automatically runs the classic installation mode.

## Options

```bash
./HyprFixRemote.sh [options]
```

| Option | Effect |
|---|---|
| `--install` | Run the classic installation without the TUI. |
| `--tui` | Force the interactive TUI. Requires a terminal. |
| `--status` | Display the current state without making changes. |
| `--dry-run` | Print the commands without executing them. |
| `--uninstall` | Restore the previous portal configuration and remove the RustDesk service drop-in. |
| `--no-restart` | Skip restarting portal processes. |
| `--rustdesk` | Always configure the RustDesk system service. |
| `--no-rustdesk` | Skip RustDesk system service configuration. |
| `-h`, `--help` | Display help information. |
| `--version` | Display the script version. |

By default, the RustDesk system service is configured only when its systemd unit is detected.

## What it does

HyprFixRemote addresses a limitation in the Hyprland portal backend.

The `xdg-desktop-portal-hyprland` backend does not implement the `org.freedesktop.impl.portal.RemoteDesktop` interface. Applications such as RustDesk need both `ScreenCast` and `RemoteDesktop` to provide screen sharing and remote keyboard/mouse input.

HyprFixRemote uses `xdg-desktop-portal-luminous`, which implements both interfaces.

The script performs the following operations:

1. **Portal packages** - installs or checks the required packages: `xdg-desktop-portal`, `xdg-desktop-portal-hyprland`, `xdg-desktop-portal-gtk` and `pipewire`. Missing packages are reported.

2. **Luminous installation** - installs `xdg-desktop-portal-luminous`. On Arch Linux, it uses `yay` or `paru` when available. On other distributions, it builds the project from source and installs build dependencies when possible.

3. **Portal configuration** - creates `~/.config/xdg-desktop-portal/hyprland-portals.conf`, backing up an existing configuration before replacing it.

   The configuration routes both interfaces through the same backend:

   ```ini
   [preferred]
   default=hyprland;gtk
   org.freedesktop.impl.portal.RemoteDesktop=luminous
   org.freedesktop.impl.portal.ScreenCast=luminous
   ```

   Both interfaces must use the same backend because the portal frontend routes the screen capture step of a remote desktop session through the global `ScreenCast` backend.

4. **RustDesk service** - when RustDesk's system service is installed and systemd is available, the script creates a service drop-in containing the current Wayland session environment variables.

   It also enables and starts `rustdesk.service` when configured.

5. **Portal verification** - restarts the portal processes and checks whether `org.freedesktop.portal.RemoteDesktop` is available.

The original Hyprland portal backend is never removed. It remains available for screenshot and global shortcut functionality.

## Limitations

- **Screen picker:** Luminous displays a monitor selection dialog whenever a session starts. It does not remember the previous selection, so unattended access requiring no interaction is not covered.

- **Application routing:** The portal configuration does not support per-application backend selection. Browsers and OBS also use Luminous for `ScreenCast`, including its monitor picker.

- **RustDesk service:** Automatic system service configuration requires systemd. On distributions using other init systems, HyprFixRemote still configures the portal without setting up the RustDesk system service.

- **Source builds:** Building Luminous from source requires Rust and Cargo 1.99 or newer, alongside the required build dependencies.

- **Testing:** The script has been checked for shell syntax, status reporting and dry-run behavior on Gentoo. The TUI was also tested using simulated key presses in a pseudo-terminal. A complete installation and a real RustDesk remote connection have not yet been tested on this machine.

If portal verification fails after installation, log out of Hyprland and log in again. Portal configuration is loaded when the portal processes start.

## Supported distributions

HyprFixRemote detects the available package manager and adapts its package installation commands accordingly.

| Package manager | Distributions |
|---|---|
| `pacman` | Arch Linux and derivatives |
| `apt` | Debian and Ubuntu |
| `dnf` | Fedora |
| `zypper` | openSUSE |
| `emerge` | Gentoo |
| `xbps` | Void Linux |
| `apk` | Alpine Linux |

**NixOS and unknown distributions:** The script displays manual package installation instructions and still applies the portal configuration.

On Gentoo, the Hyprland portal package is provided through an overlay, such as [hyproverlay](https://github.com/hyproverlay).

Package names and availability may vary between distribution releases. Missing packages are reported as warnings.

## Sources

- [Hyprland Portal Wiki](https://wiki.hypr.land/hypr-ecosystem/user/xdg-desktop-portal-hyprland)
- [xdg-desktop-portal-luminous](https://github.com/waycrate/xdg-desktop-portal-luminous)
- [Hyprland RemoteDesktop Issue #252](https://github.com/hyprwm/xdg-desktop-portal-hyprland/issues/252)
- [RustDesk Linux Documentation](https://rustdesk.com/docs/en/client/linux)

## License

MIT. See [LICENSE](LICENSE).

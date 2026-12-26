# Troubleshooting

Use this file when a run fails or RustDesk still does not work.
User guide: `../README.md`.

Start with the status view:

```sh
HyprFixRemote.sh --status
# or, inside the TUI: item 2 "Show full status"
```

Good state looks like this:

- `ok portal frontend installed`
- `ok Hyprland portal backend installed`
- `ok luminous portal backend installed`
- `ok portal config: /home/<user>/.config/xdg-desktop-portal/hyprland-portals.conf`
- `ok portal bus: RemoteDesktop is available`
- `RustDesk found` and `RustDesk service configured`

## Symptom: RustDesk says "The desktop portal on the remote device is missing a capability needed for screen sharing or remote control"

Cause: the portal does not offer `org.freedesktop.portal.RemoteDesktop`.
`xdg-desktop-portal-hyprland` does not implement it (issue #252 of
hyprwm/xdg-desktop-portal-hyprland).

Fix:

1. Run `HyprFixRemote.sh` (TUI item 1) and let it install
   `xdg-desktop-portal-luminous`.
2. Log out of Hyprland and log in again.
3. Run `--status`.

Check the RustDesk log for the real error:

```sh
tail -n 50 ~/.local/share/logs/RustDesk/*.log | grep -iE 'portal|wayland|error'
```

`No such interface "org.freedesktop.portal.RemoteDesktop"` = this problem.

## Symptom: luminous is installed, but `--status` still shows "RemoteDesktop is NOT available"

Check, in order:

1. **Portal not restarted.** Log out and log in again. Portal config is read
   when `xdg-desktop-portal` starts.
2. **Config file content.** `~/.config/xdg-desktop-portal/hyprland-portals.conf`
   must contain:
   ```ini
   [preferred]
   default=hyprland;gtk
   org.freedesktop.impl.portal.RemoteDesktop=luminous
   org.freedesktop.impl.portal.ScreenCast=luminous
   ```
3. **Portal file present.**
   `ls /usr/share/xdg-desktop-portal/portals/luminous.portal`
4. **Portal environment.** The portal process must see
   `XDG_CURRENT_DESKTOP=Hyprland`. See the "Without systemd" symptom below.
5. **Logs.**
   - systemd: `journalctl --user -u xdg-desktop-portal -n 50`
   - other systems: start the portal by hand to see errors:
     `XDG_CURRENT_DESKTOP=Hyprland /usr/libexec/xdg-desktop-portal --replace`
     (path can be `/usr/lib/xdg-desktop-portal` on Arch).
6. **Stale portal processes.** Kill them and let D-Bus start them again:
   `pkill -u "$UID" -x xdg-desktop-por` (the name is cut to 15 characters).

## Symptom: build of xdg-desktop-portal-luminous fails

| Error | Fix |
| --- | --- |
| `cargo X is too old` / meson wants cargo >= 1.99 | Update Rust (`rustup update`, or the distro package), then run again. |
| `libclang` / `bindgen` errors | Install the Clang library: `clang` + `libclang-dev` (Debian), `clang` + `libclang-devel` (Fedora/SUSE), `llvm-core/clang` (Gentoo), `clang` (Arch). |
| `meson` not found or too old (needs >= 1.1) | Install `meson` and `ninja`; run the script again. |
| missing `xkbcommon`, `wayland-protocols`, `glib-2.0`, `pipewire` | Install the `-dev`/`-devel` packages the script lists in the warning; run again. |
| network error on git clone | The script clones from `https://github.com/waycrate/xdg-desktop-portal-luminous.git` into `~/.cache/HyprFixRemote`. Check the network, or pre-clone it there. |

The build is cached in `~/.cache/HyprFixRemote/xdg-desktop-portal-luminous`.
Run the script again to update the source and rebuild. `--uninstall` deletes
the cache.

## Symptom: video works, but the mouse and keyboard do not

Cause: on Wayland RustDesk injects input through `/dev/uinput` from its root
service, and the root service must see the session variables
(`DISPLAY`, `WAYLAND_DISPLAY`, `XDG_CURRENT_DESKTOP`, `XDG_SESSION_TYPE`,
`XDG_RUNTIME_DIR`). Without them it cannot find the Hyprland session.

Fix:

1. Run `HyprFixRemote.sh --rustdesk` inside the Hyprland session.
2. Check what was created:
   - systemd: `cat /etc/systemd/system/rustdesk.service.d/session-env.conf`,
     then `systemctl status rustdesk`.
   - OpenRC: `cat /usr/local/bin/HyprFixRemote-rustdesk-service` and
     `rc-service rustdesk status`.
   - runit/s6/dinit: the script writes only the wrapper and prints the command.
     Make your service run `/usr/local/bin/HyprFixRemote-rustdesk-service` as
     root.
3. The values are captured when the script runs. If `WAYLAND_DISPLAY` changed
   (`wayland-0`, `wayland-2`, ...), run the script again.
4. Check the device: `ls -l /dev/uinput` and `lsmod | grep uinput`.
5. Log: `rc-service rustdesk status` or `cat /var/log/rustdesk.log`
   (OpenRC); `journalctl -u rustdesk -n 50` (systemd).

On OpenRC, RustDesk itself does not install a service
(`rustdesk --install-service` needs `systemctl`); the script creates
`/etc/init.d/rustdesk` for you. If an `/etc/init.d/rustdesk` already exists, the
script does not touch it; set its `command=` to
`/usr/local/bin/HyprFixRemote-rustdesk-service`, or copy the five `export`
lines into the script.

## Symptom: "the portal process has no XDG_CURRENT_DESKTOP" warning

Cause: the portal starts through D-Bus activation, and the D-Bus session daemon
was started without `XDG_CURRENT_DESKTOP`. Then `hyprland-portals.conf` is
ignored and the portal picks backends by file order: `ScreenCast` can go to
the Hyprland backend while `RemoteDesktop` goes to luminous, and sessions fail.

Fix, on non-systemd systems, add to `~/.config/hypr/hyprland.conf`:

```ini
exec-once = dbus-update-activation-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP
```

On systemd:

```sh
dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP
```

or `Hyprland` with the systemd session helpers. Then log out and log in again
and run `--status`.

## Symptom: Artix / Void / no systemd

The portal part does not need systemd: it starts by D-Bus activation, the
restart uses `pkill` when `systemctl --user` is absent, and verification uses
`gdbus` when `busctl` is missing.

- Artix is detected as Arch (`pacman`). If a package is missing from your
  repos, the script prints a warning and still builds luminous from source.
- To see which init was detected: `--status` shows `init system`.
- OpenRC gets a full RustDesk service (`/etc/init.d/rustdesk`).
- runit, s6, dinit: the wrapper is written; make the service in your init
  system that runs `/usr/local/bin/HyprFixRemote-rustdesk-service` as root.
- If input still fails with the root service on OpenRC, collect:
  `rc-service rustdesk status`, `pgrep -af rustdesk`, and the RustDesk log
  `~/.local/share/logs/RustDesk/*.log`.

## Symptom: the screen picker appears on every connection

Expected. Luminous does not remember the selected monitor: each new session
asks. For unattended access there is no built-in setting yet; see the
"Limitations" section of `../README.md`.

## Symptom: browser sharing or OBS looks different now

Expected. `portals.conf` has no per-application routing. Browsers and OBS use
the luminous `ScreenCast` backend and its monitor picker. Sharing still works.
To go back, run `--uninstall` and log in again.

## Symptom: the TUI is not available, or gum errors

The TUI uses gum (https://github.com/charmbracelet/gum).

- A local run asks `Download a temporary gum binary from GitHub? [y/N]`.
  Answer `y` to use the binary (removed at exit), or `N` to use the classic
  install. Pass `--download-gum` to skip the question, or `--no-download-gum`
  to never download. The piped form (`curl -fsSL <url> | bash`) downloads
  without asking. Gentoo has no gum package in the main tree, so on Gentoo
  use the temporary binary, or install gum with
  `go install github.com/charmbracelet/gum@latest`.
- `gum is not installed ...`: with `--no-download-gum`, or after answering
  `N`, gum is not available. Install it with your package manager, with
  `go install`, or from the GitHub releases page, or run
  `HyprFixRemote.sh --download-gum`.
- `could not read the latest gum version` / `could not download gum`: no
  network, GitHub blocked, or `curl`/`tar` missing. Install gum yourself, or
  use `--install` for the classic install (no gum needed).
- `unsupported CPU architecture for gum`: the release has no build for your
  CPU. Install gum from your distribution or with `go install`.
- The TUI needs a terminal. Without a terminal, the classic install runs.
- Keys: `Up`/`Down` (or `j`/`k`) move, `Enter` confirms, `Esc`, `q` or
  `Ctrl-C` goes back or quits, digits `1`-`9` pick an item directly. The
  uninstall item asks a Yes/No question with gum (Yes first, default No);
  `Esc` or `Ctrl-C` cancels it without changes.
- The TUI uses the alternate screen. If colors or the cursor look odd after a
  hard kill, run `reset` or reopen the terminal.
- The TUI redraws on window resize. In a very small window it hides the
  tagline, the description and the extra status rows (`PORTAL`, `MODE`, except
  in dry-run) before the core rows (`DISTRIBUTION`, `INIT SYSTEM`, `DESKTOP`).
  Enlarge the window to see everything. The full state is always in
  `--status`.
- The install asks for the sudo password inside the TUI (`Insert Your Sudo
  Password`, no timeout, masked input). A wrong password is reported and you
  can type it again; `Esc` goes back to the menu. If you see `sudo: timed out
  reading password` or `sudo: a password is required` in the log, sudo still
  needed a password later: run the install again.
- "Fix portals" runs on a progress screen with phases, a spinner, the last log
  line and elapsed time. The full output is in
  `~/.cache/HyprFixRemote/install.log`. On failure the screen shows the last
  log lines; open the log for the full output. The big wordmark needs UTF-8
  and at least 109 columns; narrower terminals show the plain name.
- If the screen looks odd after a crash: `reset`.

## Symptom: `--uninstall` did not remove everything

Expected:

- The `xdg-desktop-portal-luminous` package stays installed; remove it with
  your package manager.
- Files without the marker `Generated by HyprFixRemote` are never removed.
- Backups `hyprland-portals.conf.bak.<timestamp>` stay until restored; the most
  recent backup is restored by `--uninstall`.

## Good diagnostics to collect

```sh
HyprFixRemote.sh --status
cat /etc/os-release
echo "XDG_CURRENT_DESKTOP=$XDG_CURRENT_DESKTOP WAYLAND_DISPLAY=$WAYLAND_DISPLAY XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR"
cat ~/.config/xdg-desktop-portal/hyprland-portals.conf
ls /usr/share/xdg-desktop-portal/portals/
gdbus introspect --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop | grep -i remotedesktop
tail -n 50 ~/.local/share/logs/RustDesk/*.log
```

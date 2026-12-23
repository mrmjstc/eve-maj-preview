
<img src="src/assets/icon.svg" alt="EVE-Maj Preview icon" width="96" align="right">

# EVE-Maj Preview

[![Windows build](https://img.shields.io/github/actions/workflow/status/mrmjstc/eve-maj-preview/ci.yml?branch=main&label=Windows%20build&logo=data:image/svg%2Bxml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI+PHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDBoMTEuNHYxMS40SDB6TTEyLjYgMEgyNHYxMS40SDEyLjZ6TTAgMTIuNmgxMS40VjI0SDB6TTEyLjYgMTIuNkgyNFYyNEgxMi42eiIvPjwvc3ZnPg%3D%3D)](https://github.com/mrmjstc/eve-maj-preview/actions/workflows/ci.yml)
[![Linux build](https://img.shields.io/github/actions/workflow/status/mrmjstc/eve-maj-preview/linux.yml?branch=main&label=Linux%20build&logo=linux&logoColor=white)](https://github.com/mrmjstc/eve-maj-preview/actions/workflows/linux.yml)
[![macOS build](https://img.shields.io/github/actions/workflow/status/mrmjstc/eve-maj-preview/macos.yml?branch=main&label=macOS%20build&logo=apple&logoColor=white)](https://github.com/mrmjstc/eve-maj-preview/actions/workflows/macos.yml)
[![Release](https://img.shields.io/github/v/release/mrmjstc/eve-maj-preview)](https://github.com/mrmjstc/eve-maj-preview/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/mrmjstc/eve-maj-preview/total)](https://github.com/mrmjstc/eve-maj-preview/releases)
[![winget](https://img.shields.io/winget/v/mrmjstc.EVE-MajPreview)](https://winstall.app/apps/mrmjstc.EVE-MajPreview)
[![Code size](https://img.shields.io/github/languages/code-size/mrmjstc/eve-maj-preview)](https://github.com/mrmjstc/eve-maj-preview)
[![Zig](https://img.shields.io/badge/Zig-0.17.1-F7A41D?logo=zig&logoColor=white)](https://ziglang.org/download/)
[![Platforms](https://img.shields.io/badge/platforms-Windows%20%7C%20Linux%20%7C%20macOS-blue)](https://github.com/mrmjstc/eve-maj-preview/releases/latest)
[![License](https://img.shields.io/github/license/mrmjstc/eve-maj-preview)](LICENSE)

<img src="https://mrmjstc.github.io/eve-maj-preview/img/settings-overview.png" alt="The settings window's Overview: a setup checklist, hotkey groups and a switch for each feature" width="49%"> <img src="https://mrmjstc.github.io/eve-maj-preview/img/settings-appearance.png" alt="The settings window's Appearance tab, with a live thumbnail preview" width="49%">
![EVE-Maj Preview thumbnails](http://i.mjst.cc/LCWl7iyvbE.gif)

A *very* lightweight Windows, Linux and macOS tool for displaying live thumbnail previews of EVE Online client windows with customizable borders, text overlays, and advanced configuration options.

**Website and downloads:** [mrmjstc.github.io/eve-maj-preview](https://mrmjstc.github.io/eve-maj-preview/)

## What EVE-Maj Preview Isn't

It's **never** going to let you input broadcast, display cropped portions of your eve client, manipulate your eve client in any way or intentionally help you break the EVE Online EULA/TOS. 

## Features

- **Live Thumbnails**: Real-time thumbnails of EVE client windows (DWM on Windows, XComposite on Linux, ScreenCaptureKit on macOS)
- **Configuration Editor**: A settings window for editing profiles without touching files directly
- **Compact List View**: Single-panel alternative to thumbnails, one row per client with state, name, and system/notification text
- **Map Panel**: A region map with its gates, security, kills, jumps and sovereignty, your characters on it, and intel reports pinned to their systems
- **Intel Panel**: Every report from your intel channels in one list, beside the map or on its own
- **Alert History**: A panel of recent alerts, so one you missed is still there
- **Multi-Application Support**: Configurable window filters to track any app
- **Alerts**: Per-type game event alerts with suppression, border color/flash, and text-to-speech options
- **Chat Events**: Alerts on messages in the chat channels you choose
- **Text-to-Speech Alerts**: Speaks notifications via Windows SAPI, Speech Dispatcher on Linux or the system voices on macOS, with per-type opt-in and adjustable volume/rate
- **Profile System**: Multiple configs with hotkey-based cycling
- **Import Settings**: Bring settings over from EVE-O Preview, EVE-X Preview, EVE-MultiPreview and EVE-APM Preview
- **Hotkey Groups**: Cycle or switch clients via keyboard shortcuts
- **Thumbnail Spaces**: Screen areas that arrange each hotkey group's thumbnails for you
- **Monitor Setups**: Separate places for thumbnails, panels and client windows on each set of monitors, switched by themselves when you dock or undock
- **Quick Groups**: Temporary hotkey groups
- **Notified-Character Cycling**: Hotkey to jump between recently notified characters
- **Per-Character Hotkeys**: Dedicated hotkey to jump straight to that character
- **Auto-Minimize**: Minimizes inactive clients if needed, with per-character exclusions
- **CPU Priority**: Gives the client you're on more of the PC than the ones in the background (Windows only)
- **Ultra Potato Mode**: Sets EVE's heaviest graphics options to their lowest quality
- **Copy EVE Settings**: Keeps your other characters' overview and in-game window layout the same as your main's, by hotkey group or for everyone, with a layout for each set of monitors and backups to restore
- **Per-Character Customization**: Override colors, sizes, names, hotkeys, and more
- **Log Monitoring**: Tracks system changes and combat/mining events from EVE logs
- **Combat DPS Overlay**: Real-time incoming/outgoing DPS per character
- **Mining Rate Overlay**: Real-time units/min with laser-idle and mining-stopped alerts
- **More Overlays**: Bounty ISK rate, CPU, RAM and VRAM use, and ping per client
- **Protocol Handler**: `evemajpreview://` URLs for external control - character switching, profile loading, hotkeys, etc
- **Updates**: One-click updates from GitHub, with optional Auto-Update
- **No Telemetry**: I don't need to know you're using the app, that's insane

## Performance

How much CPU each preview tool uses with 20 EVE clients open and log reading (system names, alerts) turned on. Lower is better.

| Tool | Idle | Chat and combat logs updating | Switching clients | Memory |
|---|---|---|---|---|
| **EVE-Maj Preview** | **0.53** | **1.07** | **1.91** | **11 MB** |
| EVE-APM Preview 0.9.9 | 0.88 | 2.53 | 4.21 | 14 MB |
| EVE-X-Preview 1.7.0.8 | 14.02 | 14.28 | 16.66 | 18 MB |
| EVE-IW-Preview 0.20.22 | 13.45 | 29.95 | 25.05 | 121 MB |
| EVE-O Preview 10.1.0.34 | 18.25 | 17.14 | 36.33 | 148 MB |
| Nicotine 0.6.0 (doesn't read logs) | 23.63 | 23.68 | 24.96 | 65 MB |
| EVE-MultiPreview 3.1.15 | 8.25 | 60.56 | 46.94 | 146 MB |

CPU figures are milliseconds of CPU time per second: 1000 means one CPU core kept fully busy, so 1.07 is about 0.1% of one core.

Measured in a virtual machine running 20 simulated EVE clients, with 60 seconds of each activity and the median of 3 runs. The raw data, including runs with log reading off, is in [docs/benchmarks](docs/benchmarks/README.md).

## Installation

Download the latest release, either:

- **Installer** (`eve-maj-preview-vX.Y.Z-windows-x64-setup.exe`): installs per-user under `%LocalAppData%\Programs` (no admin) with Start Menu shortcuts for the app and its configuration window
- **Portable** (`eve-maj-preview-vX.Y.Z-windows-x64-portable.zip`): extract anywhere and run `eve-maj-preview.exe`
- **Linux**: run `curl -fsSL https://mrmjstc.github.io/eve-maj-preview/install.sh | sh`, which asks where to install, or extract `eve-maj-preview-vX.Y.Z-linux-x86_64.tar.gz` and run `./install.sh` (`--help` lists its options). Both install per-user, by default under `~/.local/share/eve-maj-preview` (no root), with a menu entry. A fresh install shows the privacy policy and asks about update checks, and both name any packages you still need, such as a Vulkan driver for the settings window. `uninstall.sh` there removes it, and asks whether to delete your settings too (`--delete-settings` or `--keep-settings` answer for it)
- **macOS** (14 or later): open `eve-maj-preview-vX.Y.Z-macos-arm64.dmg` (Apple silicon) or `-macos-x86_64.dmg` (Intel) and drag EVE-Maj Preview to Applications

Everything, including the configuration window, runs from the single `eve-maj-preview.exe` (`eve-maj-preview` on Linux, linked into `~/.local/bin` by the installer). Double-click the tray icon (or run `eve-maj-preview.exe --config`) to open the configuration window.

To build from source, see [docs/BUILDING.md](docs/BUILDING.md).

### Linux

The Linux build runs on X11 desktops and on Wayland desktops through XWayland, which is where EVE under Steam's Proton, Lutris or Wine opens its windows. It's tested on KDE Plasma 6 (Wayland) and Xfce (X11), and needs glibc 2.31 or newer (Ubuntu 20.04, Debian 11 and later).

- **Hotkeys on Wayland** only work while an X11 window, such as an EVE client, has focus: Wayland doesn't let an app see keys pressed in other apps' windows
- **Log Monitoring** finds EVE's logs in the first Wine or Proton prefix that has them: `WINEPREFIX`, EVE's Proton prefix in each Steam library, Lutris and Bottles prefixes, then `~/.wine`; set the folders by hand in the settings window if yours are elsewhere
- **Sounds and speech** play through `paplay` and `spd-say` (Speech Dispatcher)
- **Browse buttons** in the settings window open `kdialog` or `zenity`, whichever is installed
- **Tray icon** shows as a StatusNotifierItem, or in an XEmbed tray on desktops without one
- **Windows only**: CPU Priority and Hide Taskbar Over Clients, which the settings window hides on Linux

### macOS

The macOS build runs beside EVE's own Mac client. It lives in the menu bar and asks for two permissions, which you turn on in System Settings > Privacy & Security; its window shows what's missing:

- **Screen Recording**: the live previews, and the character names in the clients' window titles
- **Accessibility**: switching between clients and listening for hotkeys

A few things differ from Windows:

- **Hotkeys**: `Ctrl`, `Alt` and `Win` in a hotkey are Control, Option and Command
- **Menus**: use the menu bar icon, as there's no taskbar
- **Windows only**: CPU Priority, Hide Taskbar Over Clients, Block Taskbar Peek and Hide From Screen Capture, which the settings window hides on macOS

## Usage

### Basic Usage

Just run eve-maj-preview.exe (or EVE-Maj Preview from your Linux desktop's menu or your Mac's Applications) and start some EVE clients.

The application will:
1. Create a `profiles` directory if it doesn't exist
2. Generate a default profile (`profiles\default.json`)
3. Create thumbnail windows for each client found

Logs and crash dumps go in `logs\`, and app data in `data\`, next to the exe; on Linux, profiles, logs and data are in `~/.config/eve-maj-preview`, and on macOS in `~/Library/Application Support/eve-maj-preview`.

### Command-Line Flags

```powershell
.\eve-maj-preview.exe --profile pvp.json
.\eve-maj-preview.exe -p pvp.json
.\eve-maj-preview.exe --config
```

```sh
eve-maj-preview --profile pvp.json
eve-maj-preview --config
```

- `--profile <name>` / `-p <name>`: Load a specific profile by filename (relative to the `profiles` directory - do not include the `profiles\` prefix)
- `--config`: Open the configuration window on the running profile, starting the app first if it isn't already running
- `--protocol <url>`: Internal flag used when the OS opens an `evemajpreview://` link through the registered protocol handler; not intended for manual use

### Configuration Editor

Right-click the system tray icon and choose **Open Configuration** (or double-click the icon) to open the settings window for the current profile. Changes preview live on your thumbnails and are only kept once you Save.

### Protocol Handler

EVE-Maj Preview can register a `evemajpreview://` URL protocol for external control - character switching, profile loading, and hotkey actions - useful for Stream Deck buttons, etc. Turn on Auto-Register Protocol Handler in General > Protocol Links to register it. The application must already be running for a protocol URL to have any effect. URLs that close clients or exit the app are refused unless their own setting is on in General > Protocol Links, since any web page can open a link.

```
evemajpreview://switch/Character%20Name
evemajpreview://profile/pvp.json
evemajpreview://hotkey/toggle_visibility
evemajpreview://group/close/Mining%20Fleet
evemajpreview://config
```

See [Command line and protocol](docs/CONFIGURATION.md#command-line-and-protocol) in the configuration reference for the full URL format, all hotkey actions, and registration details.

## Configuration Reference

See [docs/CONFIGURATION.md](docs/CONFIGURATION.md) for the full configuration reference, covering every profile JSON setting, thumbnail/display/notification options, hotkeys, and the color format.

## Architecture

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for a map of how the source modules fit together - entry points, the threading model, and the per-tick update flow.

## Code Signing Policy

Only the Windows executable and installer and the macOS app built by this repository's [release workflow](.github/workflows/release.yml) are signed, from a tagged commit in this repository, built on GitHub's own machines. Nothing built anywhere else is signed.

The macOS version is a ZanReal release: the workflow sends the built app to ZanReal's signing service, which signs it with ZanReal's Developer ID and has Apple notarize it.

Committer, reviewer and approver: [mrmjstc](https://github.com/mrmjstc)

Every change is reviewed before it's merged, and every release is approved by hand before it's signed.

Privacy: the app makes no network requests unless you turn on a feature that needs one. See the [privacy policy](PRIVACY.md) for what each feature contacts and how to turn it off.

## License

See [LICENSE](LICENSE) file for details.

Bundled third-party components: [Geist](https://github.com/vercel/geist-font) fonts ([Geist-LICENSE.txt](licenses/Geist-LICENSE.txt)) and [Cascadia Code](https://github.com/microsoft/cascadia-code) fonts ([CascadiaCode-LICENSE.txt](licenses/CascadiaCode-LICENSE.txt)), both under the SIL Open Font License 1.1, [knots](https://github.com/knots-ui/knots) under the MIT License ([knots-LICENSE.txt](licenses/knots-LICENSE.txt)), and [FreeType](https://freetype.org), compiled into the Windows and macOS builds (Linux uses the system's), under the FreeType License ([FreeType-LICENSE.txt](licenses/FreeType-LICENSE.txt)). The macOS build also links [wgpu-native](https://github.com/gfx-rs/wgpu-native) ([wgpu-native-LICENSE.txt](licenses/wgpu-native-LICENSE.txt)) and [zig-objc](https://github.com/mitchellh/zig-objc) ([zig-objc-LICENSE.txt](licenses/zig-objc-LICENSE.txt)), both under the MIT License. Portions of this software are copyright © 2026 The FreeType Project (www.freetype.org). All rights reserved.

## Fenris Creations Copyright Notice

EVE Online, the EVE logo, EVE and all associated logos and designs are the intellectual property of Fenris Creations. All artwork, screenshots, characters, vehicles, storylines, world facts or other recognizable features of the intellectual property relating to these trademarks are likewise the intellectual property of Fenris Creations. EVE Online and the EVE logo are the registered trademarks of Fenris Creations. All rights are reserved worldwide. All other trademarks are the property of their respective owners. Fenris Creations has granted permission to EVE-Maj Preview to use EVE Online and all associated logos and designs for promotional and information purposes on its website but does not endorse, and is not in any way affiliated with, EVE-Maj Preview. Fenris Creations is in no way responsible for the content on or functioning of this program, nor can it be liable for any damage arising from the use of this program.

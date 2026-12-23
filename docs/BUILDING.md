# Building from Source

Requires [Zig 0.17.1](https://ziglang.org/download/); [UPGRADING_ZIG.md](UPGRADING_ZIG.md) lists what to change for a new release. The project targets `x86_64-windows-gnu` and is Windows-only; Zig bundles its own mingw headers/libs, so no separate Windows SDK or MSVC install is needed.

## Build

```powershell
zig build
```

This produces `eve-maj-preview.exe` in `zig-out\bin\`, which also hosts the configuration window and is the only file it needs. The exe embeds its icon (`src/assets/icon.ico`, via `app.rc`), which the tray uses too, and its name and version, which `build.zig` reads from `VERSION`. The configuration window's favicon is `src/assets/icon.svg`.

## Run

```powershell
zig build run
```

Builds and launches `eve-maj-preview.exe`, passing through any extra args after `--`:

```powershell
zig build run -- --profile pvp.json
```

To build and launch it with the configuration window open (the same as `eve-maj-preview.exe --config`, which asks an already-running instance to open it instead):

```powershell
zig build config
```

To run the unit tests (listed in `src/tests.zig`), which cover log parsing, hotkeys, URL commands, activity rates and layout math and don't need EVE or the app running:

```powershell
zig build test
```

The end-to-end tests, which run the app against simulated EVE clients, have their own setup: see [TESTING.md](TESTING.md).

To run the source checks (style, dead code, import cycles, stale comments, translations and the configuration doc), with Python 3.9 or later:

```powershell
python tools/checks/run_all.py
```

It also type-checks the Linux app (`zig build check -Dtarget=x86_64-linux-gnu`), which `--no-build` skips. The macOS app builds and type-checks on a Mac alone (`zig build macos -Dtarget=native`, `zig build check -Dtarget=native`), as it needs Apple's SDK. `cp tools/checks/pre-push .git/hooks/pre-push` runs them before every push.

GitHub Actions runs `zig fmt --check`, the source checks, `zig build check` and `zig build test` on every push and pull request (`.github/workflows/ci.yml`), and the unit tests and the Linux app build on Linux (`.github/workflows/linux.yml`).

## Version

The build reads the app version from the `VERSION` file at the repo root and embeds it via `build_options`. Bump `VERSION` (not `build.zig.zon`) to change the version reported by the built executables.

## Dependencies

The configuration window is drawn with [knots](https://github.com/knots-ui/knots), vendored in `deps/knots` with local patches listed in `deps/knots/PATCHES.md`. It renders with Vulkan, so the window needs a graphics driver with Vulkan 1.3 support; without one it doesn't open and says why: in a message box on Windows, and on Linux in a desktop notification naming the distribution's packages to install, which `install.sh` checks for too. knots is MIT-licensed (`licenses/knots-LICENSE.txt`), which ships in release packages and the installer.

The fonts are bundled from `src/assets/fonts/`, since Windows doesn't ship them: [Geist](https://github.com/vercel/geist-font) Regular and SemiBold, which the configuration window, panels and thumbnail text use by default, and [Cascadia Code](https://github.com/microsoft/cascadia-code) (v2407.24) Regular, SemiBold and Mono. `eve-maj-preview.exe` embeds the TTFs (`platform/fonts.zig`), and draws a font setting naming one from its embedded bytes. Both are licensed under the SIL OFL 1.1 (`licenses/Geist-LICENSE.txt`, `licenses/CascadiaCode-LICENSE.txt`), which ship in release packages and the installer; unmodified files keep any Reserved Font Name.

Overlay text is drawn with [FreeType](https://freetype.org). The Windows build compiles FreeType 2.15.0 from source, which `build.zig.zon` fetches from FreeType's GitHub mirror on the first build (pinned by hash); `deps/freetype/` holds the module list and options it's built with. Linux links the system's FreeType. FreeType is used under the FreeType License (`licenses/FreeType-LICENSE.txt`), which ships in release packages and the installer.

The alert sounds in `sounds/` were made for this app by its author and are covered by its GPL-3.0 licence (`licenses/eve-maj-preview-LICENSE.txt`).

## Installer

`installer\eve-maj-preview.iss` is an [Inno Setup](https://jrsoftware.org/isinfo.php) script that packages `zig-out\bin` into a Windows installer with Start Menu shortcuts, an optional desktop icon, and toggles on the finish page to launch the app and/or open its configuration window. Upgrades delete the separate `config.exe` and the `WebView2Loader.dll` older versions shipped. It always installs per-user under `%LocalAppData%\Programs` (no admin, never Program Files) since the app reads/writes its profiles, settings, and log file next to the exe. Uninstalling asks whether to delete those too, keeping them unless told otherwise; a silent uninstall keeps them. The app's Update Now runs it silently with `/relaunch=1`, then exits; Setup waits up to 30 s for the app to close, and starts it again once installed.

A release builds it automatically if `ISCC.exe` (the Inno Setup compiler) is on `PATH` or in its default install location, and attaches the resulting setup exe to the GitHub release alongside the zip. To build it manually:

```powershell
iscc /DMyAppVersion=0.95.0 installer\eve-maj-preview.iss
```

### Linux

`tools/release/package-linux.sh`, run on Linux, builds the Linux app (`zig build linux --release=safe`, pinned to glibc 2.31 so it runs on older distributions) and packages it as `dist/eve-maj-preview-vX.Y.Z-linux-x86_64.tar.gz`. It needs the X11 (`libX11`, `libXcomposite`, `libXrender`, `libXdamage`, `libXfixes`, `libXrandr`), FreeType, libcurl and libdbus development libraries; extra arguments go to `zig build`, e.g. `--search-prefix ~/linkprefix` for a folder of `.so` links. Releases build it on GitHub Actions and publish it beside the Windows downloads.

The archive holds `installer/linux/install.sh`, which installs per-user into `~/.local/share/eve-maj-preview` (no root) with a menu entry, icon and `~/.local/bin/eve-maj-preview` link, and upgrades an earlier install in place; `--dir`, `--no-menu` and `--no-command` change that. A fresh install first shows `PRIVACY.md` and asks the Windows installer's two update questions, saving the answers to `data/installer_settings.json` in the settings folder; `--yes` asks nothing, and `--check-updates` and `--auto-update` answer for it. It ends by naming the packages to install for anything missing: a library `ldd` reports, the Vulkan loader or a Vulkan driver, as a package-manager command on Arch, Debian and Ubuntu, Fedora and openSUSE (`PACKAGES` maps each library to its packages). The site's `install.sh` (on the `gh-pages` branch) downloads the latest archive, checks it against `SHA256SUMS.txt`, asks those questions and runs it, passing `--yes`, `--check-updates` and `--auto-update` through, and `--no-banner`, since it shows the logo first. The app keeps its profiles, logs and data in `$XDG_CONFIG_HOME/eve-maj-preview` (`~/.config/eve-maj-preview`), moving in what earlier builds kept next to the program, and `uninstall.sh` asks whether to delete them, keeping them when it can't ask; `--delete-settings` and `--keep-settings` answer for it. Both scripts refuse to run while the app is, and the archive's own `uninstall.sh` removes nothing while `install.sh` has put a copy elsewhere, naming that copy's instead.

### macOS

`tools/release/package-macos.sh`, run on macOS with Xcode or its command line tools, builds the app (`zig build macos --release=safe`, for macOS 14.0 and later) into `EVE-Maj Preview.app` and writes `dist/eve-maj-preview-vX.Y.Z-macos-<arch>.dmg`, with a link to Applications, and a `.tar.gz` of the same name, the app alone, which the app's updater downloads. `--arch=arm64` builds for Apple silicon and `--arch=x86_64` for Intel, on either kind of Mac; the default is the one it runs on. Extra arguments go to `zig build`. The bundle's `Info.plist` comes from `installer/macos/Info.plist`, and its icon from `src/assets/icon.svg`. The alert sounds, licenses, `README.md` and `PRIVACY.md` are in `Contents/Resources`, with `Contents/MacOS/sounds` linking to the sounds beside the executable.

With no environment variables the app is signed ad-hoc:

```sh
tools/release/package-macos.sh
```

An ad-hoc build runs on the Mac that made it, but Gatekeeper blocks a downloaded copy until it's allowed under Privacy & Security in System Settings. Its signature also changes with every build, so macOS may ask for Screen Recording and Accessibility again.

A release for others needs a Developer ID Application certificate and an App Store Connect API key for notarizing. The script signs with the hardened runtime and a secure timestamp (no entitlements are needed), then notarizes and staples both the app and the disk image:

| Variable | Holds |
|---|---|
| `MACOS_SIGN_IDENTITY` | The certificate's name or hash, as `security find-identity -v -p codesigning` lists it |
| `ASC_KEY_ID`, `ASC_ISSUER_ID` | The API key's ID and its issuer's |
| `ASC_KEY_PATH` or `ASC_KEY_P8_BASE64` | The key's `.p8` file, or its contents in base64 |

```sh
MACOS_SIGN_IDENTITY="Developer ID Application: <name> (<team>)" ASC_KEY_ID=<id> ASC_ISSUER_ID=<id> ASC_KEY_PATH=<key.p8> tools/release/package-macos.sh --require-signature
```

A Developer ID identity without the key fails, and `--require-signature` fails rather than packaging anything that isn't notarized. Any other identity, such as Apple Development, signs without notarizing.

The release workflow builds these on macOS runners, for both processors, and publishes them inside the signed checksums. It reads these repository secrets:

| Secret | Holds |
|---|---|
| `MAC_CERT_P12_BASE64` | The Developer ID Application certificate and its private key, exported as `.p12`, in base64 |
| `MAC_CERT_P12_PASSWORD` | The `.p12`'s password |
| `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64` | The API key, as above |

Without `MAC_CERT_P12_BASE64` the release still happens, with an ad-hoc signed macOS app; with it, the job fails unless the app is signed and notarized.


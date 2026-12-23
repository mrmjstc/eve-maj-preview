# Architecture

How `src/` fits together. For related docs, see [CONFIGURATION.md](CONFIGURATION.md) (settings), [BUILDING.md](BUILDING.md) (build steps), and [STYLE.md](STYLE.md) (code style).

## Structure

One process. `main_windows.zig` starts it on Windows and `main_linux.zig` on Linux, `App` owns everything long-lived and runs it from the main thread's loop and tick, and each feature sits in its own folder under `src/`. Imports point down:

```
main_windows.zig,         process setup, single instance, main loop
main_linux.zig
   │
   ▼
app.zig (App)             owns every subsystem; runs the tick
tray.zig, control/,       callbacks and actions that take *App
protocol/run.zig
   │
   ▼
features                  thumbnail/  panels/  map/  dialog/  hotkeys/
                          chatlog/  activity/  notifications/  clients/
                          travel/  layout/  drag/  update/  ...
                          config/: the profile and global settings model
   │
   ▼
platform/                 OS declarations and wrappers
util/, log.zig, log/      shared helpers, the log
```

- Features import each other sideways (`chatlog/` uses `notifications/`, which uses `clients/`), but never `app.zig`. `import_cycles.py` enforces it: a cycle between features fails unless its files are listed in `tools/checks/allow/import_cycles.txt`, which holds exactly the top layer.
- A feature reaches `App` through a narrow interface instead: the dialog through `dialog/dialog_host.zig`, panels through `PANEL_HOST`, and window procs through `app.g_app` (see [Module dependencies](#module-dependencies)).
- `platform/` imports only `log.zig` and `util/`, and `util/` only `log.zig`; `import_cycles.py` fails on any other import from either.
- Shared code reaches the OS through `platform/` facades, each picking a backend (`const impl = switch (builtin.target.os.tag)`) from `windows/`, `x11/` (the display) `linux/` (the rest of Linux) or `macos/`; `freetype/` holds the FreeType code both share. Only `platform/`, the entry points and `tests.zig` import a backend, and nothing else tests `builtin.target.os.tag`; one-OS behaviour reads a facade's capability constant. `style_check.py` enforces both, with the sites not yet converted listed in its allow file. See STYLE.md §8.

## Overview

- One executable per OS, `eve-maj-preview`: on Windows `eve-maj-preview.exe` (`src/main_windows.zig`), built for the Windows subsystem, which opens a console only when the log level is `debug`; on Linux `zig build linux` (`src/main_linux.zig`, see [Linux entry point](#linux-entry-point-main_linuxzig)).
- The configuration window runs in-process on the main thread using `knots` and Vulkan. `zig build config` launches the app with `--config`.
- `zig build test` runs `src/tests.zig` (Debug build), which imports every tested module. `zig build check` type-checks the app without emitting a binary; ZLS runs it on save. End-to-end and performance tests live in their own repo, eve-maj-preview-testing.
- `knots` is vendored in `deps/knots/`. Local changes are marked `EVE-Maj patch` and listed in `deps/knots/PATCHES.md`.

## Files on disk

All paths are relative to the app's folder, which each entry point makes the working directory at startup: the exe folder on Windows (`main_windows.zig`), and on Linux `$XDG_CONFIG_HOME/eve-maj-preview`, by default `~/.config/eve-maj-preview` (`main_linux.zig`, `platform/linux/settings_folder.zig`). On its first start there, `config/files.zig`'s `moveAppFolders` moves in the `profiles/`, `data/` and `logs/` that earlier Linux builds kept beside the exe; if the profiles won't move, the app runs from the exe folder.

| Path | Contents | Owner |
|---|---|---|
| `profiles/<name>.json` | Per-profile `Config` | `config/profiles.zig` |
| `profiles/global.settings.json` | Cross-profile `config.Global` | `config/global.zig` |
| `profiles/backup/` | Profiles deleted, reset, imported over, unreadable, or backed up from the profile menu (`<unix time>_<name>`) | `config/profiles.zig` |
| `data/colors.json` | Generated system and character colours | `clients/auto_colors.zig` |
| `data/character_ids.json` | Character name → EVE ID | `chatlog/character_ids.zig` |
| `data/character_accounts.json` | Character ID → ID of the EVE account it's on, as seen on its running client | `eve_settings/character_accounts.zig` |
| `data/copied_settings.json` | What the copy rules last gave each EVE settings file, and what each source held when it was last read and for which monitor setup | `eve_settings/copy_memory.zig` |
| `data/setup_layouts/<server>-<character id>-<setup>.dat` | The window layout of each automatic copy rule's source on each monitor setup | `eve_settings/setup_layouts.zig` |
| `data/portraits/{id}.jpg` | Character portraits | `dialog/knots/portraits.zig` |
| `data/installer_settings.json` | The installer's update choices (Setup on Windows, `install.sh` on Linux), read as `config.Global` only while `global.settings.json` is missing, so the run stays a first run | `config/global.zig` |
| `data/logo_colors.json` | Colour picked from each sov-holding alliance's logo. Holds up to 200; once full it's emptied and refilled, since old entries are mostly alliances long gone | `map/stats_feed.zig` |
| `logs/eve-maj.log`, `.old` | Log, rotated at 20 MB; while `hide_names_in_logs` is on, each line has its names swapped for codes as it's written (`log/redact.zig`) | `log.zig` |
| `logs/eve-maj-crash.dmp` | Minidump of the latest crash | `platform/windows/crash.zig` |

### File safety and migration

- At startup, `config/files.zig`'s `migrateLegacyLayout` moves files that older versions kept beside the exe into `data/` and `logs/`. It never replaces a file already there.
- Every save writes `<file>.<hex>.tmp` and renames it over the file (`platform/atomic_file.zig`), so a crash mid-save never leaves a half-written file.
- Also at startup, once this is the only instance, `sweepTempFiles` deletes `.tmp` files a killed process left behind in `profiles/`, `data/` and `data/portraits/`.

## Startup and teardown (`main_windows.zig`)

### Startup sequence

1. **Process setup:** Set per-monitor DPI awareness and install crash and panic handlers (`platform/windows/crash.zig`).
2. **Working directory:** Set it to the exe's folder and move files from older layouts (see [File safety and migration](#file-safety-and-migration)).
3. **Arguments:** Parse `--profile` / `-p`, `--config` and `--protocol <url>` (`arguments.zig`).
4. **Protocol forwarding:** With `--protocol`, forward the URL to the running instance over `WM_COPYDATA` and exit. Runs before the single-instance check, so links work while the app is running.
5. **Single instance:** Claim the `Global\EVE-Maj-Preview-SingleInstance` mutex. If it's taken, wait for the running instance's window, send it `evemajpreview://config` so its settings open, and exit.
   - A copy started with `--after-update` instead waits for the version it replaced to exit.
   - Once the mutex is held, `update/swap.zig` deletes what the last update left.
   - Only after this are unknown arguments rejected, so a second launch with bad arguments still brings up the running instance.
6. **Environment and stores:**
   - Sweep leftover `.tmp` files, skipped if the working directory couldn't be set to the exe's folder.
   - Start the hotkey hook thread (`hotkeys/windows/hook_thread.zig`).
   - Load `config.Global` and apply it through `control/external_settings.zig`'s `apply`: log level, debug console, startup entry, protocol handler and whether screen capture shows the app's windows. The same call runs again after each Save.
   - Create the hidden timer window, whose messages are the main loop's `Mailbox`; `App.init` takes that mailbox, and the profile and `CharacterIds` as `App.Loaded`.
   - Set `app.g_app`, start the dialog host (`dialog/knots/host.zig`) and load the UI language (`lang/`).
7. **Startup update** (`update/startup.zig`, shared with `main_linux.zig`, which each hands its own wait):
   - Unless update checks are disabled, start the update check thread (`update.zig`).
   - With Auto-Update (`auto_update`), wait for it, at most 3 s and showing nothing. If it finds a newer release, install it with the App's `update_install`, which Update Now uses later, then exit without starting the App.
   - The install shows a grey splash (`update/progress_splash.zig`) that colours in from the bottom up as the download goes. There is no splash otherwise.
   - A copy started with `--after-update` doesn't wait or install.
   - A release Auto-Update already restarted into (`last_auto_update_version`) is left to Update Now. So a release that still reads as newer once installed can't reinstall itself in a loop.
8. **Subsystems:**
   - Hand `App.start` the tray's owner, the timer window; it does the rest of this step.
   - Put the profile on the places of the monitors connected (`control/monitor_setups.zig`).
   - Start the History and Intel panels, `MapPanel`, `Scout`'s event hooks, the focus hook and the tray icon.
   - Run `restart.run` from nothing running: scan windows, build the `ThumbnailSet`, create and wire `chatlog.Monitor` and `Trackers`, start the chatlog worker, create the `HotkeyManager` and start the tick timer.
   - Queue the character-ID backfill, and move clients if `move_on_startup` is on.
9. **Focus grant:** Install it (`platform/windows/focus_grant.zig`).
10. **Message loop:** With `--config`, or on the first run, open the configuration window, then run the `GetMessageA` loop until the app quits.

### Teardown sequence

`main_windows.zig`'s `defer`s run in reverse order of registration:

1. **Process-wide services:** Uninstall the focus grant, shut down the sound and TTS workers, then wait for one-shot threads (see [Worker lifecycles and limits](#worker-lifecycles-and-limits)).
2. **Dialog host:** `knots_host.deinit` runs before `App.deinit`, while the store it edits still lives.
3. **`App.deinit`:** Tears down everything `App` owns, the `ProfileStore` included, freeing each part before anything it borrows from. Also copes with a startup that failed partway.
4. **`app.g_app`:** Set to null after `App.deinit`. Window procs and hooks that fire after this see null and do nothing.
5. **Timer window:** Destroyed after `App.deinit`, which still stops its timers through it.
6. **Hook thread:** Stopped last, since `App.deinit` unregisters the hotkey manager's hooks through it.

### Linux entry point (`main_linux.zig`)

- **Building:** `zig build linux`, on Linux, as it links libX11. `zig build check -Dtarget=x86_64-linux-gnu` type-checks it anywhere.
- **Single instance:** after parsing the command line as `main_windows.zig` does, it claims `x11/single_instance.zig`'s X selection, which the server frees if the app dies.
  - A later launch leaves its `--protocol` URL, or `evemajpreview://config`, on the instance's window for `protocol/run.zig` to run, and exits.
  - `--after-update` polls the selection until the replaced copy lets go.
- **Startup:** loads the settings and the profile, opens the configuration window on `--config` or a first run, and checks for and installs updates before starting the App as `main_windows.zig` does, splash included.
- **Loop:** runs `App` on the `EventLoop` (see [Main thread messages](#main-thread-messages-platformwindowsmessageszig)), which also watches the session bus (`linux/session_bus.zig`). A turn of it is `MainLoop.turn`, which the configuration window's wait also runs. SIGINT and SIGTERM end the loop, so App tears down.
- **X events** go to:
  - the scout, the window manager and the foreground (`x11/foreground_watch.handleXEvent`, on `_NET_ACTIVE_WINDOW`);
  - the monitor list (`x11/displays.zig`) and the key grabs;
  - the thumbnail set (`handleNativeEvent`), which feeds the live previews and passes input to `control/thumbnail_input.zig`;
  - the panels (`panel_window.handleXEvent`, and `handleTimer` for their timers) and the region select's window (`region_window.handleXEvent`);
  - the tray icon, the clipboard (`x11/clipboard.zig`) and the configuration window's timers (`dialog_window.handleTimer`).
- **Windows-only features:** CPU Priority and the taskbar marks do nothing where their facade's `IS_SUPPORTED` is false, and the configuration window hides their settings.

### macOS entry point (`main_macos.zig`)

- **Building:** `zig build macos -Dtarget=native`, on a Mac, as it needs Apple's SDK.
- **Folder:** settings, profiles and logs are in `~/Library/Application Support/eve-maj-preview`, never in the app bundle, whose signature a written file would break.
- **Single instance:** a lock on `instance.lock` there. A later launch sends its `--protocol` URL, or `evemajpreview://config`, as a distributed notification, and exits; `--after-update` waits for the lock instead. macOS opens `evemajpreview://` links in the running app itself.
- **Loop:** `maj_loop_turn` turns AppKit's event loop. Posts and timers share one queue (`macos/native/loop.m`), which also runs while a menu is open or a window is resized, and call `deliver`. The configuration window's own loop runs the same queue.
- **Permissions:** `permissions/macos.zig` shows which of Screen Recording and Accessibility is missing. macOS applies Screen Recording to the next start, so its Restart button ends the loop and the app starts a new copy of itself.
- **Quit:** the menu, SIGINT and SIGTERM end the loop; a logout saves the state first.

## `App` and lifecycle (`app.zig`)

`App` owns every long-lived subsystem. Main thread only.

| Field(s) | Lifetime |
|---|---|
| `store` (`ProfileStore`), `global_settings`, `character_ids`, `scout`, `focus`, `trackers`, `tray_icon`, and in `persistent` (`Persistent`): `roster`, `character_accounts` (`CharacterAccounts`), `auto_colors` (`AutoColorStore`), `exclusions` and `check_marks` (both name sets, `Exclusions`), `auto_move` (`auto_move.Verifier`), `notifications` (`NotificationCenter`), `intel` (`Intel`), `panels` (`Panels`: the History, Intel and Map panels), `cpu_priority` (`CpuPriority`), `left_behind` (`left_behind.Checker`), `ore_prices` (ore price `Fetcher`), `layout_copier` (`LayoutCopier`), `update_install` (`install.Install`) | Whole run, across profile switches and Saves. `store` itself is replaced on a profile switch. |
| `persistent.auto_minimizer` | Whole run; reset when a different profile loads, restarting each client's idle delay. |
| `rebuilt.hotkey_manager` | Rebuilt by `restart.run` on every reload. |
| `cycle` | Each cycle hotkey's position; reset whenever the hotkey manager is rebuilt. |
| `rebuilt.thumbnail_set` | Built at startup, or on a reload after a build failed, then kept, since remaking its windows shows them one by one. A Save only refills it, as the dialog has already previewed the changes. A profile switch restyles it in place, following a new view mode, then refills it. |
| `rebuilt.chatlog_monitor` | Kept across reloads, paused while they run. Rebuilt only when the log folders change, and destroyed when log monitoring is turned off. |
| `rebuilt.list_window` | Built and torn down with `thumbnail_set`, and by `followViewMode` when the view mode starts or stops showing it; `client_list` and `thumbnails_and_list` modes only. |

### Invariants

- `App` owns, lends, routes and orders. It builds and tears down parts, lends them out (`notifier()`, `commands()`, the hosts), routes events, outcomes and requests with a call each, orders the tick's phases and runs reloads.
  - It never decides whether a feature acts: the feature checks its own settings. `style_check.py`'s `app-setting-branch` holds app.zig to this, with no exceptions: the settings that reach outside the app are applied by `control/external_settings.zig`.
- Rebuilt subsystems are read from `App` each time, never cached elsewhere.
- State that must survive a rebuild lives on `App`: cycle exclusions, check marks, notification history, the auto-minimize toggle (an override on `auto_minimizer`).
- Every user command, whether from a hotkey, the tray or a protocol link, runs through `App.commands()` (`hotkeys/commands.zig`).
  - `Commands` holds pointers into `App` rather than living on the `HotkeyManager`. The manager is rebuilt on each Save and profile switch, so tray and protocol commands don't depend on it existing.
  - A command is given the current `ThumbnailSet` and runs whatever its pointers reach. It returns an `Outcome` only for what needs a part only `App` holds: activate a client, switch or cycle profiles, toggle a panel or auto-minimize, suspend hotkeys, return to the last app, or exit. `App.runHotkeyOutcome` then carries it out.
- `ThumbnailSet` borrows only the store, exclusions, check marks, auto colours and roster (`ThumbnailSet.Borrowed`). `App` passes in its `thumbnail_windows.Handler`, whose `destroyed` the Windows backend's own-process `EVENT_OBJECT_DESTROY` hook calls, so `thumbnail/` imports no input or panel code.

### Reload entry points

| Call | Trigger | Effect |
|---|---|---|
| `requestProfileSwitch` → `switch_profile` event → `switchProfile` | Tray, hotkey | Deferred to the next message-loop turn, since the switch tears down subsystems such as the hotkey manager, which may be the caller still running. |
| `switchProfile` | Protocol link, dialog | Loads the profile into a new store, then runs `restart.run`. |
| `saveSettings` (`DIALOG_HOST.save`) | Dialog Save | Commits `live` → `saved` on the same store, runs `restart.run` adopting a copy of the global draft, then writes and applies `config.Global`. Does nothing if neither the profile nor the global settings changed. |
| `onLiveProfileEdited` (`DIALOG_HOST.run`) | Every dialog edit | Restyles and reflows, following a view-mode change in place. |

`restart.run` (`control/restart.zig`) runs both at startup and on every reload. It follows the steps `control/restart_plan.zig` (pure, tested) lays out: which subsystems are kept, paused or rebuilt, in what order, and what to bring back up if a step fails.

- If the chatlog worker is kept, it's paused while the new trackers are wired in and it's given the new profile's chat-alert rules (the `apply_monitor_profile` step), then resumed.
- A new `ProfileStore` is built before anything is torn down, so a load failure leaves the running profile intact.
- On a profile switch the `ThumbnailSet` is kept. `install_profile` refreshes its caches, which borrow from the store it frees. `restyle_thumbnail_set` then resets its visibility as a new set's, follows the view mode, and moves and redraws every thumbnail in one pass.

## Main thread messages (`platform/windows/messages.zig`)

`timerWindowProc` (`main_windows.zig`) is the central dispatcher. `platform/windows/messages.zig` defines the app's own `WM_*` messages and checks they're unique, so `platform/windows/win32.zig` keeps only Windows' own.

Other threads wake the main thread with an `events.AppEvent` (`events.zig`), posted through a `platform/mailbox.zig` `Mailbox`, which also runs the main loop's timers (`events.Timer`).

- **Windows** (`windows/mailbox.zig`): a post is one `WM_MAILBOX` message carrying the event's kind and a small payload, never a pointer. The timer window turns that message, or a timer's, into a `mailbox.Delivery`.
- **Linux:** `platform/linux/event_loop.zig`'s `EventLoop` stands in for the message loop. Posts cross a non-blocking pipe as 16-byte records, and its own table keeps the timers. `wait` polls the pipe and the fds it's given: the X server's connection, and the configuration window's while it's open.
- On both, `AppEvent.fromDelivery` checks the delivery and `App.handleEvent` runs it.

| Message / timer | Handler |
|---|---|
| `WM_TIMER`: `events.Timer.tick` | `App.tick`. |
| `WM_TIMER`: `events.Timer.hide_debounce` | `focus.onHideTimer`: hides thumbnails after focus leaves EVE. |
| `WM_HOTKEY` | `focus_grant.handleWmHotkey`: only its conduit hotkey arrives this way. |
| `WM_TRAYICON`, `WM_COMMAND` | `tray.Icon` (`tray/windows.zig`). |
| `TaskbarCreated` (registered) | `tray.Icon.handleTaskbarCreated`: re-adds the icon after Explorer restarts, and has the tick re-mark every client for the taskbar; the tick also retries a missing icon every 5 s. |
| `WM_COPYDATA` | `protocol/run.handleText`: `evemajpreview://` URLs from a second process, read by `single_instance.receivedUrl`. |
| `WM_MAILBOX`: `hotkey` | `HotkeyManager.handleHotkeyPress` → `Commands` → `App.runHotkeyOutcome`. |
| `WM_MAILBOX`: `hotkeys_state_changed` | Raises the "hotkeys suspended" or "resumed" notification. |
| `WM_MAILBOX`: `key_captured` | `hooks.onKeyCaptured`: a bare Win press or Alt+Tab-like combo the dialog is recording. |
| `WM_MAILBOX`: `switch_profile` | `App.runPendingProfileSwitch`. |
| `WM_MAILBOX`: `knots_command` | `DialogHooks.run_command` (`dialog/knots/host.zig`): dialog work that replaces documents or touches the app, run between frames. |
| `WM_MAILBOX`: `ore_prices_fetched` | `App.applyFetchedOrePrices`: saves a refresh, then hands every result to the dialog. |
| `WM_MAILBOX`: `chatlog_findings` | `App.showChatlogFindings`: delivers what the chatlog worker just queued and redraws the thumbnails, client list and alert panels, rather than waiting for the next tick. |
| `WM_ENDSESSION` | `App.saveBeforeAbruptExit`: writes pending auto colours and log lines, since Windows may end the process once it returns. |

`messages.zig` also defines `WM_HOOK_REQUEST`, which goes to the hook thread rather than the timer window (see [Cross-thread data](#cross-thread-data)).

## The tick (`App.tick`)

Driven by `WM_TIMER` at `timer.scan_interval_ms` for 2 s after anything happens, and otherwise every 1 s (`control/tick_pace.zig`, pure, tested).
- **What starts the fast tick (`App.wake`):** With no clients open, waking alone doesn't speed it up.
  - Input, hotkeys and the app's own messages, seen in the message loop (`main_windows.zig`, through `control/windows/waking_messages.zig`). The cursor moving over the Client List or the History, Intel or Map panels doesn't count (`App.wakeForPointerMove`).
  - On Linux, X input (`main_linux.zig`, through `control/x11/waking_events.zig`) and every mailbox post. The StatusNotifierItem tray's clicks arrive over D-Bus and wake it themselves.
  - The foreground hook, `WM_COPYDATA`, and Scout's rename, minimize and destroy hooks.
  - A tick that finds a client joining, leaving or logging in or out.
- **What keeps it fast (`App.isBusy`):** the dialog, a drag or a hover zoom. Also an alert that's flashing or about to expire, an auto-minimize about to fall due, a pending auto-move check, or CPU Priority settling.

Work that runs less often than every tick (every 2 s, every 15 min, ...) is timed by `util/schedule.zig`. Each interval is measured from the start of the tick that ran it, and the work runs on whichever tick lands nearest the due time rather than the first one past it. Timer ticks often arrive a few ms early, which would otherwise push the work back a whole tick.

```text
1. tray.Icon.retryIfMissing         re-add a missing tray icon, at most every 5 s
2. alert_effects.releaseUnused      on full-scan ticks only: stop audio threads no alert uses
3. Scout.update(should_scan)        hook events, plus a full EnumWindows at least once a second
4. Roster.sync / refreshConfig / setActive
                                    mirror Scout's windows, read new names' settings, record the foreground window
5. CpuPriority.update               set each client's CPU priority from its role, slowing background ones once focus settles
6. Verifier.followSync              auto-move clients that joined or logged in and verify pending moves; then actions.minimizeJoined starts new ones minimized
7. taskbar.Marks.sync               mark clients so the taskbar hides over them (hide_taskbar_over_clients) and doesn't peek at them (block_taskbar_peek): all on a setting change or Explorer restart, else new ones
8. AutoColorStore.flushIfNoClients  save generated colours, once no client is left
9. membership.clearDeparted         drop the cycle exclusions and check marks of clients that logged out or closed
10. HotkeyManager.syncFocusFilter   tell the hook thread which windows are EVE, for require_eve_focus
11. hooks.logFailedPosts            log hotkey posts the hook thread couldn't make
12. focus.afterActiveRefresh        record focus, resync cycle cursors
13. Roster.expireAlerts             drop expired alerts; flashing ones redraw, and once more as the flash ends
14. Roster.refreshMinimized         each client's minimized state, skipping the dragged one
15. ThumbnailSet.updateConnections  the thumbnails' connection maps, from the intel pins
16. ThumbnailSet.update             create, destroy or rename thumbnails to match the roster
17. ThumbnailSet.checkHover         clear the hover border and zoom of thumbnails the cursor has left
18. DialogHooks.follow_tick         the open dialog redraws after a login, logout or close (Characters tab), a thumbnail move (Placement tab), or a name lookup or a pass over the copy rules (EVE Settings tab)
19. ListWindow.render               the client list, when shown
20. AutoMinimizer.check             minimize idle clients on the roster
21. ThumbnailSet / Panels.followScreens, ThumbnailSet.repairLivePreviews, CharacterAccounts.follow
                                    on full-scan ticks only: follow a change of monitor setup (control/monitor_setups.zig), then place every thumbnail again once monitors come or go, keep the panels on a connected one, start again any live preview the OS dropped, and learn which account each new client is on
22. chatlog.Monitor.update + drain  delivery.deliver: findings to Roster (systems), Intel (pins), Notifier (alerts) and Scout
23. Panels.update                   the map takes new feed snapshots; then every panel renders, after the chatlog so they list this tick's alerts
24. Trackers.tick                   throttled push of rates and resources onto the roster; alerts via Notifier;
                                    then redraw the thumbnails it marked dirty
25. Checker.checkIfDue              every 2 s, Travel Mode's left-behind check
26. Fetcher.fetchIfStale            hourly, with no EVE client open: fetch ore prices if the saved ones are stale
27. LayoutCopier.follow             run what's asked for or due of the copy rules
28. GameWindow.follow               on full-scan ticks, macOS only: keep the monitor and UI scale EVE starts with as the setup in use has them
29. followClientLogFolders          on a client change, off Windows: a missing log folder takes that client's Wine prefix's
30. adjust tick interval            scan rate while awake or busy, else the 1 s idle rate
```

`tick` runs steps 4–12 as `discoverWindows`, 13–20 as `updateThumbnails`, 22 as `ingestLogs` and 23–25 as `updatePanels`; 26 is `Fetcher.fetchIfStale`, 27 `LayoutCopier.follow`, 28 `GameWindow.follow`, 29 `followClientLogFolders` and 30 `scheduleNextTick`.

## Threads and concurrency

| Thread | Module | Talks to main via |
|---|---|---|
| Main | `main_windows.zig` (message loop, window procs, WinEvent hooks, tick, config window) | — |
| Hotkey hooks | `hotkeys/windows/hook_thread.zig` (`WH_KEYBOARD_LL` / `WH_MOUSE_LL`, time-critical priority) | Posts `hotkey` and `key_captured` events; main changes bindings through `hook_thread.call`. |
| Chatlog worker | `chatlog.zig` | Mutex-guarded queues in `chatlog/queue.zig`, and a `chatlog_findings` event once it queues findings, coalesced until main drains them. |
| TTS worker | `notifications/tts.zig`, speaking through `platform/speech.zig` (STA COM and SAPI on Windows, speech-dispatcher on Linux) | Fire-and-forget command queue (`notifications/worker.zig`). |
| Sound worker | `notifications/sound.zig`, playing through `platform/sound_player.zig` (Media Foundation + `waveOut` on Windows, `paplay` on Linux) | Fire-and-forget command queue (`notifications/worker.zig`). |
| Update check | `update.zig` (one-shot at startup and each time the dialog opens) | Mutex-guarded `update.Status`. |
| Update install | `update/install.zig` (one-shot, from Update Now or at startup; App's `Install`, lent to the dialog) | Atomics on `Install`. Update Now's also posts a `knots_command` event per stage and every 256 KB, then one to exit; the startup install's wait reads the atomics. |
| Dialog helpers | `pickers.zig`, `portraits.zig` (one-shot) | A `util/background.zig` `Queue`, then a `knots_command` event. |
| Character names | `eve_settings/character_names.zig` (one-shot, from the EVE Settings tab's Look Up Names) | A `Job`, taken as the open dialog follows the tick. |
| Copy rules | `eve_settings/copy_pass.zig` (one-shot, whenever `LayoutCopier` finds a pass due or the user asks for one) | A `Job`, taken on the tick. |
| Ore prices | `activity/ore_prices.zig` (one-shot, from Fetch Prices or once `ore_price_refresh` finds the saved prices stale; App's, lent to the dialog) | A `util/background.zig` `Queue`, then an `ore_prices_fetched` event. |
| Map stats | `map/stats_feed.zig` (one-shot every 15 min while the Map Panel shows; taking a snapshot starts a second job for the logos of alliances it hasn't seen) | A `Job` each, taken on the tick. |
| Eve Stars calls | `map/evestars_feed.zig` (one-shot per request: character list, send destination, route plan, Ansiblex list, avoid list read or change; at most one of each kind in flight) | A `Job` per kind, taken on the tick or the panel's 100 ms timer. |
| Eve Stars activity | `map/activity_feed.zig` (one-shot every 10 min for the kill and jump totals over the picked span; see [Map data and feeds](#map-data-and-feeds-map) for a second, NPC-kill fetch) | A `Job` each, taken on the tick or the panel's 100 ms timer. |
| Live sov campaigns | `map/campaigns_feed.zig` (one-shot every 10 s while a running sov timer is listed for the shown regions) | A `Job`, laid over the stats snapshot on the tick. |
| zKillboard feed | `map/zkill_feed.zig` (one-shot runs while the Map Panel shows kills; see [Map data and feeds](#map-data-and-feeds-map)) | A `Job`, taken on the tick. Its read position and requested IDs (`Progress`) travel in the batch: a run holds them until main takes it. |

The dialog helpers, ore prices and map feeds all run through `util/background.zig`. A feed uses a `Job` (one run at a time, newest result kept); the dialog helpers and ore prices use a `Queue` (results stacked). A run's thread is handed a counted cell, never a pointer to its owner, so the owner may be freed mid-run: whichever lets go last frees the cell and any result nobody took. Results pass through `util/handoff.zig`'s lock-free `Slot` and `Stack`, so neither thread waits on the other. `style_check.py`'s `thread-spawn` rule keeps new threads on it; the threads in the allow file are long-lived workers, or reach only globals and state kept for the app's run.

### Worker lifecycles and limits

- **Audio workers:** TTS and sound share `notifications/worker.zig`'s `Worker`. Each thread starts with the first alert that needs it and waits on a condition variable while idle.
  - Once a second, `alert_effects.releaseUnused` checks the profile with `rules.hasAudibleAlert`. If no alert would still speak (or play a sound), the speech (or sound) thread is stopped along with its engine, provided it has nothing queued.
  - `pushAlert` drops the oldest waiting alerts past a limit (`tts_max_waiting` for speech, 3 for sound), minor alerts first.
  - `push` (voice settings) is never dropped.
- **One-shot threads:** Started through `util/detached.zig`, mostly by way of `util/background.zig`, which counts them. At exit each entry point waits up to 2 s for them through `App.waitForBackgroundThreads`; if any are still running, it saves with `App.saveBeforeAbruptExit` and ends the process rather than freeing state they still hold.

### Cross-thread data

- Chatlog: `commands` (main → worker); `system_updates`, `notifications`, `session_starts`, `intel_sightings` (worker → main). Every other `chatlog.Monitor` field, its `Interpreter` included, is owned by one thread.
- `activity/tracker.zig` trackers: written by the worker, read by main, each under its own mutex.
- `CharacterIds` locks its own map.
- Hook bindings, held presses and the `require_eve_focus` filter: hook thread only. Main changes them through `hook_thread.call`, which posts the change to the hook thread as `WM_HOOK_REQUEST`, runs it there and waits for it to finish.
  - The hook thread never logs while a hook is installed: waiting on the log lock could stall it past `LowLevelHooksTimeout`, and Windows would silently drop the hook. Changes report their outcome for main to log, and failed hotkey posts are counted for `App.tick` to log.
- The worker reads `config.Global` ore prices, so new global settings, and prices a refresh saves (`Fetched.save`, with the worker paused by `Monitor.pauseWorker`), are adopted only while it's stopped.

## Window discovery, thumbnails and overlays

### Discovery and roster

- **`clients/scout.zig` (`Scout`):** finds client windows, keeping visible ones that match a `window_filters` entry.
  - **The walk:** on Windows it walks the top-level windows with `GetWindow`, falling back to `EnumWindows` when a window closing mid-walk cuts the walk short. The OS's side (the walk; a window's class, process, executable and title; the per-process watches for renames, minimizes and closes) is `platform/window_scan.zig`, which picks `platform/windows/` or `platform/x11/`.
  - **Matching:** the class name is checked first, and the exe path only for windows not already tracked, since opening the process is far slower. Where windows have no class name (X11), filters match by executable alone and an EVE client is told by `exefile.exe`.
  - **Rejects:** a window the filters reject is remembered by its id until the filters change or a scan no longer sees it, so later scans skip it. One that doesn't name its process yet is checked again.
  - An EVE window (class `trinityWindow`) takes its character name from the title, `EVE - <name>`. Any other window a filter matches (`is_eve_client` false) is named after the filter, since its title isn't a stable identity.
  - Per-process `EVENT_OBJECT_NAMECHANGE` and `EVENT_OBJECT_DESTROY` hooks catch logins, logouts and closes between scans; a minimize hook only wakes the tick, which reads the new state. A new window's title is read again once its process is hooked; scans re-read titles only for processes whose title hook failed.
  - The destroy hook only records the hwnd; `Scout.update()` drops it before handing out the window list, so the slice a tick borrows never changes under it.
  - No creation hook: it would fire for every window on the desktop.
- **`clients/roster.zig` (`Roster`, tested):** One `Client` record per tracked window, kept for the whole run. `Roster.sync` mirrors `Scout` once per tick and is the only place clients are added or removed.
  - **Holds, per client:**
    - Identity: an owned copy of the character name, the login time, and the display name, character colour and minimize exclusion read from the profile.
    - Location: the current system and Travel Mode's jumps. Only `updateSystem` writes the system, and it ignores log events older than the one it has. The system is cleared at logout and when log monitoring is turned off.
    - Window state: minimized or not, when it went idle, and when a click last brought it forward.
    - Readings: combat, mining and bounty figures.
    - Alerts: the ones on screen and their throttle.
    - `last_sync`: whether the last sync saw it join or log in.
    - `revision`: bumped on every change a view displays, so views can tell when to redraw.
  - **Roster-wide:** `active`, the foreground EVE window, written only by `setActive`; and `names` (`clients/name_book.zig`), every character the clients and profiles named this run, numbered as Hide Character Names shows them. While that's on, `control/restart.zig` points the profile at it (`Config.name_book`), and every name drawn or spoken goes through `Config.displayName`, `shownName` or `withHiddenNames`.
  - **Read by:** `Notifier`, Travel Mode, `AutoMinimizer`, `focus.Tracker`, the membership hotkeys, the client list, the Map Panel's marks (`panel_host.Host.roster`), the Intel Panel's nearest client, and each thumbnail at render (`readingsOf`).
  - **Survives rebuilds:** The roster lives on `App`, so a `ThumbnailSet` rebuild or profile switch loses no client state and needs nothing copied over. Each thumbnail copies its client's system name from the roster when the `revision` changes and the text differs.
  - **Exclusions and check marks:** Neither is copied onto it. The overlay asks `App.exclusions` and `check_marks` by name, and the list asks `exclusions`. A toggle bumps the matching clients' revisions (`Roster.bumpByName`).

### Thumbnails and rendering

- **`thumbnail/set.zig` (`ThumbnailSet`):** Owns the `ThumbnailWindow` list (linear search; a few dozen at most), keeps it in step with `Scout`, schedules layout, owns the `Renderer` and `DragOverlays`, and borrows App's `AutoColorStore`. Callers outside `thumbnail/` reach the hover zoom and drag overlays through its methods.
- **`thumbnail/window.zig` (`ThumbnailWindow`):** One per client in `thumbnails` and `thumbnails_and_list` modes, keyed by `source_window` to its roster client. Its two windows are a `platform/thumbnail_windows.zig` `Pair`, which the hover zoom, arrange, drag and snapping also go through rather than an `HWND`:
  1. The picture, with the client's live preview (`platform/live_preview.zig`), or a plain fill when live preview is off for that character, which `Pair.setBackground` keeps on the window: painted on `WM_ERASEBKGND` on Windows, the window's own background on X11. `applyLivePreview()` starts or stops it when settings change.
  2. The overlay on top (border, texts, connection map, alerts), drawn into the pair's `OverlayBitmap` and shown with `present`.
  - In `client_list` and `nothing` modes the set holds no thumbnails.
  - Whether thumbnails are shown (the visibility hotkey, auto-hide when focus leaves EVE) applies to the whole set, through `ThumbnailSet.visibility`. Only the region tool hides individual thumbnails.
  - A thumbnail's render state (active, inactive, alert, minimized, dragging) isn't stored; `effectiveRenderState()` works it out on each render.
  - Hover isn't a render state: `is_hovered`, which only `ThumbnailSet.setHovered` writes, swaps in the hover border alone, redrawing just that thumbnail.
- Two `ThumbnailWindow` fields belong to other modules, which alone write them: `render_cache` to `thumbnail/overlay.zig`, and `is_dragged` to `drag/thumbnail.zig`, which also alone writes `ThumbnailSet.drag_grab`.
- **Rendering:**
  - `thumbnail/renderer.zig`: owns `FontCache` and `HoverZoom`; skips a redraw when `RenderSettings` are unchanged.
  - `thumbnail/look.zig` (pure, tested): decides `RenderSettings`, everything the overlay shows, from the profile and a `Subject` (the thumbnail's state as plain values). Settings are compared by walking their fields at comptime, so a newly added field is never left out of the comparison.
  - `thumbnail/overlay.zig`: reads what only Win32 can tell (DPI, client size, minimized, the clock) into that `Subject`, then paints.
    - Its `render_cache` points into the thumbnail's strings rather than copying them. So those strings are only replaced through `ThumbnailWindow.replaceText`, which clears `render_cache.settings` first so the cache never reads a freed string.
  - `thumbnail/draw.zig`: text, border and exclusion primitives; text goes through `platform/text.zig`'s `Pen`, so it compiles for Linux too.
  - `thumbnail/hover_zoom.zig` + `layout/zoom.zig`: click-through enlarged copy under the cursor.
- **Layout (`layout/`, mostly pure):**
  - `spaces.zig`: which thumbnail space a character goes to, and its cell.
  - `region_grid.zig`: grid math inside a space.
  - `placement.zig`: per-space cells and hand-placed positions, pulling a saved one that's off every monitor onto the nearest without changing what's saved.
  - `monitors.zig`: monitor bounds and DPI.
  - `monitor_setup.zig`: the monitors connected now as a monitor setup, and whether a place on screen may be saved (`canSavePlaces`; see [Monitor setups](#monitor-setups)).
  - `thumbnail/arrange.zig`: applies the layout to windows, again whenever the monitors change (`followScreens`).

### Panels and shared chrome

- `platform/windows/gdi_overlay.zig`: DIB-backed layered windows. `util/pixel_buffer.zig`: pure ARGB drawing (rects, anti-aliased lines and circles, rounded frames, text coverage, and masks of discs and bands, filled, outlined or striped). A `Canvas` has a `scale`, its pixels to a unit, and every function takes units; it's 1 for all but the panels on macOS.
- `platform/panel_window.zig` (`PanelWindow`): the window shared by the client list, the History, Intel and Map panels, and their ⋯ menus.
  - **Facade:** holds what both OSes share (the allocator, the fonts and the last frame's signature) and builds `beginFrame` on each backend's `sizeFrame`. Shared code reaches the window only through its methods (`clientSize`, `font`, `ownWindow`).
  - **Input:** `PanelClass(Owner, class_name, handle)` routes a class's input to `handle` on each window's owner. `shownBounds` lists the other shown panels for snapping to them.
  - **Units:** panels lay out, draw and save their sizes in units of `CONTENT_SCALE` pixels: 1 on Windows and X11, a point's 2 on macOS, where a panel is then the size its settings say and sharp on a Retina screen. `PanelWindow` and `PanelClass` turn window sizes, frames and pointer positions into units, and the canvas, the fonts (`UNMADE_FONT`), the icons and the map's name sprites draw at the scale. Places on the screen (`bounds`, saved positions, snapping, where a ⋯ menu opens) stay in pixels.
  - **Sizes:** `setMinimumSize` holds a normal window to a least size on both OSes (the Map Panel's window procedure answers Windows' `WM_GETMINMAXINFO` with `minimumOuterSize`). `refreshHz` reads the screen's refresh rate (none on X11), and `HAS_NATIVE_FRAME` says whether the OS draws the frame and its rounded corners, and `HAS_SYSTEM_BUTTONS` whether it puts its own buttons on the title bar.
  - **Windows** (`windows/panel_window.zig`): the client list, History and Intel panels are borderless layered overlays presented through `UpdateLayeredWindowIndirect`. `initNative` makes the Map Panel a normal window painted on `WM_PAINT`, whose caption's room goes to its client area (`calcClientArea`).
  - **Map Panel's title bar:** `panels/title_bar.zig` draws it in the client area to match the configuration window's. Its buttons take `WindowEvent`s (`handleEvent`) and act through `PanelWindow`'s `minimize`, `toggleMaximized` and `requestClose`. On Windows, `map_panel/windows/title_bar_frame.zig` hit-tests it, and `move_loop.zig` snaps the move loop. On macOS the bar has no buttons of its own: the window keeps the system's close, minimize and zoom buttons, and the mark and title line up beside them (`systemButtons`).
  - **X11** (`x11/panel_window.zig`): a panel is an override-redirect ARGB window. The Map Panel is a managed one without the window manager's frame (Motif hints), which takes the keyboard and closes through `WM_DELETE_WINDOW`. Its edges hand resizes to the window manager (`_NET_WM_MOVERESIZE`), and the title bar asks the map to drag it itself (`starts_drag`), so it snaps as the other panels do.
  - **X11 events:** a registry maps each window to its owner. The main loop hands X events to `handleXEvent`, which also turns key presses into `key_press` and `text_input`, and panel timers, which run on the `EventLoop` under IDs above App's, to `handleTimer`. A resize counts as ended once the size has settled (`move_ended`).
- `panels/panels.zig` (`Panels`): the History, Intel and Map panels together, as `App` keeps them. It starts, syncs, updates and toggles them, says which are shown for the tray's tick marks and which windows are theirs, and works out the `Presence` their auto-hide reads. Toggling an attached Intel Panel shows the map too.
- `panels/panel_host.zig`: the panels' only way to reach `App`.
  - `Context` (allocator, store, auto colours, instance), from `App.panelContext`, is what a panel builds its window from.
  - `Host` (App's `PANEL_HOST`) gives the current `ThumbnailSet`, roster and cycle exclusions, and runs a `Request` such as activating a client, showing a system on the map, suspending hotkeys or opening a settings page.
- `panels/list_view.zig` + `list_look.zig` (pure, tested): the client list in `client_list` and `thumbnails_and_list` modes, drawn from the roster. `list_look` holds the sizes, colours, stat text and row order (Tracked, Alphabetical, Configured, grouped by system), and is shared with the dialog preview and the History Panel.
- Shared by the panels in `panels/`:
  - `panel_chrome.zig`: draws the fonts, header, frame and text that the Client List and the History, Intel and Map panels share, so they can't drift apart. Text goes through its `Writer`, a `platform/text.zig` pen with a selected font; `drawSpaced` tracks the map's legend headings.
  - `panel_look.zig` (pure, tested): what the panels share: how ages read, when the panels show, and `hashSettings`, which hashes a whole settings section into a render signature so no setting is left out.
  - `panel_lifecycle.zig`: creates and destroys those panels' windows from their `show` setting.
  - `panel_header.zig` (pure, tested) + `header_panel.zig`: the header (chevron, title, buttons) and window procedure the Client List, History and Intel panels share: header drag (the panel moves itself with the pointer captured, `drag.PointerDrag`, rather than through Windows' move loop), double-click to collapse (`double_click.zig`, shared with the map's title bar), snapping, saving where they landed; it hands each panel's `handleEvent` the `WindowEvent`s its header leaves.
  - `panel_menu.zig` + `panel_menu_look.zig` (pure, tested): the `⋯` menu, a borderless topmost window of its own, shared by those three panels.
  - `panel_place.zig`: shows a panel whose place is off every monitor on the nearest one, without changing what's saved.
  - `panel_section.zig`: their shared settings (keep on top, lock, opacity, folding, position), changed through `ProfileStore.updateSection`.
  - `history_look.zig` (pure, tested): the history rows' sizes, category chips, text, and which repeated entries merge into one row. Shared with the dialog's preview.
  - `history_rows.zig`: draws those rows, for `HistoryPanel`, `IntelPanel` (`panels/intel_panel.zig`) and the Map Panel's Intel card.
  - `intel_look.zig` (pure, tested): the detached Intel Panel's range filter, distance pills, faded old reports and row sizes.
  - `history_window.zig`: `HistoryWindow(Content)`, the window the History and Intel panels share (setup, header, menu, render); each panel's `Content` adds its own rows' state, drawing and clicks.
  - `popup_menu.zig` + `popup_look.zig`: a menu with two levels of submenu, plus tooltip placement; used by the Map Panel. It's drawn inside the panel because `TrackPopupMenu` needs the foreground, which panels never take.
  - `segmented.zig` (pure, tested): the segmented control shared by the Map Panel's metric bar, the Intel Panel's range filter and the `⋯` menu.
  - `glyphs.zig` (pure, tested): the one icon set, built at compile time from strokes on a 16-unit grid with a 1.5 px line, so no image files ship. `dialog/knots/glyphs.zig` lays them out for the dialog.

## Map Panel

`panels/map_panel.zig` (`MapPanel`) is owned by `App`'s `Panels`, so it survives `ThumbnailSet` rebuilds. It holds the feeds and their latest results (stats snapshot, logo colours, zKillboard kills, Eve Stars state), the window's lifecycle, and when it redraws. Its window class is per OS: `map_panel/windows.zig` has its own window procedure for Windows' frame, title bar and move loop; `map_panel/x11.zig` goes through `PanelClass`. Intel pins it only reads, from `App`'s `Intel`.

### Panel UI and state (`panels/map/`)

| File | Role |
|---|---|
| `window.zig` | `MapPanelWindow`: the window, the regions it shows and saves, client marks, render signature, and layout, label and overview caches. |
| `input.zig` | Mouse and keyboard to `MapState` changes, menu actions and search. Hands back a redraw `Response`; doesn't import `map_panel.zig`. |
| `state.zig` | *(pure, tested)* `MapState`: what the map shows and what's under the cursor, hit testing included. |
| `scene.zig` | `Scene`: what `MapPanel` hands each render besides the settings, and which of its layers (storms, incursions, sov timers, wormholes, Ansiblex) the settings let through. |
| `paint.zig` | Draws a frame from `MapState` without changing it, handing back the row and popup boxes the next hit test needs. Draws the map, overview, names and chrome itself, and hands the rest to the files below in a fixed order, as later layers paint over earlier ones. |
| `cards.zig` | Draws the cards: Intel and zKillboard, Thera and Turnur, sov timers, pinned systems and the planned route. |
| `legend_card.zig` | Draws and measures the legend card, one section per legend. |
| `tooltips.zig` | Draws the tooltips and the Eve Stars notice. |
| `popups.zig` | Draws the popup: a system's or region's menu, the Layers checklist, or the search's results. |
| `label_sprites.zig` | `LabelSprites`: each system name and its halo drawn once through the platform pen, kept as coverage and blended into every frame after, which is far cheaper than five text calls a name. |
| `menu.zig` | *(pure, tested)* The right-click menus on a system and a region, and the Layers checklist. |
| `search.zig` | *(pure, tested)* The search's query, cursor, selection and results. |
| `marks.zig` | *(pure, tested)* The clients on the map. |
| `look.zig` | *(pure, tested)* Sizes, colours, footer buttons, the panel's own markers (heat, kills, timers, portals, bridges), its `Areas`, and its cards' layout and scrolling. |
| `coloring.zig` | *(pure, tested)* How markers and gates take their colour from the metric shown. |
| `metric_segments.zig` | *(pure, tested)* Which metrics each metric bar segment shows, and the value a metric reads from a system. |
| `ownership.zig` | *(pure, tested)* Who holds the shown systems and regions, ranked, and each holder's colour. |
| `text.zig` | *(pure, tested)* Tooltips, legends, titles and labels. |
| `wormhole_list.zig` | *(pure, tested)* The Thera and Turnur card's list, one hub a tab, sorted by region. |
| `pinned_list.zig` | *(pure, tested)* The Pinned card's list, from the profile's pinned system IDs, in the order pinned. |
| `timer_list.zig` | *(pure, tested)* The sov timer card's list, soonest first. |
| `destinations.zig` | The panel's Eve Stars route state: which characters can be sent a destination, the account's Ansiblex gates and saved avoid list, the planned route, a spread over a constellation (one send per system, one after another), and how each call turned out. That avoid list is the only one; profiles don't keep one. |
| `traffic.zig` | Owns the Eve Stars activity feed for the panel: keeps the latest kill and jump totals for each span, and fills in the NPC delta's missing hour (see **NPC delta** under [Map data and feeds](#map-data-and-feeds-map)). |

### Map data and feeds (`map/`)

Every file here except the `*_feed.zig` ones does no I/O and is tested; the feeds make the network calls, on background threads.

| File(s) | Role |
|---|---|
| `universe.zig` | Reads the embedded map, `universe.bin`: every system, gate and region. `tools/build_universe.py` rebuilds it from CCP's static data after a game update changes the map. |
| `system_names.zig` | Systems' Chinese, Japanese, Korean and other translated names mapped to English, from the embedded `system_names.bin`, which `build_universe.py` also writes. |
| `layout.zig` | Where everything is drawn. Systems sit at their positions on CCP's flattened map, with up to four regions side by side, and optionally the systems a few jumps past them, or past gates the user peers through, each connected piece set just outside the gates leading in; gates between regions curve around systems in the way. Also places exits and portals (short stubs leading to Thera, Turnur or an Ansiblex gate's far end), applies zoom and pan, and places labels. |
| `overview.zig` | New Eden as bubbles, for picking a region. |
| `markers.zig` | The marks both the Map Panel and the thumbnails' connection map draw, so they look the same: system markers, rings, gate colours, exits and intel halos. |
| `security.zig` | A system's security as the game shows it, colour and text, for the map, client list, dialog preview and thumbnails. |
| `search.zig` | Names in the embedded map. |
| `jump_range.zig` | Ship jump ranges and the systems in reach, by the embedded map's true 3D positions. |
| `stats.zig` + `stats_feed.zig` | The `Snapshot` of per-system figures: ESI's kills, jumps and sovereignty, and the NPC delta (see below). Also gathers incursions (`incursions.zig`), sov campaigns (`campaigns.zig`), faction warfare (`faction_warfare.zig`), and EVE-Scout's storms (`storms.zig`) and wormholes (`wormholes.zig`). |
| `campaigns_feed.zig` | A running sov timer's scores, refreshed every 10 s between snapshots. |
| `zkill.zig` + `zkill_feed.zig` | zKillboard's live kills, and the names of their ships and victims. |
| `holder_colors.zig` | Sovereignty colours: fixed for NPC factions, picked from logos for alliances. |
| `connections.zig` | The systems a few gates out from a client's system, and the intel pinned on them, for the thumbnails' connection map. |
| `nearest.zig` | Which positions are nearest a system by gate jumps, ties kept. Used by the chatlog worker's intel routing and the Intel Panel's "N jumps from X", each with its own range and filter. |
| `intel.zig` | `Intel` on `App`: intel's one owner, holding the pins (`intel_pins.zig`) and the report history. Read by the Map Panel, Intel Panel, `Notifier` and the thumbnails' connection map. |
| `evestars.zig` + `evestars_feed.zig` | The Eve Stars route API: sends, route plans, the Ansiblex list and the saved avoid list. |
| `constellation_split.zig` | Which system of a sov timer's constellation each character is sent to, for Spread Over Constellation. |
| `activity.zig` + `activity_feed.zig` | Eve Stars' per-system kills and jumps, totalled over the span picked in the panel (ESI only gives the last hour), and its NPC kills for the last two single hours. |
| `system_links.zig` | A system's Dotlan, zKillboard and Eve Stars pages. |

- **NPC delta:** each system's NPC kills in the last hour minus the hour before. ESI only reports the last hour, so the first snapshot after startup has nothing to compare against; the delta normally appears once a later snapshot reaches a new hour. To show it sooner, `activity_feed.zig` asks Eve Stars for the last two hours every 2 min while the delta is missing. `traffic.zig` applies Eve Stars' earlier hour only if its last hour matches the snapshot's NPC kills in every system, which shows both describe the same hour.
- **zKillboard runs:** each run reads up to 50 R2Z2 files from where the last stopped, then looks up the names of new ships and victims through ESI. The next run starts at once while it's still catching up, otherwise after 10 s; a 429 block waits an hour.

### Drawing and input

- Hover, panning and the mouse wheel redraw straight from their own messages, since waiting for the tick could mean a second's lag when idle. Redraws are capped at the screen's refresh rate; when a mouse move is skipped by that cap, a short timer draws its final position.
- `PanelWindow.present` paints immediately instead of invalidating, because Windows holds back `WM_PAINT` while the mouse keeps moving.
- A pan or zoom only recomputes positions. The systems and gates themselves are gathered again only when the shown regions change.
- System names come from `LabelSprites`, so a frame blends them rather than drawing text; region names and client tags are drawn through the panel's `Writer`.
- Labels are placed after a render has measured the cards and legends drawn over the map, so names avoid them. They're placed again only when the set of systems with sov timers changes.
- A new intel pin or kill, or a system picked from the search, plays a ripple animation on its own fast timer, which stops once no ripple is playing.
- The render signature decides whether a frame needs drawing. While sov timers or kills show, it includes the current minute, so countdowns, kill ages and fading kill marks keep updating.
- A system with a sov timer gets a two-line name with the countdown under it, sized for the widest countdown so it never moves.
- The right-click menu and search results are drawn inside the panel. A click anywhere on the map activates the window, as other windows do.
- The search takes the keyboard, unbinding the hotkeys while it's open.

## Input and control

### Hotkeys and focus

- **Low-level hooks (Windows):** hotkeys use `WH_KEYBOARD_LL` and `WH_MOUSE_LL` hooks on their own thread rather than `RegisterHotKey`. That lets bare modifiers and mouse buttons be bound, and means a busy main thread can neither delay input nor get the hooks removed by Windows. A matched press is posted to main as a `hotkey` event.
  - `hotkeys/hooks.zig` is the hotkeys' facade, picking `windows.zig` or `x11.zig`.
  - **Windows:** `hotkeys/windows/keyboard_hook.zig` and `mouse_hook.zig` are the hooks, and `hook_bindings.zig` holds the bindings they share. `windows.zig` routes each binding to the right hook.
  - **X11:** `x11.zig` grabs keys and mouse buttons on the main thread's connection. A bare modifier is grabbed by both its keys, and its grab ends at its press, so the keys typed while it's held still reach the focused window. A grabbed key counts as held until the X server's keymap shows it up, checked every 10 ms while one is, as XWayland sends its release to the window its press focused.
  - **X11 focus filter:** a grab takes its key from every app, so while focus is outside EVE every grab but suspend's is let go (`hooks.FocusSync`). It's synced at each foreground change as well as per tick.
  - `press_rules.zig` (pure, tested) decides whether a press matches, passes through or is swallowed.
  - Whether a press is swallowed is decided once, on its first key-down, and its repeats and key-up follow that decision. So a client never sees a key-up whose key-down it didn't see, which is what lets Ctrl stay held in the game while cycling clients.
  - Re-registering and reloads hold the hooks installed (`hooks.hold`), since removing one forgets which keys are held.
  - With `require_eve_focus`, a bound key pressed outside a tracked EVE window passes through untouched.
  - With NumLock on, Windows sends Shift+Numpad as a fake Shift release then a navigation key; the hook and the dialog's recorder read it back as Shift+Numpad.
- **ID bands** (`hotkeys/bindings.zig`): 1000 per kind (cycle group 0, global action 1000, per-character 2000, profile switch 3000, assign group 4000, app 5000, URL 6000, close group 7000, minimize group 8000). `GLOBAL_BINDINGS` maps global actions to config fields and protocol actions.
- `hotkeys/manager.zig` (`HotkeyManager`): registration, the press gate (repeats, suspend, the dialog recording a key, EVE focus), suspend and the dialog-recording pause, and the per-character hotkeys' cursors. Bindings come from `store.saved`, other settings from `store.live`.
- `hotkeys/plan.zig` (pure, tested):
  - `Plan`: which hotkeys a profile binds, in registration order (globals first). The registered `Plan` owns its actions' index slices until `unregisterAll`.
  - `pressVerdict`: whether a press runs.
  - `conflicts`: combos bound more than once, where only the first to register would get the key. Several characters, or several groups' forward or backward keys, may share one combo on purpose: the press then cycles through them, so that isn't a conflict. The dialog refuses to save with conflicts, and registration logs a warning.
- `hotkeys/commands.zig` (`Commands`): `run`, the one switch on `HotkeyAction`, and `runGlobal` / `runGroup` / `runGroupAt` for the tray and protocol links.
- `hotkeys/cycling.zig`: picks the client each cycle hotkey activates, with the decisions in `cycle_order.zig` (pure, tested). Each cycle's current position lives in `App.cycle`, reset whenever the hotkey manager is recreated.
- `control/focus.zig` (`focus.Tracker`): follows the foreground through `platform/foreground_watch.zig` (an `EVENT_SYSTEM_FOREGROUND` hook on Windows, `_NET_ACTIVE_WINDOW` on X11). Sets `Roster.active`; informs the thumbnail set, auto-minimize and cycling; and auto-hides thumbnails after focus leaves EVE.
  - A new client often takes focus before a scan has added it to the roster. If the window matches the client filters (`scout.matchesFilters`), it still counts as EVE, so thumbnails don't hide, and the tick records its focus once the roster has it.

### Activation and window actions

- `control/activation.zig` (`activate`): where every click, cycle and protocol switch ends. It brings the client to the foreground and restores it if minimized. It then handles the focus change at once rather than waiting for the foreground hook, which can be late: the active border, auto-minimize's record and the cycle positions. Finally it dismisses notifications set to clear on a click, and redraws up to 4 changed thumbnails straight away.
- `platform/windows/focus_grant.zig`: Windows only lets `SetForegroundWindow` succeed for a process that just received input.
  - A key caught by the low-level hook doesn't count as input to the app. So it registers a real `RegisterHotKey` on a combo no one can press, and triggers it with `keybd_event`. Receiving that `WM_HOTKEY` gives the app the right to set the foreground window.
  - It's triggered on every switch, but only retries the switch when the direct call failed, since a busy client acts on a second request late.
  - With `block_focus_stealing`, a switch to an EVE client then takes Windows' foreground lock. Windows lifts it on a click or an Alt press, and `control/focus.zig` lifts it when focus leaves EVE. The app's own windows come forward through its `setForegroundWindow`, which unlocks first.
- `platform/windows/topmost.zig`: thumbnails and panels go to the top of the topmost band whenever they raise or show themselves, so each such site then calls `restoreCeiling`, which lifts the settings window back over them while it's open with Always on Top. Thumbnails and panels raising themselves call `restoreFront` instead, which first lifts the Map Panel back over them while it's on top with Above Thumbnails and Panels; a panel's menu and the drag ghosts raise themselves over it.
- `platform/x11/ceiling.zig`: X11's ceiling. KWin on Wayland draws override-redirect windows above every managed one, whatever X's stacking order says, so while the settings window is open with Always on Top the root reports windows moving, and before each wait the main loop cuts the settings window's rectangle out of each thumbnail's, panel's and menu's shape (`cut_out.zig` *(pure)*); the tray menu stays over it.
- `control/auto_minimize.zig`: minimizes idle clients from each roster client's minimized state, idle time and minimize exclusion; decisions in `minimize_rules.zig` (pure, tested), whose cheap rules run first, so a client's monitor is looked up only when it could be minimized. A minimize is asynchronous, so a client still getting to one isn't asked again for a second.
- `performance/`: CPU Priority.
  - `cpu_priority.zig` (`CpuPriority`, in `App.persistent`) keeps each client process open through `platform/process_priority.zig` and sets its CPU priority and efficiency mode; it does nothing where `process_priority.IS_SUPPORTED` is false (Linux), and the Performance tab hides the section. `plan.zig` (pure, tested) picks each client's speed from its role: focused, background, or excluded.
  - `focus.beforeActivate` (from `activation.activate`) and `focus.onClientFocused` speed a client up before it comes forward. The tick slows background clients only `plan.SETTLE_MS` after focus last moved, so cycling never waits on it.
  - Everything goes back to Windows' default when the options are turned off or the app exits.
- `clients/`: the EVE windows themselves: `Scout`, the roster, cycle exclusions and check marks (`exclusions.zig`) and auto colours. It also holds the actions on them:
  - `actions.zig`: minimize, close and move, and start new clients minimized (`minimizeJoined`).
  - `animation.zig`: the profile's Animation Style as the `Transition` a `WindowId` minimizes and restores with. On Windows an `.instant` one sets `DWMWA_TRANSITIONS_FORCEDISABLED` on the client and leaves it, as the client acts on the call later; `restoreAll` clears it at exit.
  - `auto_move.zig` (`Verifier`): moving clients to their saved positions as they join or log in, and all at once on startup, a profile switch or a change of monitor setup, each when its setting asks; then correcting a client EVE moves or resizes while it loads.
  - `taskbar.zig`: marking clients fullscreen so Explorer puts the taskbar behind the active one, and blocking peeks at them, which Windows draws over the topmost thumbnails, through `platform/taskbar_list.zig`; nothing where `taskbar_list.IS_SUPPORTED` is false (Linux). App re-marks every client after a setting changes or Explorer restarts, and unmarks them at exit.
  - Imports nothing from `thumbnail/`, `hotkeys/`, `drag/` or `control/`.

```text
Hotkey press → character switch:

hotkey event ─> App.handleEvent ─> HotkeyManager.handleHotkeyPress ─> Commands.run
  ─> cycling.* ─> Scout.windowByName ─> Outcome.activate
  ─> App.runHotkeyOutcome ─> activation.activate ─> WindowId.activate ─> focus_grant.forceSetForegroundWindow
```

### Drag and protocol links

- `control/thumbnail_input.zig`: the thumbnails' `thumbnail_windows.Handler`, passed into `thumbnail/` by `App`, which hands the thumbnail and its text overlay's shared `WindowEvent`s to one `handle`, and the client list's row input (`list_view.RowInput`).
  - Left click activates, and Shift+click toggles the cycle exclusion (`hotkeys/membership.zig`).
  - With `check_mark.enable_ctrl_click_check`, Ctrl+click toggles a check mark (`membership.toggleCheckMark`), a marker only the overlay draws. Otherwise it activates.
  - Right drag moves the thumbnail (`drag/thumbnail.zig`; Ctrl moves all).
- `drag/`:
  - `snapping.zig`: snapping to screen edges, other thumbnails, panels and saved positions, with the math in `snap_math.zig` (pure).
  - `ghost_groups.zig` (pure): the saved positions shown as ghosts, stacked ones merged.
  - `overlays.zig` (`DragOverlays`): draws the ghost outlines and the drag hint, each into its own `platform/overlay_window.zig` `OverlayWindow`.
- `panels/drag.zig`: dragging the client list and the History, Intel and Map panels by their header strip (the Map Panel by its title bar). The header panels move themselves while the pointer is captured (`PointerDrag`); Windows' move loop moves the Map Panel, a normal window, and the app snaps it (`map_panel/windows/move_loop.zig`'s `PanelDrag`). `PanelWindow` tags each panel's window with a property so drags can find panels to snap to.
- `protocol/`:
  - `url.zig` (pure, tested): parses `evemajpreview://` URLs into a `Command`.
  - `platform/windows/single_instance.zig`: sends the URL to the running instance over `WM_COPYDATA`, giving up after 5 s on a hung one. The timer window lets the message through UIPI, so an elevated instance still receives it.
  - `run.zig`: runs the command through the same code as its hotkey or tray item (group actions via `Commands.runGroup`). It refuses one that closes clients or the app (`Command.closeAction`) unless `protocol_links` allows that action (`allow_close_all`, `allow_close_active`, `allow_close_group`, `allow_exit_app`). So a web page can't close your clients.
  - `platform/protocol_handler.zig` registers the handler while `auto_register_protocol` is on, again whenever the exe path changes, and removes it while off if it points at this executable: a URL class under `HKCU\Software\Classes` on Windows; on Linux a hidden desktop entry for `x-scheme-handler/evemajpreview`, made the default with xdg-mime unless `mimeapps.list` already names it.

## Log monitoring and trackers

`chatlog.zig` (`chatlog.Monitor`) finds and follows the logs and owns the queues; `chatlog/interpret.zig` works out what each line means. Worker loop: `processCommands` → `pollLogFiles` → `rescanForNewLogs` → wait `poll_interval_ms` on a `std.Io.Event` the main thread sets to hand it a command.

- **Main side:** the two threads talk only through the queues in `chatlog/queue.zig`. `update()` queues add, remove and resolve-ID commands; `drain()` returns `Findings`, which `chatlog/delivery.zig`'s `deliver` routes to `Roster`, `Intel`, `Notifier` and `Scout`, which App passes in as `Targets`. The monitor never touches them.
- **Finding and reading logs:**
  - `chatlog/discovery.zig` (`LogFinder`): finds a character's newest chatlog and gamelog, and its other chat channels' logs, among possibly tens of thousands of files.
    - By cached ID it matches file names (`*_<id>.txt`); without one it reads the listener in the headers of the newest 64 files. Which files win is `log_choice.zig`'s (pure, tested).
    - It lists folders through `platform/matching_files.zig`: Windows filters by the pattern itself; Linux lists the folder and matches it with `util/glob.zig`.
    - It notices new logs through `platform/folder_watch.zig`: a change notification on Windows; inotify on Linux, which also watches the parent folder, as a folder holding an open log reports no deletion of its own.
  - `chatlog/log_folders.zig`: off Windows, where EVE's Wine prefix is a guess until a client runs, points a log folder that doesn't exist at a running client's. It returns a settings draft, which App adopts through a restart once the configuration window is closed.
  - `chatlog/character_ids.zig` (`CharacterIds`): each character's EVE ID, learned from log file names and cached in `data/character_ids.json` so later lookups skip reading headers.
  - `chatlog/tail.zig` (`LogFile`): keeps the handle open, reads appended bytes, backs off when idle. `tail_math.zig` (pure, tested) paces the polls, tells an append from a rewrite, and lays out the backward scan for the current system.
  - `chatlog/utf16.zig`, `lines.zig` (pure): decoding and parsing of system changes, jumps, undocks, file names and headers.
  - `chatlog/log_strings.zig` (generated) and `log_template.zig` (pure): EVE's log wording in all eight client languages, from the game's localization tables. `tools/build_log_strings.py` regenerates it from a local EVE install. Alert, mining and miss lines get patterns for the seven non-English languages only, tried after the English rules.
- **Interpreting (worker thread):**
  - `chatlog/interpret.zig` (`Interpreter`, worker only): each line to system changes, chat alerts, intel sightings, game events and tracker entries. It holds the alert rules, weapon filter, trackers and where each client is; the monitor sets them while the worker is stopped.
  - `chatlog/alert_rules.zig` (pure, tested): which chat lines raise an alert, plus duplicate suppression and cooldowns.
  - `chatlog/routing.zig` (pure, tested): which client an alert goes to (the nearest clients, else the character whose log it came from, else an unmuted stand-in), and which system reports count. A repeated undock or Local report is dropped but a jump never is, and only gate jumps raise a notification.
  - `notifications/gamelog_events.zig` (`classify`, pure): line → `Notification`. Lines are stripped of markup first, which turns a translated name into the English hint the game marks it with.
  - `activity/lines.zig` (pure): combat, mining and bounty parsers, feeding `activity/tracker.zig`'s sliding-window rates. When a combat line's words aren't English, the colour of its amount says whether damage was taken or dealt. In every language that colour also marks energy lost to a neut or nosferatu, and the ticker and ship after an attacker's name mark a player. Mining is valued from `activity/ores.zig`'s volumes and price snapshot (pure).
  - `activity/lasers.zig` (pure, tested): learns the laser cycle from yield timing, then how many lasers are mining and fitted, for Laser Idle and the laser circles. It forgets them after 5 idle minutes, and the worker resets it on undock or a system change. Each mining tracker window holds one.
  - `activity/laser_glyphs.zig` (pure, tested): draws those circles, filled while a laser cycles and a ring while idle. They're sized to the text's font, so they look alike in every font. The thumbnails, the Client List and the dialog's previews share it.
  - `session_starts` backdates a character's login (Session Timer) via `Scout.backdateLogin`; the roster mirrors it on its next sync.
- **Main-thread samplers (`activity/`):**
  - `runtime.zig` (`Trackers`): matches trackers to the config while the worker is stopped, keeping history for those that stay enabled.
  - `resources.zig` samples CPU, RAM and VRAM per client process through `platform/process_usage.zig`; `ping.zig` finds each client's game server through `platform/tcp_connections.zig` and pings it with `platform/icmp_echo.zig`'s echoes, polled each tick. Both follow `store.live`, so they preview before Save, and write onto the roster client's `stats` (`activity/stats.zig`) through `Roster.updateStats`.
  - `stat_text.zig` (pure): how a rate reads wherever it's shown, e.g. `IN: 412` or `M: 1,284 m3/hr`.
  - `ore_prices.zig` (`Fetcher`) fetches Jita prices through `esi_prices.zig` on a one-shot thread. It runs for Fetch Prices, or when `ores.zig`'s `PriceCheck` (pure, tested) finds the saved ones older than `ore_price_refresh` allows; that check runs hourly, and only with no EVE client open.

## EVE's settings files (`eve_settings/`)

Copy EVE Settings, and what it needs to know about the files EVE keeps in its `settings_*` profile folders: those named `core_char_` and a character ID hold its window layout, and those named `core_user_` and an account ID the overview its characters share.

- `marshal.zig` *(pure, tested)*: reads such a file, a value in the binary format of EVE's Python, into a `Value` and writes it back, without the table of shared objects EVE adds and doesn't need. Nesting, values and sizes are limited, so a damaged file is an error. `marshal_strings.zig` holds the names the format writes as one byte.
- `layout.zig` *(pure, tested)*: which sections and settings are the window layout and which the overview; `copy` takes those from one file into another and leaves the rest alone. `fingerprint` hashes them without the times EVE saves beside them, since a file changes each time its client closes.
- `settings_file.zig`: whose a file is (`Owner`), reading it, and whether a running client may write it.
- `settings_profiles.zig`: finds EVE's settings profiles. `dated_backup.zig` names and makes the backups beside their files, those of automatic copies marked so.
- `running_clients.zig`: every EVE client running, with or without a window, and which files it may write. EVE holds its settings in memory and writes them as it closes, so a changed file would be lost.
  - A client's account comes from the launcher's `/LauncherData=` argument; nothing else in its arguments, the login token included, is looked at, and the buffer is wiped after.
  - A client whose account can't be read may write any file, and a character whose account isn't known may be on any client.
- `character_accounts.zig`: which account each character is on, as the settings files don't say. On full-scan ticks it pairs a new client's account with the character it's logged in as, and saves what's new.
- `character_names.zig`: asks ESI for the names of characters known only by ID, when the user presses Look Up Names, and adds them to `CharacterIds`.

**Copy rules** (`copyRules` in the profile, `config/copy_rules.zig`) say who gets whose files:

- `layout_copier.zig` (`LayoutCopier`, in `App.persistent`): on the main thread, looks up the saved rules' names as IDs and starts one pass at a time.
  - A check runs at startup, right after a Save, a profile switch or a change of monitor setup, every minute, and every 5 seconds for a minute after a client's window closes, as its process saves its settings and exits some seconds later. Without an enabled rule that has a source, none runs.
  - Copy Now and Restore wait for the pass going, and run on the next tick.
- `copy_pass.zig`: one pass, on a thread of its own, from the profiles on disk to a `Report` of how each rule stands, which the EVE Settings tab shows. It copies what's due to every file that's free, and leaves the rest due.
- `copy_plan.zig` *(pure, tested)*: which files each rule covers. The first rule in the list to cover a file has it, a source's own files are nobody's target, and an account shared with a character left out isn't copied to.
- `copy_source.zig`: the source's side, apart from the copying. A file whose size and time are as they were isn't read again; a changed one is read only once its client can't be writing it. So while the source plays, its last whole save can still go to a character whose client closes.
- `copy_memory.zig`: the fingerprint each file was last given. A copy is due when the source's differs, so a character changed by hand, or restored, is left alone until the source changes. It's saved in `data/copied_settings.json`, so a restart copies nothing again.
- `setup_layouts.zig`: a source's window layout per monitor setup, with `keeps_layout_per_setup`. Before a rule's windows are copied, `Pass.followSetup` does what `decide` (pure, tested) says, and the copying then spreads it like any change of the source.
  - A changed layout is kept for the setup the last one was made on, as a client that ran there may close after the switch; on a setup with none kept yet, it's that setup's first.
  - On another setup, its kept layout goes into the source's file, or with none kept, the one there counts as the setup's from then on. Both wait until no client may write the file.
  - `copy_plan.zig` leaves out a source that an earlier rule copies to.
- `game_window.zig` (`GameWindow`, in `App.persistent`): not a copy rule, but the other thing written to EVE's files by itself: the monitor and UI scale the setup in use has (`MonitorSetup.game_monitor`), in every settings profile's `core_public__.yaml`. It checks when the monitors or the setting change, every minute, and every 5 seconds for a minute after a client's window closes, as a client writes its own window back as it exits. The file is backed up before the first change. Only where `monitor_id.LISTS_IN_EVE_ORDER`, as EVE knows a monitor by its index. `shared_settings.zig` *(pure, tested)* changes the lines, and `layout/game_monitors.zig` lists the monitors as EVE numbers them.
- `layout_copy.zig`: writes one part into one file, after backing it up, and restores and lists the backups. A pass's backups share one time, so they're restored together. The newest 20 automatic ones in each EVE settings profile are kept; the user's stay until deleted.

## Notifications

- `notifications/notification.zig`: types, categories, placeholders, default text. `template.zig` (pure) fills `{name}` placeholders in custom text.
- `notifications/notifier.zig` (`Notifier`): how anything raises an alert (trackers, Travel Mode, hotkeys, the dialog's Test button, `App` itself), obtained from `App.notifier()`. It holds only pointers into `App`, not into the `ThumbnailSet`, so alerts still work while thumbnails are being rebuilt or are turned off.
- `notifications/dispatch.zig`: shows a notification on a roster client if `rules.zig` (pure) allows it, and adds sound, speech, history and notified-queue entries. `stack.zig` holds a client's on-screen alerts and throttle timestamps, kept on the roster.
- `notifications/alert_effects.zig` (`AlertEffects`, kept on `NotificationCenter`): speech and sound, plus the session-only audio mute.
- The chatlog worker queues `Notification` payloads; text is rendered on the main thread.
- `notifications/center.zig` (`NotificationCenter` on `App`): what outlives a notification on its client, and so survives `ThumbnailSet` rebuilds. That's the history (`history.zig`, a ring buffer of the last 30), the queue the cycle-to-notified hotkey walks (`notified_queue.zig`), and `AlertEffects`.
- The panels sit on `App.persistent` beside what they list, as `panels` (`panels/panels.zig`, `Panels`): the History Panel (`panels/history_panel.zig`) lists `notifications`' history, and the Intel Panel (`panels/intel_panel.zig`) `intel`'s reports. So `notifications/` and `map/` import no panel code.
- `travel/`: Travel Mode's left-behind check, which alerts characters still in a system the rest of their group has moved on from. `left_behind.zig` runs it every 2 s from the tick; `stragglers.zig` (pure) works out the group's system and who's behind.

## Configuration model (`config.zig`, `config/`)

`config.zig` defines `Config` and re-exports every settings type; other modules import only it.

- One file per section (`thumbnail.zig`, `display.zig`, `panels.zig`, `intel.zig`, `behavior.zig`, `activity.zig`, `notifications.zig`, `chatlog.zig`, `characters.zig`, `hotkeys.zig`, `spaces.zig`, ...). Types holding saved settings are named for their section, reached as `config.Xxx`, and a thumbnail text's section `XxxText`, its font, background and place in a `style` generated by `TextStyle` with that text's defaults.
- What a feature does is configured in its own section (`notifications`, `intel`, `combat`, `mining`, ...), which every view reads. A view's section holds only how that view draws it (`thumbnail.alert_text`, `thumbnail.combat_text`, ...).
- **Serialization and validation:**
  - `wire.zig`: generates each section's JSON shape, and its encode, decode, free and clone functions, from the struct's fields at comptime. A section opts in with `pub const Wire = wire.Wire(Self)`. Fields save under camelCase keys (`jsonName`) and enum tags in TitleCase (`jsonTag`), so a snake_case field `font_size` saves as `fontSize`.
    - Field names pick special encodings: a `u32` named `*Color` is written as a hex string, and a `KeyList` as key codes.
    - Fields listed in `runtime_fields` aren't saved.
    - `wire_defaults` gives the default for a missing key when the field's own default can't express it, e.g. a non-empty list.
  - `readable.zig`: lenient loading. Any field, list item or map entry that doesn't fit its type is dropped, so only that one setting falls back to its default and the rest still load. Unknown keys are ignored. Only a file that isn't valid JSON fails to load: it's copied to `profiles/backup/` and defaults are used.
  - `migrate.zig` (pure, tested): upgrades older profile JSON before parsing. `legacy_dpi.zig` scales positions a DPI-unaware process saved, for old profiles and the EVE-O, EVE-X and EVE-APM importers, where `monitor_id.VIRTUALIZES_DPI` (Windows).
  - `ranges.zig`: each settings type declares a `ranges` table of min and max per field, and optionally `zero_means_default`, fields where 0 means "use the default". Every `validate()` is just `ranges_mod.clamp(Self, self)`, which also recurses into nested sections.
- **`store.zig` (`ProfileStore`):** the only writer of the running profile.
  - `live`: what the app shows, including unsaved dialog edits. Read by `ThumbnailSet` and panels.
  - `saved`: what's on disk. Read by setup-once consumers: `Scout` filters, hotkey bindings, chatlog, trackers, the tick timer.
  - Runtime changes (drags, tray toggles, group membership, pinned systems) apply to both and save immediately. `update` takes a struct literal mirroring `Config`'s nesting, e.g. `.{ .display = .{ .start_x = 10 } }`; `updateSection` takes one for a single named section. (These aren't `patch.zig` ops.)
  - `commit` (Save) clones `live` → `saved`; `discard` clones `saved` → `live`.
- **Other modules:**
  - `patch.zig`: path-addressed `set` / `insert` / `remove` / `move` ops; keyed lists (`characters`, `hotkeyGroups`, `thumbnailSpaces`, `copyRules`) are addressed by a runtime `id`, which `assignIds` gives each item from the `ProfileStore`'s `Ids` counter. Imports are applied as these ops.
  - `types.zig`: types and defaults several sections share. Enum tag names are saved in profiles, so renaming a tag breaks existing profiles.
  - `key_list.zig` (`KeyList`): a binding's key combos, alternates that all trigger the same action.
  - `field_strings.zig` (pure): which string fields still hold their default literal and which hold owned copies, so only the copies are freed.
  - `profiles.zig`: load (strict for user switches; startup falls back to the default profile), save, create (exclusive), copy, rename, backup and restore. Every name passes `validateName`.
  - `import/`: EVE-X / EVE-MultiPreview, EVE-APM (INI), EVE-O and own profiles → `Draft` → patch ops. Their parsing is unit-tested.
  - `global.zig`: `config.Global`, the settings every profile shares:
    - last profile, log level, language and the log folders (`chatlog`);
    - cross-profile hotkeys: profile switching, cycling all clients or apps, app and URL hotkeys;
    - run on startup, update checks, the protocol handler and `protocol_links`;
    - CPU Priority (`cpu_priority`), ore prices, and the Eve Stars token.

### Monitor setups

With `Global.remember_places_per_setup` on, each profile keeps its places per set of connected monitors.

- **Identity:** `config/monitor_setups.zig` (pure, tested): a setup is its monitors' names and resolutions as a set, hashed to a `SetupId`; how they're arranged doesn't matter. `Global.monitor_setups` lists those seen, with the user's names for them.
- **The one in use:** `Global.currentSetup` on the running settings gives its stable `setup` and its `name`, for anything else kept per setup, as the copy rules' window layouts are (`eve_settings/setup_layouts.zig`).
- **Places:** the profile's own fields always belong to the setup in `Config.places_setup`, so nothing that reads or writes a place knows about setups. The others' are put away beside them: `Config.setup_places` for the sections (`config/setup_places.zig`), and `setup_places` on each character and thumbnail space, which thus follow renames, reorders and removals. A new place or size on screen belongs in one of these.
- **Switching:** `config/setup_switch.zig` (pure, tested) puts one setup's places away and takes the other's out. `ProfileStore.useSetup` does so in `live` and `saved` each by itself, so unsaved edits stay with the setup they were made on, and unsaved.
- **When:** `control/monitor_setups.zig`.
  - `sync` runs at startup, on a profile switch and on a Save, before anything is placed, and waits for nothing.
  - `follow` runs on full-scan ticks. `control/setup_watch.zig` (pure, tested) has it wait until the same monitors have stayed for 2 s, and ignore moments with none. It also waits for a held mouse button. Then the panels, thumbnails and, with `auto_move_position.enabled`, clients take their places; until then, `followScreens` leaves everything alone.
  - Between the monitors changing and the switch, a drag that ends isn't saved: every place taken from the screen goes through `canSavePlaces` first.
- **The open configuration window:** it's told of a new setup (`DialogHooks.add_setup`), whose Save would otherwise drop it, and of a switch (`follow_setup_switch`), which drops what's typed but not applied and a region being drawn. A setup deleted there goes on Save, when `forgetDeleted` drops its places from every profile.

## Configuration window (`dialog/`)

Immediate-mode (`knots` on Vulkan), main thread, with a nested loop so the tick and tray keep running: on Windows knots' own message loop, which dispatches every window's messages; on Linux knots' X11 backend (a local patch, `deps/knots/PATCHES.md`), whose wait runs a turn of `main_linux.zig`'s loop through `Config.external_wait`. Each frame reads settings and writes them straight back to `store.live`; there's no form state.

- `knots/host.zig`: window lifecycle, nested loop, close prompt, saved position.
  - Every save goes through `saveChanges`, which refuses while `plan.conflicts` finds hotkey conflicts.
  - Anything that replaces documents or touches the app is posted as a `knots_command` event and runs between frames.
- `platform/dialog_window.zig` (`DialogWindow`): the OS's side of the window. It routes input to the host first: the close, move end, focus loss and timers as `WindowEvent`s, and a hotkey field's recording as `key_capture.CaptureInput`s, which keep the key details recording needs (Windows' fake Shift before Shift+Numpad).
  - On Windows it subclasses knots' window.
  - On X11 it's knots' `Config.event_filter`, and the window's timers run on the main loop. Its place is saved as it closes, as X11 says nothing when a move ends.
  - A window that can't start says why through `showStartError`: a message box on Windows, and on X11 a desktop notification naming the distribution's Vulkan packages for knots' error.
- State has three owners, and no dialog file keeps globals but `g_host`:
  - `Host` (`host.zig`), for the app's run: the session, the picker and portrait threads' results, the region overlay, and `Kept`. `g_host` is static rather than allocated, since a picked path or a portrait can arrive after the window has closed.
  - `Kept` (`window.zig`): what the window remembers from one opening to the next, such as the open tab and each roster's selection.
  - `Window` (`window.zig`): everything a window's frames share, built in place as it opens and freed as it closes, so nothing carries over. Its parts point at one another (`Bind` at `Widgets`, `Widgets` at `Search`).
  - Tab-level code takes `window: *Window`; `widgets`, `bind`, `session`, `hotkey`, `search` and `status` take only their own struct. `frame` finds its `Window` with `@fieldParentPtr` from knots' `App`, held in `Running` beside it.
- `knots/session.zig`: edits `store.live` and a draft copy of `config.Global`.
  - Every change goes through `Ref.set` (or a list's `append` / `remove` / `move`), which copies strings, clamps values to their ranges, and asks `App` to restyle through `session.run`.
  - A replaced string is freed one frame later, since the current frame may still be drawing it.
  - The session is dirty when the profile differs from what's saved, or when a Save that included global changes failed.
  - `save()` hands `App` the dirty flag and the global draft. `App` adopts a copy, so if the save fails, the draft still holds what the user typed.
- `knots/form.zig`: lays out the title bar, sidebar, open tab, footer and prompts. The sidebar groups the tabs under App, Clients, Display, Input and Alerts, with the Simple | Standard switch (`simple_mode`) and the profile button at its foot; the window opens on App's Overview tab each time. Simple Mode offers only the tabs `Tab.isSimple` names, which trim themselves to their basics; a panel's settings link switches it to Standard. At runtime `restart` copies `Global.simple_mode` into the running profile's unsaved `Config.is_simple_mode` (`ProfileStore.setSimpleMode`), and each feature Simple Mode hides asks one of `Config`'s `allows…` methods (`Global.readsGameLogs` and `cpuPriorityInEffect` for global ones), so its settings stay saved for Standard; tools/checks/style_check.py keeps the flag's other reads to the tray. Under a scrolling tab it lists that tab's sections from the frame before, which `widgets.listSections` records, to jump to; `knots/tab.zig` declares the tabs and categories, which the settings search indexes by too.
- `knots/tabs/` has one file per tab, plus sections kept in their own files: `panel_settings.zig`, `window_filters.zig`, `chatlog.zig`, `client_list.zig` (drawn on the Appearance tab), and `copy_state.zig` and `settings_backups.zig` (on the EVE Settings tab, `copy_rules.zig`). `pills.zig` draws the hotkey groups that spaces and copy rules hold. `widgets.openSharedSection` tags a section whose settings every profile shares.
- `knots/widgets.zig`, `bind.zig`, `style.zig`: layout pieces, setting-bound controls, and styles built on `palette.zig`.
- `knots/roster.zig`: a list tab's rows, each clicked to select what the details beside it show. `selection.zig` (pure, tested): which item that is, kept as the list shrinks or reorders.
- `tabs/panel_preview.zig`: the panel previews' stage, frame, header and clickable parts.
- Window chrome and prompts in `knots/`:
  - `header.zig`: the window's own title bar, since knots draws it frameless. It holds the brand it's dragged by, and minimize, maximize and close.
  - `profile_menu.zig`: the profile button, the menu it opens upward, and the prompts the menu opens.
  - `profiles.zig`: runs the profile and backup actions (switch, create, copy, rename, delete, reset, back up, restore) between frames, since each can replace the documents.
  - `import_dialog.zig`: the Import Settings dialog.
  - `update_notice.zig`: the Update Available prompt.
  - `whats_new.zig`: the changelog sections an update brought (`docs/CHANGELOG.md`, built in), shown the first time the window opens after it.
  - `setup.zig`: the guided setup the Overview opens. It edits a draft of its own and writes it to the settings only on Finish.
  - `status.zig`: the footer's status line.
- `knots/hotkey.zig`: the recording field; pauses live hotkeys while recording, cancelling it if the window loses focus, draws its key caps compact when full size would overrun `widgets.controlsRoom`, and marks conflicting combos with their holders' names from `labels.zig`.
- `tools/`:
  - `region_select.zig`: a full-screen overlay for drawing a thumbnail space. Its window is `platform/region_window.zig`'s `RegionWindow`: a layered popup on Windows, an ARGB override-redirect window holding the keyboard on X11. Its math is in `region_math.zig`.
  - `ultra_potato.zig`: patches EVE's graphics YAML, and keeps dated backups of it to restore.
  - `settings_lock.zig`: locks an EVE settings profile by marking its files read-only.

## Module dependencies

- Direct calls, no event bus. Code is handed `*App` or just what it needs.
- Win32 callbacks have no context pointer: window procs and hooks read `app.g_app` (or `app.currentThumbnailSet()`) and pass it down; modules below them never read the global. `Scout` keeps a private pointer for its own hooks so it stays testable. The dialog does the same with `g_host`, read only in `host.zig`.
- A panel finds its own struct from its window: its owner attaches it with `PanelWindow.attachOwner`, and the window proc reads it back with `windows/panel_window.zig`'s `ownerOf` (on X11, the registry does). Panels reach `App` only through `PANEL_HOST` (the Map Panel through `MapPanel.host`, set by `App.init`).
- The dialog reaches `App` only through `dialog/dialog_host.zig`.
  - `host.init` takes App's `Context`: allocator, io, store, global settings, Scout, character IDs and accounts, the layout copier, the ore price fetcher and the update install.
  - It also takes `DIALOG_HOST`: thumbnail set, notifier, timer window, save, profile switch, requests. It hands back `DialogHooks`.
  - `import_cycles.py` fails if `dialog/` imports `app.zig`.
- `platform/` depends on nothing app-specific: outside itself it imports only `log.zig` and `util/`, which `import_cycles.py` checks. Win32 declarations live in `platform/windows/win32.zig`, which never logs.
- Points, sizes, rectangles and DPI scaling are `util/geometry.zig`'s on both OSes; `win32.zig`'s `POINT`, `SIZE` and `RECT` are aliases of them, so Win32 calls take them directly, and so are the saved `config.Position` and `config.WindowSize`.
- Pure logic is split into its own file (marked "no I/O" in its header: it may log, but reads no files, network or OS state) and tested.

## Source checks (`tools/checks/`)

Python (stdlib only) checks that a script can decide and the compiler doesn't. `run_all.py` runs the ones that gate a push, as CI and the `pre-push` hook do (install the hook with `cp tools/checks/pre-push .git/hooks/pre-push`), and type-checks the Linux app unless given `--no-build`, which CI passes as its Linux job builds the app. Each takes `--help`, and reads any deliberate exceptions from `allow/<checker>.txt`; a full run fails on an entry that no longer matches anything.

| Checker | Finds |
|---|---|
| `style_check.py` | Breaks of [STYLE.md](STYLE.md)'s mechanical rules; `--advisory` adds the heuristics a reviewer judges. |
| `dead_code.py` | Declarations, fields and enum tags nothing references, which Zig's lazy analysis never warns about. |
| `import_cycles.py` | Import cycles between features, outside the top layer that reaches back up to `App`; and an import from `platform/` or `util/` of anything above them. |
| `stale_refs.py` | Comments, and this file's backticked code and tick steps, naming identifiers or files that no longer exist. |
| `lang_keys.py` | Translated strings missing from `src/lang/en.json`, unused keys, and keys a language lacks. |
| `config_docs.py` | Settings missing from [CONFIGURATION.md](CONFIGURATION.md), and rows naming fields that are gone. |
| `knots_patches.py` | `deps/knots/patches/` out of step with the vendored files, their `EVE-Maj patch` markers or `PATCHES.md`; `tools/update_knots.py export` rewrites the patches. |
| `duplicates.py` | Copied runs of code; for review, gating only on stale allowlist entries (`--stale`). |

## Other modules

| Module | Role |
|---|---|
| `arguments.zig` | *(pure)* The command line, parsed once into what `main_windows.zig` acts on. |
| `log.zig` | Buffered rotating file log, `Scoped(name)`, and the debug console through `platform/debug_console.zig`: a console Windows allocates (`windows/debug_console.zig`), or on Linux a terminal window reading a named pipe (`linux/debug_terminal.zig`), unless the app was started from a terminal. The backends never log, as they run under the log's lock. |
| `palette.zig` | The app's colours, sizes and fonts; the overlay panels, the map's markers and the dialog (through `dialog/knots/style.zig`) build on it, so they match. |
| `app_mark.zig` | The app's mark, drawn by the tray icon, the Map Panel's title bar and the update splash. |
| `update.zig` | GitHub release check, and the result the tray menu, the config dialog and an install read. |
| `update/` | Update Now, and What's New's changelog (see [Updates](#updates-update)). |
| `lang/` | UI strings by English key, one JSON file per language. `lang.zig` looks up the chosen language, falling back to English; `wording.zig` (pure) loads the files and fills their `{placeholders}`. |

### Updates (`update/`)

- `changelog.zig` *(pure)*: reads `docs/CHANGELOG.md`'s sections and picks those newer than `last_seen_version`, with `[Unreleased]` standing for a dev build's. It leaves out the lines whose fingerprints `last_seen_changes` holds.
- `release.zig` *(pure)*: picks the release and its files from GitHub's list, prereleases too on the Dev `update_channel`. It keeps only files under this repo's download URL whose names are plain file names, as the name isn't signed. A package must be named for the release's tag, which the signed checksums then vouch for, so an older signed build can't pass as a newer release. A dev build orders after the release it's numbered from, not before it as semver would.
- `signature.zig` *(pure)*: checks `SHA256SUMS.txt` against the Ed25519 key built into the app.
- `startup.zig`: what each entry point runs before starting the App: the update check thread, and Auto-Update's install, waiting through the wait the entry point hands it.
- `install.zig`: downloads, verifies and hands over: an installed copy runs the new setup silently with `/relaunch=1`, any other starts the new exe with `--after-update`.
- `os_release.zig`: what this OS's release is, picking `windows.zig` (Inno Setup's record tells an installed copy from a portable one, the zip, and `MoveFileExA` for the running exe) `linux.zig` (the gzipped tar) or `macos.zig` (the gzipped tar holding the app bundle, exchanged whole so its signature stays valid).
- `swap.zig`: moves a portable copy's files into place, renaming the running exe aside. On Linux every copy updates this way from the release's `-linux-x86_64.tar.gz`, whether `install.sh` put it in place or not; top-level files the copy lacks, like `install.sh` and the icons, stay out. On macOS the update is unpacked in a hidden folder beside the app, which holds the replaced bundle until the next start.
- The release workflow builds that archive on Linux (`tools/release/package-linux.sh`), and the macOS app's `-macos-arm64.tar.gz` and `-macos-x86_64.tar.gz` with their disk images on macOS (`tools/release/package-macos.sh`), and hands them to the Windows job, which lists them in the signed `SHA256SUMS.txt`.

### Tray (`tray.zig`, `tray/`)

- `tray/menu.zig` lists the menu's entries from App's state as it opens, and runs the one picked (`Commands`). Its toggles run as hotkey actions through `App.commands().runGlobal`.
- **Windows** (`tray/windows.zig`): the icon through `Shell_NotifyIconA`, the entries as a Win32 popup menu.
- **Linux** (`tray/x11.zig`): where a StatusNotifierWatcher runs (Plasma, GNOME's AppIndicator extension, waybar), it registers a StatusNotifierItem (`tray/linux/status_notifier.zig`).
  - Its menu is served as a dbusmenu, numbered by `tray/menu_layout.zig` *(pure)*.
  - The mark is sent at each size a tray may draw it unscaled.
  - It registers again when the watcher restarts.
- **Linux without a watcher:** it docks an XEmbed icon into the desktop's system tray, docking again when a tray starts or restarts. The entries are drawn with `panels/popup_menu.zig` in a clear window over the monitor, so a press beside the menu closes it.

### Shared helpers (`util/`)

- **Threads:** spawning with a 1 MB stack (`threads.zig`), one-shot background threads (`detached.zig`), runs that share only a counted cell with their owner (`background.zig`) and lock-free hand-off to main (`handoff.zig`).
- **Drawing:** pixel buffers (`pixel_buffer.zig`, `rgba.zig`), changed-row hashes (`dirty_rows.zig`), points, sizes, rectangles and DPI scaling (`geometry.zig`), and colour math and OKLab picks (`color.zig`).
- **Text:** strings (`strings.zig`), number format (`format.zig`), UTF-8 cutting (`utf8.zig`), owned text that can cross threads (`fixed_text.zig`) and wildcard matching (`glob.zig`).
- **Time:** tick scheduling (`schedule.zig`) and UTC time to Unix seconds (`time.zig`).

## Platform layer (`platform/`)

Each facade below picks `windows/` or, on Linux, `x11/` (the display) or `linux/` (the rest of the OS), or on macOS `macos/`; see [Structure](#structure).

### Facades

| Module | Role |
|---|---|
| `platform/clock.zig` | The local time, from Windows (`windows/clock.zig`) or libc's `localtime_r` (`linux/clock.zig`), which stamps the log and Ultra Potato's backups; and `Ticks`, monotonic milliseconds since boot, which every timeout and debounce measures. |
| `platform/fonts.zig` | Bundled Cascadia and Geist: `bundledFace`, the face a font setting naming one draws in, and `fallbackFace`, Geist, for a font that can't be found. |
| `platform/system_fonts.zig` | The installed font a font setting names, as its file's bytes. On Windows (`windows/system_fonts.zig`) GDI matches the face, substituting as it always has, and `GetFontData` reads it, with `util/font_collection.zig` picking a font collection's face; Linux looks none up. |
| `platform/text.zig` | Not a facade, but shared by both OSes: `Font`, `CachedFont` (a font remade only when its setting changes, rendered at its canvases' `scale`) and `Pen`, which measures and draws text into an overlay's canvas through FreeType. A setting draws in its bundled face, else the installed font `system_fonts.zig` finds, else Geist; a bold or italic the face lacks is faked. Thumbnails, panels, the drag ghosts and hint, and the region select draw through it. |
| `platform/run_on_startup.zig` | Starting at sign-in, set or removed by `external_settings.apply`: the Run registry key on Windows, an XDG autostart entry on Linux. `STARTS_WITH_WINDOWS` picks the General tab's wording. |
| `platform/process_priority.zig` | Another process's priority class and power throttling, for CPU Priority: Windows only (`windows/process_priority.zig`); `linux/process_priority.zig` refuses, as Linux won't raise a lowered priority back without root. |
| `platform/taskbar_list.zig` | Marking windows fullscreen for Explorer's taskbar (`ITaskbarList2`, `windows/taskbar_list.zig`) and blocking peeks at them from its previews (`DWMWA_DISALLOW_PEEK`); Linux desktops have no counterpart. |
| `platform/protocol_handler.zig` | Registering the `evemajpreview://` handler; see [Drag and protocol links](#drag-and-protocol-links). |
| `platform/virtual_keys.zig` | VK codes, `KEY_NAMES`, mouse-chord encoding. |
| `platform/keyboard_layout.zig` | What keys type on the user's layout, for `virtual_keys.zig`'s key names and typed keys: `MapVirtualKeyW` and `VkKeyScanW` on Windows (`windows/keyboard_layout.zig`); X11 (`x11/keyboard_layout.zig`) reads no layout and names keys by the US one. |
| `platform/window_event.zig` | `WindowEvent`: a window's input (pointer, presses, capture, timers) decoded from Windows' messages (`windows/event_decoder.zig`) or X events (`x11/event_decoder.zig`, where wheel notches are buttons 4 and 5), so a panel's `handle(event)` doesn't read them. The panel menu, header panels, Map Panel, thumbnails, region select and the dialog host use it; each window procedure keeps only the OS's own frame and move-loop messages. |
| `platform/input_state.zig` | What the keyboard and pointer hold right now (held keys and modifiers, the cursor's screen position, the double-click time), for code that asks rather than waits for an event. On X11 (`x11/input_state.zig`) it comes from `x11/pointer.zig` (`XQueryPointer`, `XQueryKeymap`), with GTK's 400 ms double click, as X has no setting for it. Windows-only code such as the move loop and the tray still reads Win32 directly. |
| `platform/pointer_capture.zig` | Keeps the pointer's events on the window a drag started in: `SetCapture` on Windows (`windows/pointer_capture.zig`), a pointer grab on X11 (`x11/pointer.zig`). |
| `platform/cursor.zig` | The hover cursor over thumbnails and Client List rows: `SetCursor` on Windows (`windows/cursor.zig`), answering `WM_SETCURSOR`; on X11 (`x11/cursor.zig`) a font cursor defined on the window, picked again after each pointer move, as X sends no cursor request. |
| `platform/key_capture.zig` | `CaptureInput`: the keys, side buttons and wheel a recording hotkey field binds, decoded from the OS's messages by each OS's `dialog_window.zig`. |
| `platform/shell.zig` | Opening an http(s) link or a folder in its default app: ShellExecute on Windows (`windows/shell.zig`); on Linux `xdg-open` (`linux/shell.zig`), started through `linux/detached_process.zig`, forked twice so it outlives the call and leaves no zombie. |
| `platform/documents_folder.zig` | The Documents folder EVE logs into, which fills an empty log folder setting: the shell's known folder on Windows, falling back to `USERPROFILE` (`windows/documents_folder.zig`); on Linux a Wine or Proton prefix's (`linux/documents_folder.zig`, through `linux/wine_documents.zig`). `findForProcess` is a running client's prefix, always null on Windows. |
| `platform/local_app_data.zig` | The folders EVE keeps its settings under: `LOCALAPPDATA` on Windows (`windows/local_app_data.zig`); on Linux each Wine or Proton prefix's that has any (`linux/local_app_data.zig`, through `linux/wine_documents.zig`); `~/Library/Application Support` on macOS (`macos/local_app_data.zig`). |
| `platform/process_arguments.zig` | Finding processes by their program's name and reading their arguments: `NtQueryInformationProcess` on Windows (`windows/process_arguments.zig`), `/proc` on Linux (`linux/process_arguments.zig`), `sysctl` on macOS (`macos/process_arguments.zig`). `Arguments` wipes them once done with. |
| `platform/detached_start.zig` | Starting a program that outlives the app from its own folder, as an update hands over to the new build or its installer: ShellExecute on Windows (`windows/detached_start.zig`); on Linux `linux/detached_process.zig`'s double fork, which changes into the folder before exec (`linux/detached_start.zig`). |
| `platform/read_only_file.zig` | Whether a file can be written to, which the EVE settings lock and Ultra Potato Mode set: the read-only attribute on Windows (`windows/read_only_file.zig`), the write permissions on Linux (`linux/read_only_file.zig`), where unlocking gives back only the owner's. |
| `platform/secrets.zig` | The Eve Stars token kept to the user: DPAPI with the app's entropy on Windows (`windows/secrets.zig`). Linux has nothing comparable, so `IS_ENCRYPTED` is false and the settings files `atomic_file.zig` writes are owner-only (`FILE_PERMISSIONS`). |
| `platform/atomic_file.zig` | Crash-safe writes: a temporary file renamed over the old one, created with `secrets.FILE_PERMISSIONS`. |
| `platform/clipboard.zig` | Copying text to the clipboard and reading it back: Win32's clipboard on Windows (`windows/clipboard.zig`); on Linux the CLIPBOARD selection (`x11/clipboard.zig`), which the app owns after a copy and serves to other apps' pastes on the main thread, and which a paste waits up to a second for. |
| `platform/file_picker.zig` | The settings window's Browse pickers, run off the main thread: Windows' own dialogs (`windows/file_picker.zig`), or on Linux (`linux/file_picker.zig`) kdialog (first on KDE) or zenity, whose exit code tells a cancel from a failure. The window a picker stays above comes from `DialogWindow.pickerOwner`. |
| `platform/image.zig` | Decoding a JPEG or PNG (portraits, alliance logos) into RGBA: WIC on Windows (`windows/image.zig`), the vendored stb_image on Linux (`linux/image.zig`, `deps/stb/`); both refuse images over 1024 pixels a side. |
| `platform/sound_player.zig` | `SoundPlayer`: one alert sound played to its end on the sound worker's thread. Media Foundation decodes WAV or MP3 and winmm plays it on Windows; on Linux `paplay`, PulseAudio's player, which PipeWire provides too, decodes and plays it at the alert's volume. |
| `platform/speech.zig` | `Voice`: one spoken alert on the speech worker's thread, at the profile's volume and rate. SAPI's SpVoice through IDispatch on Windows; speech-dispatcher's `spd-say -w` on Linux, with SAPI's -10 to 10 rate and the 0 to 100 volume mapped onto its -100 to 100 scales. |
| `platform/overlay_window.zig` | `OverlayWindow`: a topmost, click-through window showing an `OverlayBitmap`, made on first show and hidden between shows; the drag ghosts and hint use it. A layered popup on Windows (`windows/overlay_window.zig`); on X11 an ARGB override-redirect window with an empty input shape, kept clear of the settings window's ceiling (`x11/overlay_window.zig`). |
| `platform/splash.zig` | A click-through image centred on the primary screen, which `update/progress_splash.zig` shows a startup update's progress in: a layered popup on Windows (`windows/splash.zig`), an ARGB override-redirect window on X11 (`x11/splash.zig`). |
| `platform/live_preview.zig` | `LivePreview`: a live, scaled copy of a client drawn into one of the app's windows, for thumbnails and the hover zoom. A DWM thumbnail on Windows, which a DWM restart drops: `isLost` says so, and the thumbnails start it again; on X11 the client's Composite pixmap scaled by XRender, redrawn on Damage events and named again when the client is mapped or resized, since that replaces its pixmap. |
| `platform/process_usage.zig` | A process's CPU time and memory, and each client's video memory: `GetProcessTimes`, `GetProcessMemoryInfo` and PDH's GPU Process Memory counters on Windows; `/proc/<pid>/stat` and `statm` on Linux, with VRAM from the `drm-memory-vram` fdinfo of each DRM device the process holds open (counted once per `drm-client-id`), unknown where the driver doesn't report it, as NVIDIA's doesn't. |
| `platform/tcp_connections.zig` | The server a process is connected to on a port: `GetExtendedTcpTable` on Windows; on Linux `/proc/net/tcp`'s established connections matched to the socket inodes in `/proc/<pid>/fd`. Wine opens a socket in wineserver and hands the client its own fd once it first sends or receives, so a connected client's socket is in its fd table. |
| `platform/icmp_echo.zig` | Unprivileged ICMP echoes, one in flight per host: `IcmpSendEcho2` with an event on Windows; on Linux a non-blocking ping socket connected to each host, which `net.ipv4.ping_group_range` must allow the user's groups to open. |
| `platform/windows/crash.zig` | Vectored and unhandled exception handlers, panic handler, minidump. |

### HTTPS (`platform/http_client.zig`)

One-shot HTTPS for the feeds, ESI prices, portraits and update checks.

- Every phase runs under a timeout. `Session` refuses any other URL, and each backend refuses a redirect off https.
- **Windows:** WinHTTP (`windows/http_client.zig`).
- **Linux:** libcurl (`linux/http_client.zig`, declarations in `linux/curl.zig`), as std's HTTP client has no timeouts; connecting and each stall are bounded instead.
  - `startProcess` sets libcurl up before any thread sends.
  - Requests take curl handles from a small shared pool and give them back reset, so connections and loaded CA certificates carry over.

### Windows, monitors and overlays

- **`platform/window_id.zig` (`WindowId`):** another app's window as shared code holds it: an `HWND` on Windows, an X11 window on Linux. Scout, the roster, thumbnails, notifications, panels and hotkeys all hold it.
  - It answers what shared code asks of a window (`exists`, `isMinimized`, `foreground`) and does what it asks (`minimize`, `restore`, `moveTo`, `activate`, `requestClose`), through `windows/window_id.zig` or `x11/window_id.zig`.
  - `OwnWindow`, its sibling, is one of the app's own windows as input arrives on it, which thumbnails, panels, drags and pointer capture pass around.
  - Neither type knows the handle it holds. Windows code converts through `windows/handles.zig` (`windowIdOf`, `hwndOf`, and `MonitorId`'s), and style_check's facade-backend-import rule keeps a facade from importing a backend outside its selector.
- **`platform/monitor_id.zig` (`MonitorId`):** a display as shared code holds it: an `HMONITOR` on Windows, an XRandR monitor's name on X11.
  - It offers `list`, `primary`, `forWindow(window)`, `nearestTo(point)`, `rect`, `workRect`, `resolution`, `name`, `dpi`, `desktopRect` and `systemDpi`, answered by `windows/monitor_id.zig` or `x11/monitor_id.zig`.
  - `name` is the monitor's own: the one System Settings shows on macOS, `DisplayConfigGetDeviceInfo`'s on Windows, and on X11 the one in its EDID (`x11/edid.zig`, pure), else its output's. It's null while the OS won't tell, as on Windows' lock screen, so that a nameless moment isn't taken for other monitors.
  - `list` keeps the OS's order, which `Display.monitor_index` counts in: enumeration order on Windows, the primary first on X11.
  - `layout/monitors.zig` builds bounds, placements and the primary-first rects on top of it, with no OS code of its own.
  - **On X11** (`x11/displays.zig`), lookups run every tick, so the monitor list is kept until XRandR reports a change or a second passes (virtual monitors added with xrandr send no event). The work area is `_NET_WORKAREA` clipped to the monitor, and DPI is the desktop's `Xft.dpi` (`x11/resources.zig`, pure), the same on every monitor.
- **`platform/thumbnail_windows.zig`:** a thumbnail's windows.
  - `Pair`: a thumbnail's or the hover zoom's two windows, the live preview's picture and the overlay above it, with what thumbnails ask of them (show, place, size, opacity, click-through, present).
  - `Batch`: many moves applied together.
  - `Handler`: what input and window messages on any pair do, which `registerClasses` takes.
  - **Windows:** two layered popups, whose window procedures call the `Handler`, placed with `DeferWindowPos`.
  - **X11:** override-redirect windows, the overlay an ARGB one, with opacity through `_NET_WM_WINDOW_OPACITY`, click-through as an empty XFixes input shape, and the source client in a window property. `handleNativeEvent` decodes X events for the `Handler`.
- **`platform/overlay_bitmap.zig` (`OverlayBitmap`):** the premultiplied pixels a layered window shows, which thumbnails, panels, the region select, the drag ghosts and the tray icon draw into, with `pen()` for their text.
  - A DIB section in its own memory DC on Windows (`windows/gdi_overlay.zig`); plain memory on X11 (`plain_bitmap.zig`), which `argb_window.zig` uploads.
  - Each bitmap keeps its rows' hashes as last shown (`util/dirty_rows.zig`, pure), so a thumbnail's overlay sends only the band of rows that changed: `UpdateLayeredWindowIndirect`'s dirty rectangle on Windows, part of the image through `XPutImage` on X11.

### X11 backend (`platform/x11/`)

- `xlib.zig` declares the Xlib calls the app links. `connection.zig` holds the one display connection, its atoms and property reads, and the WM_CLASS that marks the app's own windows.
- `window_scan.zig` finds clients through `_NET_CLIENT_LIST` (front to back by `_NET_CLIENT_LIST_STACKING` where the window manager keeps it), each window's process, and `/proc`, and turns watched windows' events into the scout's reports.
  - A window's process comes from the X server first (`client_process.zig`, X-Resource's QueryClientIds over a libxcb connection of its own, declared in `xcb.zig`), then `_NET_WM_PID`, which inside a Flatpak, such as Flatpak Steam's, is an ID in the sandbox's own process namespace that the host's `/proc` doesn't know.
- `window_states.zig` keeps those windows' minimized and destroyed states from the same events, so `WindowId.isMinimized` and `exists` don't ask the server each tick.
- `window_manager.zig` talks to the window manager (EWMH):
  - It asks which window is active (kept until the root reports `_NET_ACTIVE_WINDOW` changed), whether one is minimized or maximized, and whether it's the desktop or a panel.
  - It activates, minimizes (the ICCCM iconify request), restores, maximizes, moves or moves and sizes (`_NET_MOVERESIZE_WINDOW`, placing and sizing the frame as Windows does, less `_NET_FRAME_EXTENTS` for the client's size), resizes (`startResize`) or closes a window.
  - It asks for a restored window's focus a second time, as Xfwm4 restores without focusing.
  - `frameRect` adds `_NET_FRAME_EXTENTS` to the client's place, so auto-move's check compares frames on both OSes.
- `keysyms.zig` *(pure)* maps the Windows key codes hotkeys are saved as to keysyms and buttons and back.
- `key_grabs.zig` grabs each bound combo's key, modifier keys or button on the root window, under Caps Lock and Num Lock too, and a bare key under every modifier combination no other app holds.
- `popup_window.zig` makes the borderless override-redirect windows thumbnails and panels draw into, and sets their opacity.
- `argb_window.zig` makes the 32-bit ARGB windows a compositor blends per pixel, X11's layered windows, whether a popup or the window manager's. `present` puts a premultiplied canvas on screen, and `presentRows` a band of it.

### Linux backend (`platform/linux/`)

- `proc.zig`: what `/proc` says about a process: its program, its environment, and when it started.
- `desktop_entry.zig` *(pure, tested)*: the autostart and link-handler desktop entries' text, and the default handler `mimeapps.list` names. `desktop_files.zig` saves them, rewritten only when this executable has moved; `xdg_dirs.zig` *(pure)* finds XDG's config and data homes.
- `wine_documents.zig`: where EVE under Wine or Proton logs, and keeps its settings (`findLocalAppData`).
  - It looks in the Documents of `WINEPREFIX`, each Steam library's Proton prefix (from Steam's library list), each Lutris or Bottles prefix, and `~/.wine`, for whichever has `EVE/logs`, under whichever Windows user it's in.
  - `findForProcess` reads a running client's prefix from its `/proc` environment, which `chatlog/log_folders.zig` uses while a log folder is missing.
- `dbus.zig`, `session_bus.zig`: libdbus's declarations, and `Bus`, the app's private session bus connection, opened by `main_linux.zig` and dispatched from its loop. Blocking calls run under a 2 s timeout, signals are offered to each `listen` handler, objects are served through `serve`, and `Writer`/`Reader` handle a message's values.
- `desktop_notification.zig`: a notification through the freedesktop notification service on that bus, shown until it's closed.
- `vulkan_packages.zig` *(pure, tested)*: the distribution's family from `os-release`'s `ID` and `ID_LIKE`, and its package manager's command and Vulkan packages, the same ones `install.sh` names.

### macOS backend (`platform/macos/`)

- **Native code:** `native/*.m` is Objective-C on AppKit, Accessibility and ScreenCaptureKit, behind the C functions in `native.h`, which `native.zig` declares. Zig holds the state and decides; the native side holds AppKit's objects.
- **Coordinates:** every position is in pixels from the primary screen's top left, two per point on every screen, so sizes don't change between a Retina screen and an ordinary one. Panels count in points inside their windows (`panel_window.zig`'s `CONTENT_SCALE`).
- **Windows:** a window's ID is its window server number, for the app's own and the clients' alike. Overlays are non-activating panels above the menu bar's level and on every Space, so clicking one leaves the client focused.
- **Tray menu:** AppKit closes a menu on any click on an ordinary item, so those that switch something (`menu.Entry.is_switch`) are drawn by a view of their own (`tray.m`), which runs the item and lists the open menu again in place.
- **Live previews** (`live_preview.zig`, `native/capture.m`): one ScreenCaptureKit stream per client, sized to its thumbnail, whose frames go straight into a layer.
- **Clients** (`window_scan.zig`, `window_id.zig`, `native/clients.m`): found by their executable, as windows have no class. Switching, moving and minimizing go through Accessibility.
- **Hotkeys** (`hotkeys/macos.zig`, `native/input.m`): an event tap on its own thread, which owns the bindings. It starts once Accessibility is granted, without a restart.

### FreeType (`platform/freetype/`)

- Compiled from source into the Windows build (`deps/freetype/README.md`); Linux links the system's.
- `freetype.zig`: FreeType's declarations.
- `font.zig`: `Font`, a face at a size and scale, measuring a line of text and drawing it antialiased into a `util/pixel_buffer.zig` canvas. Each glyph is rendered once a font and its coverage kept, so a draw only blends, which is faster than GDI's text.

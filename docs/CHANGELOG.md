# Changelog

## [Unreleased]

### Added
- Overview tab: a setup checklist, problems to fix, your hotkey groups and feature switches; settings open on it
- Guided setup from the Overview: import, Log Monitoring and overlays, a first hotkey group
- Linux version, with a per-user install script or a one-line curl install that asks where to put it, and names any packages still needed
- Map Panel: Above Thumbnails and Panels keeps an on-top map over the other overlays (Windows)
- Hotkey groups: Same System First Cycling, cycling one system's characters before the next
- Simple settings mode, switched at the sidebar's foot or on the Overview: just the basics of display, characters, hotkey groups and general preferences, with other features off
- Non-English EVE clients: system tracking, alerts, mining, bounties and combat in every game language
- Map Panel: a striped zone over each sov timer's constellation, brighter while its timer is hovered
- Map Panel: Spread Over Constellation on a sov timer's system, setting characters' destinations across its constellation
- Uninstallers ask whether to delete your profiles, settings and logs; Linux's also takes --delete-settings or --keep-settings
- Hide Names in Logs, on by default: characters and profiles written as codes like Pilot-3FA9C1 and folders left out, so a log is safe to share
- Privacy policy, shown by the installers and included with the app
- Installers: Check for Updates and Auto-Update choices on a fresh install
- Map Panel: Show Past Borders, up to 5 jumps of neighboring regions' systems beside their gates, under their region's name
- Map Panel: Shift+click a gate out of the map to show 5 jumps past that border, remembered per gate
- Previous Client hotkey, switching back to the client you were in before
- Hide From Screen Capture, keeping the app's windows out of screenshots, recordings and streams (Windows)
- Hide Character Names, showing your characters as Pilot 1, Pilot 2 and so on, alerts and speech included
- EVE-X import: display names, character name colors and Close All exceptions
- Stopped Shooting alert, off by default: a character that was shooting hasn't fired for 45 seconds (adjustable)
- Attacked by Player alert, off by default: a player's hit, never an NPC's
- Energy Neutralized alert, off by default: a neut or nosferatu used on your character
- Capacitor Empty alert: too little capacitor for a module or a jump drive
- Ansiblex Low Capacitor alert: an Ansiblex gate too low on capacitor to jump you
- Fuel Missing alert: too little fuel for a module or a jump, like an Industrial Core without Heavy Water
- Bubble in Warp Path alert: a warp refused as a bubble lies across its path
- Hover Border, off by default: its own width, style and color on the thumbnail under the mouse

### Changed
- Web requests and updates use https only, redirects included
- Overlay texts start a few pixels in from the thumbnail's edges
- Overlay text backgrounds default to 80% opacity
- Windows downloads named -windows-x64-setup.exe and -windows-x64-portable.zip
- Drag ghost outlines label characters like their thumbnails do
- Overlay and panel text drawn with FreeType: smoother edges on see-through backgrounds, same look on Windows and Linux
- Map Panel system names bold by default
- Clicking a text or part on the Appearance previews scrolls to its settings
- Blank thumbnails use the dimmed border color by default
- Map Panel and settings window title bars shorter
- Closing a client clears its character's exclusion and check mark, like logging out
- Auto-Register Protocol Handler off by default
- URL hotkeys no longer upload the clipboard to aDashboard
- Check for Updates off by default
- Character portraits off by default, with a Show Character Portraits switch in General
- Turning off Auto-Register Protocol Handler removes the handler
- Bomb Launcher Empty alert is now Out of Charges, for any module that runs out: torpedoes, cap boosters, probes
- ECM Jammed alert also fires when a burst jammer breaks your locks

### Fixed
- Linux on Wayland: a hotkey switches on every press, not every second one
- Taking Damage alert works without a DPS display on
- Live thumbnails come back on their own after Windows restarts DWM, as a graphics driver reset does, instead of staying black
- Thumbnails, their borders and drag ghost outlines are the right size on monitors with different display scaling
- Thumbnails and panels on a monitor that's unplugged move to the nearest one, and back once it's reconnected
- An alert sound every client triggers at once, such as a fleet warp, plays once instead of once per client
- Uninstalling on Windows leaves no protocol handler or startup entry behind
- Settings dropdowns opening upwards no longer hide their first options under the title bar
- Thumbnails no longer flash black when Show Live Preview is switched on or off
- Map Panel kills no longer keep zKillboard's block going by retrying every 30 s
- Map Panel kill ripples animate, rather than freezing as a ring
- Settings window stays above thumbnails and panels with Always on Top on
- Client List grouped by system no longer reorders systems when a character jumps
- Recording a hotkey stops when the settings window loses focus, rather than keeping hotkeys, Win and Alt+Tab off
- Blank thumbnails take up a character's unique colour when it logs in
- Blank thumbnails no longer flash black when unique character colours are toggled
- No crash when Windows briefly gives focus to no window
- Apply Opacity to Overlay Texts no longer makes text backgrounds opaque at 100% opacity
- Updates refuse an older signed build posing as a newer release
- Next and Previous Client no longer start over from the first client after a Save or profile switch
- Unique focused border colors stay on during an alert, instead of switching to the default color
- A flashing alert's border no longer stays hidden after the flash ends

## [1.0.10] - 2026-12-09

### Added
- Intel Map: region and New Eden map with live intel, characters, Sov, incursions, storms, jump ranges, routes, pinned systems and search
- Intel Map layers: zKillboard and Eve Stars kills, Eve Stars jumps, sov timers, Thera & Turnur, Faction Warfare and Ansiblex gates
- Eve Stars: set destinations from the map, and NPC delta right away with a token
- Chat alerts: keyword and intel alerts for any chat channel, with bundled sounds
- Cloaked Can't Warp and ECM Jammed game events
- Intel panel: range filter, jump counts, mute and show on map
- Panels: Always on Top, Lock Position and snapping to each other
- Client List: group by system, a totals line, alert chip colours and per-character Hide from Client List
- Mining: a cycle circle per fitted laser, rates per minute or hour, and auto-refreshed ore prices
- Blank thumbnails: turn off the live preview per profile or character, with a fill colour
- Ctrl+click check marks on thumbnails
- Block Focus Stealing: a client you switch to keeps focus until you click elsewhere or press Alt
- Hide Taskbar Over Clients: the taskbar goes behind the active client
- CPU Priority: raises the focused client's priority and lowers background clients', with per-character exclusions
- Ultra Potato Mode: dated backups of EVE settings profiles, and Lock EVE Settings to stop EVE changing them
- Update Now installs new versions in one click; optional Auto-Update installs them at startup, and a Dev channel offers test builds
- What's New: shows what changed the first time settings open after an update
- About: Report a bug and Request a feature links
- Hotkeys tab: show only the hotkeys that are set
- Alert Options: Test Voice reads a sample alert with the current speech settings
- Settings sidebar: jump to any section of the open tab
- Rounded text overlay backgrounds, square where they touch the thumbnail's edges

### Changed
- Backups: Back Up and Restore From Backup are in the profile menu, replacing the Backups tab
- Hotkey Groups: members show their portrait, and a name missing from the Character List is flagged
- Appearance: the thumbnail and Client List previews stay in view while the settings under them scroll
- Idle CPU use cut by about 90%, less CPU with thumbnails shown, and about 30 MB less memory
- Profile switches and view-mode changes are much faster
- Log alerts and system changes show about twice as fast
- Settings window (formerly Configuration) redesigned: own title bar, settings regrouped by area, and one look shared with the panels and map
- Client List, History and Intel panels redesigned, with collapsible headers and a ⋯ settings menu
- Tray menu regrouped and translated, with Minimize All Clients and the waiting update's version; Restore Saved Positions is now Move Windows to Saved Positions
- Characters, Hotkey Groups, Game Events, Chat Events and Thumbnail Spaces: details split into headed sections
- "Unassigned Characters" space renamed "Unassigned"
- Client List rates have their own switches and show their units
- Notifications are now called alerts
- Log Monitoring is shared by every profile
- Profiles: alert, text overlay and intel settings regrouped by feature, text styles grouped, and every key saved in camelCase; older versions reset them
- Mining Idle is now Laser Idle: fires when a laser sits idle while another keeps mining
- Eve Stars: token stored encrypted, and avoided systems come from your Eve Stars saved list
- Systems, Travel Mode jumps and activity readings survive a profile switch
- Group badges and the Compressed and Docking game events are off by default

### Fixed
- Settings no longer crash on the Characters tab when two characters share a name
- Placement: Unassigned and Login Screen show which space takes their characters instead of a No region warning
- A character's own Opacity can be reset to follow the Appearance tab, and shows grayed while it does
- Showing a thumbnail, auto-minimize or a busy client no longer takes focus from the client you're in
- Alt+Tab, Alt+Esc, Ctrl+Esc and non-US keys like AZERTY `<` can be bound as hotkeys
- Held hotkeys no longer re-fire or reach the game after a suspend, Save or profile switch, and the Win key no longer sticks
- Same system showing different unique colours across thumbnails
- Dragged panels stay under the cursor
- A briefly locked or unreadable settings file no longer resets your settings
- A failed Save keeps your edits so it can be retried
- Settings search no longer crashes
- Custom sounds on Fleet Follow and Fleet Regrouped no longer crash the app
- Cargo Full alerts once per full hold instead of once per laser
- Thumbnail texts show non-ASCII characters like Cyrillic instead of garbling them
- EVE-O Preview import: RWin hotkeys now fire
- Client List: Client 2 sorts before Client 10, and the list keeps its own position instead of moving the thumbnails
- Auto-move still corrects a client that was loading during a profile switch
- A newly opened client no longer leaves auto-hidden thumbnails hidden
- Tray menu: Show Intel Panel shows a hidden map, items that can't work are hidden, group names keep accents and `&`, and profiles show without `.json`

## [1.0.9] - 2026-10-29

### Changed
- Config & Interface Redesign: Massive rework from Webview2 HTML/CSS to pure Zig.

## [1.0.7] - 2026-09-23

### Added
- Comma lists and wildcard patterns in System Colors (e.g. `Jita, Amarr`, `J######`).
- Setting to turn off the "Hotkeys suspended/resumed" notification.
- Config dialog now remembers its window position between launches.

### Changed
- Unique System and Character Name Colors are now clearly distinct and stay the same across restarts.
- Unique Character Border Colors is now a saved setting instead of a one-time fill.

### Fixed
- System Colors now match regardless of case and spaces.
- System Colors hint no longer says overrides need Unique System Colors.
- Restore Saved Position on Login no longer repeatedly re-grabs focus while a client is still loading; it waits for the window to settle and corrects it once.

## [1.0.6] - 2026-09-21

### Added
- Test notification button.
- "Restore Saved Position on App Startup" setting.
- Advanced re-check interval and count settings for saved window position moves.

### Fixed
- Saved window position sometimes not applied on login.
- All-clients hotkey cycle position now syncs when a client is focused manually.
- Thumbnail DWM rect now updates on login and on not-logged-in-space resize.

## [1.0.5] - 2026-09-20

### Added
- "Hover Cursor" setting for thumbnails.
- "Edit Region" button and clear button for Thumbnail Space regions, with Save/Cancel in the selection overlay.
- "Cap Thumbnail Size" and "Hide Thumbnails During Region Selection" settings for the Not-Logged-In Thumbnail Space.
- Bundled Cascadia Code fonts and third-party license notice.

### Changed
- Thumbnail Space selection overlay redone: draw, then resize or move before confirming.

## [1.0.4] - 2026-09-19

### Added
- "Cap Thumbnail Size at Configured Size" setting for Thumbnail Space, off by default.
- Config dialog is now resizable.

### Changed
- Thumbnail Space grid now grows one column/row at a time as thumbnails spawn, instead of re-optimizing the whole grid per count.
- Auto-minimize now tracks the last-active client per monitor, so one stays visible on each.

### Fixed
- Hotkey and detail-panel label columns no longer stay misaligned after the post-load DPI resize.
- Config dialog no longer saves the position of a minimized client.

## [1.0.3] - 2026-09-18

### Added
- Not-Logged-In Thumbnail Space: separate auto-fit region for pending logins.
- "Hide Thumbnails During Region Selection" setting.
- "Restore Saved Positions" item in the system tray menu.
- "Don't Close Clients On Login Screen" setting for Close All.
- "Click Through Thumbnails" setting.

### Changed
- Thumbnail Space fills one column to capacity before starting another.

### Fixed
- "Move Logged-Out Characters to the End" now reliably sorts them last.
- Chatlog worker's character ID map and pending-character set now mutex-guarded.
- Log rotation drops the stale entry for the old file path.
- Chatlog line parsing and initial scan now log silent give-up paths.

## [1.0.2] - 2026-09-16

### Added
- Separate settings to show/hide the Damage/Bounty/Mining text overlay prefix.
- "Snap to Other Characters' Ghost Positions" setting, independent of the ghost border display toggle.
- "Disable Update Checks" setting in the config dialog.
- Confirm-before-close when the dialog has real unsaved changes.
- Custom sound alerts (.wav/.mp3) per notification type, with a per-event volume and a Test button in the config dialog.
- Notice on the Notifications tab and in the System Name/DPS/Mining/Bounty overlay popovers when Log Monitoring is disabled.

### Changed
- Removed the redundant single-item sub-nav under Combat/Bounty Overlay tabs.
- Removed leftover debug `console.log` statements from the config dialog.
- Combat overlay's "Window" and "Text Color" labels now match the wording used on Mining/Bounty/Resources.
- Removed the global "Enable Text-to-Speech" master switch - each event type's own TTS checkbox is now self-contained.

### Fixed
- Hotkey input shows "Bind..." instead of clipping "Click to bind" when the field is too narrow.
- Advanced Mode now applies globally instead of resetting per profile.

## [1.0.1] - 2026-09-14

### Changed
- Removed the 100px min-size clamp on thumbnail space width/height (was silently overriding a smaller dragged region).

## [1.0.0] - 2026-09-13

- Initial release.

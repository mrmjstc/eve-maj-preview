# Changelog

## [Unreleased]

### Added
- Panel Theme: draw the Client List, Alert History, Intel Panel and Map like EVE's own windows, in EVE's font (Appearance tab)
- Intel Panel: right-click a report, in place of its buttons, to set a destination, show it on the map, open it on a site or copy it, and with Look Up Pilots (off by default) open its pilots on zKillboard
- Intel: rest the mouse on a report to peek at its region on the map until you move off it (Peek on Hover, on by default)
- Map Colors: change every color the Map is drawn in, or pick a palette: two colorblind ones, High Contrast, Muted or Grayscale
- Map Options and Map Colors: a preview of the map that lights up what the setting under the mouse changes
- Map: regions shown together fit into each other's empty space, with smooth lines between them (Region Dividers); Region Layout can keep them apart instead
- Map: Region Layout's Spread Out: regions shown together fill the whole map, with more names and fewer crossing gates; a map opened before shows at once
- Map: Range View, in a system's right-click menu: every system a ship can jump to from there, in a circle by true distance
- Map: Jump Tree, in a system's right-click menu: every system up to 10 gate jumps away, in a row for each jump
- Map: a Reset View button beside the region's name goes back to one region at its normal zoom, from New Eden, Range View, Jump Tree or several regions
- Map: click the legend's header to collapse it, like the other cards; each stays open or collapsed after a restart
- Map: click Sov again to color systems by ADM; a system's tooltip gives its ADM and when its sov hub is vulnerable
- Click Through for the Map, Intel and Alert History panels, with a hotkey and tray item to pause it, and Hide Background and Buttons to draw just the map over the game
- Block Taskbar Peek, on by default: thumbnails no longer disappear behind a client while the mouse is over its taskbar preview
- Windows: Open Map, Open Intel Panel, Open Alert History and Open Configuration in the taskbar button's right-click menu
- Mining: a green ▲ after the rate while it climbs, a green = while it's steady and a red ▼ while a laser is idle
- Client List: the mining rate can show ISK instead of m3, per hour or per minute
- Laser Out of Range alert: fires when your ship drifts too far from the rock and its lasers stop
- Settings window: Ctrl+F searches the settings of every tab
- A one-time notification on a new install that the app is still running in the system tray, once the settings window closes
- Import Settings: hidden characters, client windows, thumbnail sizes, display names, fonts, alerts, more hotkeys and EVE-O Preview's cycle groups, Plus included

### Changed
- Map: a white pin marks each character's system, with a count when there's more than one; hover it for their names, which replaces Show Character Names
- Map: the selected system's ring is white, whoever is there; change it under Selection Ring in Map Colors
- Settings window: Map & Intel is now three tabs under a Map heading: Map Options, Intel and Map Colors
- Settings window: the map's layers are in one section, named as in its Layers menu; Show Past Borders is now Neighboring Systems, Live Stats is Live Data, and Kill Lifetime is Keep Kills For
- Settings window: ore prices are on the General tab, and Exclude Weapons is on the Taking Damage and Attacked by Player game events
- Settings window: links go straight to the section they name, not just its tab
- Settings window: the Placement tab's map is larger and names each thumbnail space, each in its own color
- Settings window: Save is dimmed until something changes
- Hotkeys show keys and mouse buttons by short, familiar names in the app's language, such as PgUp, Num 4 and Mouse 4
- Thumbnails: Incoming DPS and Outgoing DPS each have one switch, in place of Enable Combat Overlays plus their own
- New hotkey groups show on thumbnails as soon as Group Badge is turned on; it stays off by default
- The Notified Characters hotkeys are now called Alerted Characters
- Map: clicking a report, or picking a system from a list or the search, no longer moves the map when the system is already in view
- Map: gates leaving a constellation or region are dashed, and Ansiblex gates are solid arcs
- Hiding the Intel Panel or Alert History no longer turns it off in the settings
- Lower memory use, and less CPU while dragging the Map
- Windows: thumbnails appear all at once at startup and when a profile brings them back, no longer one by one
- Client List: the Setup order is now called Custom, with a link to the Characters tab where it's set
- Client List: its colors, rate settings and Hide When No EVE Focus are its own, no longer the thumbnails'
- Removed Show Connections, the small gate map on thumbnails; they show the system's name instead
- Mining: removed the circle per laser, which could miscount them
- Laser Idle is now Mining Idle: it also fires when every laser stops, such as after a rock runs out, and waits 15 seconds by default instead of 30, or as few as 10

### Fixed
- Client List: Group by System headings ignoring the system color settings, Unique Colors included
- Panels and thumbnail spaces moving after a restart when placed far from the primary monitor (thanks Z4NR34L)
- The Map coming back after a restart once closed or hidden (thanks Z4NR34L), and only flashing up when an Intel Panel row is clicked while it's hidden
- Map: gate lines and Ansiblex arcs running through systems they don't connect, and planned routes not following Ansiblex arcs
- Alert History not marking alerts as new if they arrived while it was hidden, and cutting off a merged alert's names in a wide panel
- Characters are added to the Characters tab as they log in, not only once their thumbnail is moved
- Crashes from a very large Thumbnail Size, a border too wide for its thumbnail or a saved position far past any screen
- Suspend Hotkeys: hotkeys turning back on after a Save or profile switch, and keys not working in other programs after recording one
- Mining Idle going wrong with mining drones out, when boosts change the cycle time, or with lasers firing out of step
- Mining Stopped going off between yields when a laser's cycle is longer than its wait
- Hotkey groups that stop at their ends: cycling doing nothing once the last client has closed
- Simple Mode refusing a Save over a hotkey it hides, and a long refusal message hiding Save or closing the settings window
- Ultra Potato Mode acting on another EVE profile or backup than the one shown, after a refresh or after deleting a backup
- Import Settings skipping many hotkeys, EVE-O Preview's custom colors and Hover Zoom, and what an EVE-X profile shares with Default, and getting EVE-APM alert colors and durations wrong
- DPS reading too low, or not showing, early in a fight when enemies miss you
- Quitting while an alert sound plays no longer waits for the sound to end
- A rare hang on saving settings or quitting while no characters are logged in
- Windows: panels and thumbnails covering the tray menu, and the taskbar and hidden tray icons while you use them
- Linux: panels and thumbnails covering the tray menu on desktops that leave drawing it to the app
- Linux: panels and thumbnails covering Plasma's taskbar and menus
- Linux: the Map and the settings window going behind a fullscreen client on Plasma, and the Map losing Always on Top once hidden
- Linux: panels and thumbnails covering the settings window on GNOME, or staying cut off after it closes
- Pressing a Client List row, or a thumbnail on Linux, and letting go elsewhere still switching to its client
- Settings window: a panel's settings link doing nothing until the mouse moved, and a hotkey on a Greek keyboard's accent key showing as a box
- Settings window: shrinking until its settings were cut off or out of reach
- Settings window: icon buttons, and boxes sharing a row, having no name of their own for screen readers
- Settings window: the color picker's Reset button always being in English
- Windows installer: Check for updates at startup couldn't be ticked without Install updates automatically
- Linux: hotkeys, clicks and new clients sometimes taking up to a second to respond, and a hotkey such as Ctrl+F1 not working while F1 alone is bound too
- Linux: Ultra Potato Mode and Lock EVE Settings not finding EVE's settings in Wine and Proton prefixes (thanks Z4NR34L)
- Linux: renaming a profile replacing another whose name differs only in case

## [1.0.12] - 2026-12-22

### Fixed
- Linux: live previews black after a client is restored from minimized
- Update prompt not showing until the mouse moved, when the settings window opened during the update check

## [1.0.11] - 2026-12-22

### Added
- Overview tab, opened first: a setup checklist with guided setup (import, Log Monitoring and overlays, a first hotkey group), problems to fix, hotkey groups and feature switches
- Linux version, with a per-user install script or a one-line curl install that asks where to put it, and names any packages still needed
- Map Panel: Above Thumbnails and Panels keeps an on-top map over the other overlays (Windows)
- Hotkeys: Previous Client, switching back to the client you were in before, and Same System First Cycling for hotkey groups
- Simple settings mode, switched at the sidebar's foot or on the Overview: just the basics of display, characters, hotkey groups and general preferences, with other features off
- Non-English EVE clients: system tracking, alerts, mining, bounties and combat in every game language
- Map Panel sov timers: a striped zone over the constellation, brighter on hover, and Spread Over Constellation to set characters' destinations across it
- Installers show the privacy policy (also included with the app) and offer Check for Updates and Auto-Update; uninstallers ask whether to delete profiles, settings and logs, or take --delete-settings or --keep-settings on Linux
- Hide Names in Logs, on by default: characters and profiles written as codes like Pilot-3FA9C1 and folders left out, so a log is safe to share
- Map Panel: Show Past Borders, up to 5 jumps of neighboring regions' systems beside their gates, or Shift+click a gate to show just that border, remembered per gate
- Hide From Screen Capture (Windows) and Hide Character Names, showing your characters as Pilot 1, Pilot 2 and so on, alerts and speech included
- EVE-X import: display names, character name colors and Close All exceptions
- Alerts: Capacitor Empty, Ansiblex Low Capacitor, Fuel Missing, Bubble in Warp Path and, off by default, Stopped Shooting, Attacked by Player and Energy Neutralized
- Hover Border, off by default: its own width, style and color on the thumbnail under the mouse, with a color per character
- Restore Window Size, off by default: a client moved to its saved position also gets its saved window size

### Changed
- Web requests and updates use https only, redirects included, and URL hotkeys no longer upload the clipboard to aDashboard
- Overlay texts start a few pixels in from the thumbnail's edges, with backgrounds at 80% opacity by default
- Windows downloads named -windows-x64-setup.exe and -windows-x64-portable.zip
- Drag ghost outlines label characters like their thumbnails do
- Overlay and panel text drawn with FreeType: smoother edges on see-through backgrounds, same look on Windows and Linux
- Map Panel system names bold by default, and its and the settings window's title bars shorter
- Clicking a text or part on the Appearance previews scrolls to its settings
- Blank thumbnails use the dimmed border color by default
- Closing a client clears its character's exclusion and check mark, like logging out
- Off by default: Check for Updates, character portraits (Show Character Portraits in General) and Auto-Register Protocol Handler, which now removes the handler when turned off
- Bomb Launcher Empty alert is now Out of Charges, for any module that runs out; ECM Jammed also fires when a burst jammer breaks your locks

### Fixed
- Linux on Wayland: a hotkey switches on every press, not every second one
- Taking Damage alert works without a DPS display on
- Live thumbnails come back on their own after Windows restarts DWM, as a graphics driver reset does, instead of staying black
- Thumbnails, borders and drag ghost outlines sized right under mixed display scaling; thumbnails and panels on an unplugged monitor move to the nearest one, then back
- An alert sound every client triggers at once, such as a fleet warp, plays once instead of once per client
- Uninstalling on Windows leaves no protocol handler or startup entry behind
- Settings window stays above thumbnails and panels with Always on Top on, and its upward dropdowns no longer hide options under the title bar
- Thumbnails no longer flash black when Show Live Preview or unique character colors are toggled, and blank ones take a character's unique color at login
- Map Panel kills no longer keep zKillboard's block going by retrying every 30 s, and their ripples animate instead of freezing
- Client List grouped by system no longer reorders systems when a character jumps
- Recording a hotkey stops when the settings window loses focus, rather than keeping hotkeys, Win and Alt+Tab off
- No crash when Windows briefly gives focus to no window
- Apply Opacity to Overlay Texts no longer makes text backgrounds opaque at 100% opacity
- Updates refuse an older signed build posing as a newer release
- Next and Previous Client no longer start over from the first client after a Save or profile switch
- Alert borders keep unique focused colors and no longer stay hidden after a flash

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

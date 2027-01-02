# Changelog

## [Unreleased]

### Added
- Panel Theme: draw the Client List, Alert History, Intel Panel and Map like EVE's own windows, in EVE's font
- Intel Panel: right-click a report, in place of its buttons, to set a destination, show it on the map, copy it or look up its pilots, and rest the mouse on one to peek at its region (Peek on Hover)
- Intel Panel: reports are listed under a heading for each distance, nearest first, in the panel and on the map (Group by Jumps), and the list scrolls through all of the last hour's
- Map Colors: change every color the Map is drawn in, or pick a palette, two of them colorblind, with a preview of what each map setting changes
- Map: Region Layout fits regions shown together into each other's empty space, with lines between them (Region Dividers), spreads them out to fill the map, or keeps them apart
- Map: Range View and Jump Tree, in a system's right-click menu, show every system a ship can jump to or up to 10 gate jumps away, and a Reset View button goes back to one region
- Map: click Sov again to color systems by ADM; a system's tooltip gives its ADM and when its sov hub is vulnerable
- Map: the legend collapses like the other cards, and each stays open or collapsed after a restart
- Click Through for the Map, Intel and Alert History panels, with a hotkey and tray item to pause it, and Hide Background and Buttons to draw just the map over the game
- Windows taskbar: open the Map, Intel Panel, Alert History or settings from the app's right-click menu, and Block Taskbar Peek, on by default, stops client previews hiding the thumbnails
- Mining rate: a green ▲ while it climbs, a green = while it's steady and a red ▼ while a laser is idle, in place of a circle per laser; the Client List can show it in ISK, per hour or per minute
- Hide When Only One Client Is Running: a setting each for the thumbnails, Client List, Map, Intel Panel and Alert History
- Laser Out of Range alert: fires when your ship drifts too far from the rock and its lasers stop
- Settings window: Ctrl+F searches the settings of every tab
- Settings window: the Overview lists every hotkey you've set, and warns when hotkeys are suspended or alerts are muted
- Settings window: the Hotkeys tab shows the keys in use on a keyboard, and thumbnail spaces can be dragged and resized on the Placement tab's picture
- Linux: Preview Frame Rate limits how often thumbnails update, 30 fps by default, for less CPU use
- A one-time notification on a new install that the app is still running in the system tray
- Import Settings: hidden characters, client windows, thumbnail sizes, display names, fonts, alerts, more hotkeys and EVE-O Preview's cycle groups, Plus included

### Changed
- Settings window: a larger, redesigned window with settings in two columns, the search in its title bar and one Simple | Standard | Advanced switch
- Map: a white pin marks each character's system, with a count when there's more than one and their names on hover, replacing Show Character Names; the selected system's ring is white too
- Map: Sov colors are easier to tell apart, each picked to suit the alliance's logo but unlike the others', and alliances with no logo no longer share one color
- Map: gates leaving a constellation or region are dashed, Ansiblex gates are solid arcs, and picking a system already in view no longer moves the map
- Hiding the Intel Panel or Alert History no longer turns it off in the settings
- Settings window: Map & Intel is now two tabs, Map and Intel; Show Past Borders is now Neighboring Systems, Live Stats is Live Data, and Kill Lifetime is Keep Kills For
- Settings window: the Alerts tab's Game Events and Chat Events are now Game Alerts and Chat Alerts
- Settings window: chat alerts are picked from a list, and each says in a sentence what it listens for
- Settings window: ore prices are on the General tab, and Exclude Weapons is on the Taking Damage and Attacked by Player game events
- Settings window: each character, hotkey group, window filter and chat alert has its own remove button on its row
- Settings window: a hotkey group's member list scrolls on its own and shows more characters at once
- Settings window: links go straight to the section they name, Save is dimmed until something changes, and the Placement tab's map is larger and names each thumbnail space
- Hotkeys: keys and mouse buttons have short names in the app's language, such as PgUp, Num 4 and Mouse 4, and Notified Characters is now Alerted Characters
- Thumbnails: All Texts sets every text's font and background, in place of Same for All Texts; changing one text no longer changes the others
- Thumbnails: Incoming DPS and Outgoing DPS each have one switch, in place of Enable Combat Overlays plus their own, and new hotkey groups show as soon as Group Badge is turned on
- Removed Show Connections, the small gate map on thumbnails; they show the system's name instead
- Client List: its colors, rate settings and Hide When No EVE Focus are its own, no longer the thumbnails', and the Setup order is now Custom, set on the Characters tab
- Laser Idle is now Mining Idle: it also fires when every laser stops, such as after a rock runs out, and waits 15 seconds by default instead of 30
- Lower memory use, less CPU while dragging the Map, and on Windows thumbnails appear and hide all at once, no longer one by one
- Log Monitoring: far less CPU use as clients log in and open chat channels, most of all with years of old logs
- Less CPU use while idle, and on Linux also in fights, while mining and when switching clients
- Windows: showing or hiding every thumbnail takes less time
- Windows: faster startup

### Fixed
- Panels and thumbnail spaces moving after a restart when far from the primary monitor, and the Map coming back once closed or hidden (thanks Z4NR34L)
- Map: gate lines and Ansiblex arcs running through systems they don't connect, planned routes not following Ansiblex arcs, and a hidden Map only flashing up when an Intel Panel row is clicked
- Alert History not marking alerts as new if they arrived while it was hidden, and cutting off a merged alert's names in a wide panel
- Intel Panel: reports none of your characters can reach showing as 0 jumps away
- Client List: Group by System headings ignoring the system color settings, Unique Colors included
- Characters are added to the Characters tab as they log in, not only once their thumbnail is moved
- Clients sometimes staying named EVE after logging in, so Add Open Clients and hotkeys missed them until a restart
- Pressing a Client List row, or a thumbnail on Linux, and letting go elsewhere still switching to its client
- A new thumbnail appearing on top of another client's, such as after restarting a client
- The focused border taking an alert's border color with that alert's Show Border off
- Crashes from a very large Thumbnail Size, a border too wide for its thumbnail or a saved position far past any screen
- Quitting waiting for an alert sound to end, and a rare hang on saving settings or quitting while no characters are logged in
- Hotkeys: Suspend Hotkeys undone by a Save or profile switch, keys not working in other programs after recording one, and groups that stop at their ends getting stuck once the last client has closed
- Mining Idle and Mining Stopped going wrong with mining drones out, boosts, long laser cycles or lasers firing out of step
- DPS reading too low, or not showing, early in a fight when enemies miss you
- Simple Mode refusing a Save over a hotkey it hides, and a long refusal message hiding Save or closing the settings window
- Ultra Potato Mode acting on another EVE profile or backup than the one shown, after a refresh or after deleting a backup
- Import Settings skipping many hotkeys, EVE-O Preview's custom colors and Hover Zoom, and what an EVE-X profile shares with Default, and getting EVE-APM alert colors and durations wrong
- Settings window: shrinking until its settings were out of reach, a panel's settings link doing nothing until the mouse moved, and controls with no name for screen readers
- Settings window: a hotkey on a Greek keyboard's accent key showing as a box, and the color picker's Reset button always being in English
- Settings window: opening taller than a small or scaled screen, with Save out of reach, and clicking a thumbnail space on the Placement tab's map not selecting it
- Windows: a client that froze for a moment minimizing itself as soon as you switched to it, with Auto-Minimize on
- Windows: thumbnails and the Client List sometimes staying up with Hide When No EVE Focus on, after you turn to a newly opened program
- Windows: panels and thumbnails covering the tray menu, and the taskbar and hidden tray icons while you use them
- Windows installer: Check for updates at startup couldn't be ticked without Install updates automatically
- Linux: panels covering the tray menu and Plasma's taskbar and menus, and panels and thumbnails covering the settings window on GNOME
- Linux: the Map and the settings window going behind a fullscreen client on Plasma, and the Map losing Always on Top once hidden
- Linux: thumbnails staying solid black for some clients
- Linux: the settings window and the Map showing a generic icon when the app isn't in the application menu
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

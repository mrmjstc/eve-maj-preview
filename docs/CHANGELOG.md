# Changelog

## [Unreleased]

### Added
- Update Now: downloads, verifies and installs a new version, then restarts
- Update Channel setting: Stable, or Dev for test builds between releases
- What's New: the first time settings open after an update, shows the changelog since the last version seen
- Startup splash showing the app logo for 2 seconds
- First run opens the configuration window
- Intel Map: region and New Eden map with live intel, characters, Sov, incursions, storms, jump ranges and search
- Intel Map layers: zKillboard kills, sov timers, Thera & Turnur, Faction Warfare and Ansiblex gates
- Intel Map: kills and jumps over 1h, 24h or 7d from Eve Stars
- Intel Map: Show Route with alternatives
- Intel Map: NPC delta right away with an Eve Stars token
- Intel Map: Scroll Out to New Eden setting; a fast scroll-out stops at the whole region
- Intel Map: Pinned card, with Pin System and Unpin System in a system's right-click menu
- Eve Stars: set destinations from the map
- Chat alerts: keyword and intel alerts for any chat channel, with bundled sounds
- Cloaked Can't Warp game event
- ECM Jammed game event
- Panels: Always on Top, Lock Position, and snapping to each other
- Intel panel: range filter, jump counts, mute, and show on map
- Client List: group by system
- Client List: optional totals line adding up every client's rates
- Mining rate per minute or per hour
- Per-character Hide from Client List setting
- Mining: Auto Refresh for ore prices (never, 1, 7 or 30 days)
- Blank thumbnails: turn off the live preview per profile or per character, with a fill color or a dimmed border color
- Manual placement map shows unsaved thumbnails where they are, and follows them live
- Hide Taskbar Over Clients: taskbar goes behind the active client, even one smaller than the screen
- Block Focus Stealing: a client you switch to keeps focus until you click elsewhere or press Alt
- Performance tab: CPU Priority raises the focused client's priority, lowers background clients' and puts them in efficiency mode
- Per-character Exclude from CPU Priority setting
- Config window controls named for screen readers
- About: Report a bug and Request a feature links
- Client List: alert Chip Color, per alert type and as a default
- Ctrl+click check marks on thumbnails, with style, color and opacity settings
- Ultra Potato Mode: dated backups of EVE settings profiles, with Restore and Delete
- Lock EVE Settings: stops EVE saving settings changes to a profile; Apply and Restore then work with EVE open
- Mining Rate: a circle per fitted laser on thumbnails and the Client List, filled while it cycles

### Changed
- Check for Updates is now Auto-Update, in its own Updates section: installs new versions during the startup splash; off for new installs
- Idle CPU use cut by about 90%: the tick slows to once a second when nothing is happening, and window scans are cheaper
- Configuration window: own title bar, with the profile picker moved to the bottom left
- Profile switches and view-mode changes are a lot faster
- Client List, History and Intel panels redesigned, with collapsible headers and a ⋯ settings menu
- Client List: alerts draw their Show Border and Flash Border round the row instead of tinting it
- Flash Border blinks 6 times, on the focused client's thumbnail too
- Client List: Unique Colors for the active client on by default
- Client List preview follows Order and Group by System
- Panels, map and config window share one look, font, icon set and colours
- Config window: settings regrouped into Clients, Display, Panels, Input, Alerts and App
- Config window: Text Overlays, Client List and Alert History previews edit parts from a list under the preview instead of in popovers
- Config window: font, size and weight share one row
- Config window: preview popovers match the rest of the dialog
- Config window: text boxes take IME and dead-key input
- Notifications are now called alerts
- Log Monitoring is shared by every profile
- Profiles: alert, text overlay and intel settings regrouped by feature; older versions reset them
- Softer default colours for damage, mining and bounty rates
- Taking Damage cooldown defaults to 60 s
- Client List rates show their units, like the thumbnails
- Client List rates have their own switches, independent of the thumbnail overlays
- Client List rate popovers show the averaging, update interval and unit settings shared with thumbnails
- Client List: stat prefixes spaced as on the thumbnails, e.g. "IN: 412"
- ISK shows billions as `b`
- Rate units renamed to m3 Per and ISK Per
- Rate overlays stay hidden until measured, instead of showing ??
- Mining overlay settings moved from the Mining tab into the Mining Rate popovers
- Thumbnail text popovers no longer hide settings behind Advanced Mode
- Hide Thumbnail no longer hides the client list row
- Intel panel: its own font, timestamp and merge settings, no longer the History panel's
- Eve Stars: avoided systems come from your Eve Stars saved list, no longer stored in profiles
- Eve Stars token stored encrypted
- Import Settings: Alert Options is its own section, apart from Thumbnail Appearance
- Systems, Travel Mode jumps and activity readings survive a profile switch
- Startup carries on without log monitoring, or with no windows found, when either fails
- Ultra Potato Mode moved to the Performance tab, shown outside Advanced Mode
- Uses about 30 MB less memory
- Exclusion Cross overlay: a centred X matching the check mark, not corner to corner
- Map's Send To list refreshes on right-click and every 30s
- Right-click submenus overlap their menu, like Windows 11's
- Ultra Potato Mode: Apply on the profile row, disabled while EVE runs; profiles listed by name only
- Thumbnails always hide while drawing a region; setting removed
- Config window: Hotkey Groups moved to Input
- Config window: profile menu sized to its widest item
- Config window: Text Overlays settings drop their text's name header
- Uses less CPU with thumbnails shown, most with many clients
- Log alerts and system changes show about twice as fast: logs are checked every 0.25 s by default, with no slowdown when quiet
- Links show a hand cursor and brighten on hover
- Client List and Alert History previews drop the part name above its settings
- Narrower number boxes for small counts like Columns
- Mining Idle is now Laser Idle: fires when a laser sits idle while another keeps mining; Minimum Cycles removed
- Laser Idle stays quiet for a laser stopped by Crystal Broke, Cargo Full or Asteroid Depleted
- Mining alerts work without a mining rate shown

### Fixed
- Alt+Tab, Alt+Esc and Ctrl+Esc can be recorded as hotkeys
- Showing a thumbnail no longer takes focus from the active client
- Auto-minimize no longer pulls focus back to a client you just left
- A busy client no longer takes focus back from a late second activation request
- Client List no longer highlights rows for alerts with Show Text and Show Border both off
- Client List and Alert History previews outline the whole panel when Panel is selected
- Client List preview: rates line up with pilot names
- Client List preview hides the totals line while Totals is off
- Panel previews show a different unique colour per pilot
- Same system showing different unique colours across thumbnails
- Mining price table starts hidden each time the window opens
- Profile links and hotkeys refuse unknown profile names instead of switching to the default
- Dragged panels stay under the cursor instead of lagging behind
- Thumbnail drags end when another window takes the mouse mid-drag
- Alert types set only in part in a profile keep their own defaults
- A newly opened client no longer leaves auto-hidden thumbnails hidden or counts as the last app
- Game Events hints say held-back alerts still appear in Alert History
- Alert History lists alerts held back by focus, a click or the cooldown
- Tray and link commands no longer fail while a Save or profile switch is applied
- Auto-move still corrects a client that was loading during a profile switch
- Client List updates at once when a setting changes
- Client List: Client 2 sorts before Client 10
- Client List keeps its own position instead of moving the thumbnails' start position
- Region edit hint matches the mode it falls back to
- Config window: a failed Save keeps your edits and stays unsaved, so it can be retried
- Config window: settings search no longer crashes on the panels' Layout sections or with a preview popover open
- Characters tab: selection no longer jumps after Discard
- Placement tab: Thumbnail Spaces card fits all of a space's settings without scrolling
- Hotkeys: non-US keys like AZERTY `<` can be bound
- Saving or switching profile while recording a hotkey no longer leaves the Win key blocked
- Holding a hotkey through a suspend, Save or profile switch no longer re-fires it or leaks its release to the game
- URL hotkeys open only http and https links
- A briefly locked settings file or profile no longer resets settings or stops the app starting
- A failed global settings save no longer corrupts the last-used profile name
- An unreadable profile that can't be backed up is left untouched instead of saved over with defaults
- Profiles: an action whose profile switch fails reports the failure and stops
- Profiles: a rename whose switch fails is undone
- EVE-O Preview import: RWin hotkeys now fire
- Game Events: custom sounds on Fleet Follow and Fleet Regrouped no longer crash the app
- Tray: Minimize and Close Group act on the saved groups, like their hotkeys
- Game Events: Crystal Broke's `{crystal}` no longer ends in "it was fitted with"
- Game Events: Cargo Full alerts once per full hold instead of once per laser
- Thumbnail texts show non-ASCII characters, like Cyrillic chat alerts, instead of garbling them
- Alert History: no stray divider above the inspector's first row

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

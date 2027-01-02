# Configuration Reference

Every setting EVE-Maj Preview reads, by file and JSON key. The config dialog writes all of these; hand-editing is supported.

## Contents

- [Files](#files)
- [Loading rules](#loading-rules)
- [Value formats](#value-formats)
- [Profile](#profile): [top level](#top-level) · [thumbnail](#thumbnail) · [thumbnail.characterNameText](#thumbnailcharacternametext) · [thumbnail.systemNameText](#thumbnailsystemnametext) · [thumbnail.quickGroupBadgeText](#thumbnailquickgroupbadgetext) · [thumbnail.sessionTimerText](#thumbnailsessiontimertext) · [thumbnail.alertText](#thumbnailalerttext) · [thumbnail.combatText](#thumbnailcombattext) · [thumbnail.miningText](#thumbnailminingtext) · [thumbnail.bountyText](#thumbnailbountytext) · [thumbnail.resourcesText](#thumbnailresourcestext) · [thumbnail.pingText](#thumbnailpingtext) · [notifications](#notifications) · [timer](#timer) · [display](#display) · [listView](#listview) · [historyPanel](#historypanel) · [mapPanel](#mappanel) · [mapPanel.colors](#mappanelcolors) · [intelPanel](#intelpanel) · [intel](#intel) · [thumbnailSpaces](#thumbnailspaces) · [snapping](#snapping) · [panelSnapping](#panelsnapping) · [interaction](#interaction) · [exclusion](#exclusion) · [checkMark](#checkmark) · [autoMinimize](#autominimize) · [autoMovePosition](#automoveposition) · [closeAll](#closeall) · [combat](#combat) · [mining](#mining) · [bounty](#bounty) · [resources](#resources) · [ping](#ping) · [travel](#travel) · [hotkeys](#hotkeys) · [hotkeyGroups](#hotkeygroups) · [characters](#characters) · [systemColors](#systemcolors) · [chatAlerts](#chatalerts) · [windowFilters](#windowfilters)
- [Global settings](#global-settings): [chatlog](#chatlog)
- [Command line and protocol](#command-line-and-protocol)

## Files

Paths are relative to the executable's folder on Windows, and to `~/.config/eve-maj-preview` (`$XDG_CONFIG_HOME/eve-maj-preview`) on Linux.

| Path | Contents |
|---|---|
| `profiles\<name>.json` | A profile. `default.json` is created on first run and can't be deleted. |
| `profiles\global.settings.json` | [Global settings](#global-settings), shared by all profiles. |
| `profiles\backup\<unix time>_<name>.json` | Profiles deleted, reset, imported over or backed up by hand, and profiles that failed to parse. Listed in the profile menu's Restore From Backup. |
| `profiles\global.settings.json.<unix time>.bak` | Global settings file that failed to read (after a few retries) or parse. One that can't be moved aside stays in place, and nothing saves over it until the next start. |
| `data\colors.json` | Generated unique system/character colours (64 most recent of each). Written when the last client closes or on exit, but not in a run that couldn't read it. Delete to reassign. |
| `data\character_ids.json` | Character IDs read from log file names. Rebuilt from logs if deleted. |
| `data\portraits\<id>.jpg` | Character portraits, downloaded once while `showPortraits` is on. Delete one to refetch it. |
| `data\maps\<region IDs>.json` | A map worked out for `spreadSystems`, so it shows at once the next time. The 100 saved last are kept. Delete one to work it out again. |
| `data\installer_settings.json` | The installer's Check for Updates and Auto-Update choices (Setup on Windows, `install.sh` on Linux), written on a fresh install as `disableUpdateChecks` and `autoUpdate`. Read in place of global settings only while `profiles\global.settings.json` is missing. |
| `data\logo_colors.json` | The Map's sovereignty colour for each alliance, picked near its logo's, which is downloaded once, and apart from other alliances'. Past 200, alliances no longer holding space are dropped. Delete to pick them all again. |
| `logs\eve-maj.log`, `eve-maj.log.old` | Log, and the previous one. |
| `logs\eve-maj-crash.dmp` | Minidump from the last crash. |

Profile file names: `<name>.json` with no path separators or `:*?"<>|`, not starting with `.`, and not `global.settings.json`. Names created in the dialog are 1–16 characters of letters, digits, space, `-`, `_`.

## Loading rules

- Unknown keys are ignored.
- A missing key takes its default.
- A value of the wrong type or format (bad colour, unknown enum, text for a number) is dropped with a log warning; that setting takes its default. A bad list item is dropped alone; a bad notification type resets only that type.
- A number outside its range is clamped, with a log warning. Fields marked **0 = default** treat `0` as "use the default".
- A file that isn't valid JSON loads as all defaults; the original is kept (see [Files](#files)).
- A profile or the global settings file that another program holds is read again a few times, about half a second in all, before it counts as unreadable.
- Profiles are saved with `null` optionals omitted, colours as 8-digit hex and hotkeys as hex codes.
- `formatVersion` below 3 migrates on load: `display.layoutMode`/`regionX`/`regionY`/`regionWidth`/`regionHeight`/`spacing`/`regionFitOrder`/`regionFitDirection`/`regionFitLimitToThumbnailSize` become an `Everyone` space (enabled only if `layoutMode` was `RegionFit`, with `takesUnassigned` and `takesLoginScreen`); `display.notLoggedInSpace*` becomes a `Login Screen` space ahead of it. Below 2, character `position`s are rescaled from DPI-unaware pixels.
- `formatVersion` below 4 migrates on load: the Client List's and panels' `display` keys move into `listView`, `historyPanel`, `mapPanel` and `intelPanel`, dropping their prefix (`display.mapPanelX` becomes `mapPanel.x`, `display.showMapPanel` becomes `mapPanel.show`, `display.notifInfoPanelX` becomes `historyPanel.x`); a key already in its section wins.
- `formatVersion` below 5 migrates on load: a `listView.activeColor` or `thumbnail.borderColor` still at the old default `0xFFD9A441` is removed, so it follows `accentColor`.
- `formatVersion` below 6 migrates on load: `listView.showIncomingDps`/`showOutgoingDps`/`showMiningRate`/`showBountyRate` stay on only where `combat`/`mining`/`bounty.enabled` was on, and are removed otherwise.
- `formatVersion` below 7 migrates on load: `display.startX`/`startY` are copied into `listView.x`/`y`, which the Client List used to share with the thumbnails' start position.
- `formatVersion` below 8 migrates on load: `thumbnail.notifications` splits, its `position`/`offset_x`/`offset_y`/`font_name`/`font_size`/`font_weight`/`bg_color` going to `thumbnail.alertText` and the rest to `notifications`; `combat`'s, `mining`'s, `bounty`'s, `resources`' and `ping`'s text settings move to `thumbnail.combatText`, `miningText`, `bountyText`, `resourcesText` and `pingText`, `enabled` becoming `shown`; `mapPanel.intelShrinkSec`/`intelShowClear` move to `intel.shrinkSec`/`showClear`, and `historyPanel`'s `fontName`/`fontSize`/`fontWeight`/`showTimestamp`/`mergeEnabled`/`mergeWindowSec` are copied into `intelPanel`; a key already in its new section wins.
- `formatVersion` below 9 migrates on load: the snake_case keys of `thumbnail`'s rate and alert texts, `combat`, `mining`, `bounty`, `resources`, `ping`, `travel`, `notifications`, `chatAlerts` and `windowFilters` become camelCase (`type_configs` becomes `typeConfigs`), and `m3RateUnit`, `iskRateUnit`, `thresholdMode` and a chat alert's `kind` are capitalized (`minute` becomes `Minute`).
- `formatVersion` below 10 migrates on load: the `position`, `offsetX`, `offsetY`, `fontName`, `fontSize`, `fontWeight` and `bgColor` of `thumbnail`'s alert, mining, bounty, resources and ping texts move into their `style`; `combatText`'s `incoming`- and `outgoing`-prefixed keys move into `incoming` and `outgoing` without the prefix, their style keys into `style`, and `showIncoming`/`showOutgoing` become their `shown`.
- `formatVersion` below 11 migrates on load: `thumbnail`'s `characterName`-, `systemName`-, `quickGroupBadge`- and `sessionTimer`-prefixed keys move into `characterNameText`, `systemNameText`, `quickGroupBadgeText` and `sessionTimerText` without the prefix, their style keys into `style`; `showCharacterName` and the like become `shown`, and `useUniqueCharacterNameColors`/`useUniqueSystemColors` become `usesUniqueColors`.
- `formatVersion` below 12 migrates on load: `thumbnail.miningText.showLasers` becomes `showTrend` and `listView.showMiningLasers` becomes `showMiningTrend`; a `mining.idleAlertWindowSeconds` still at the old default `30` is removed, so it takes the new one.
- `formatVersion` below 13 migrates on load: `thumbnail.combatText.shown` is removed; `incoming.shown` and `outgoing.shown` stay on only where it was on too.
- `formatVersion` below 14 migrates on load: `listView.activeColor` is copied to `mapPanel.activeClientColor`; then, with `ThumbnailsAndList`, `listView` takes the `thumbnail` settings it used to follow: `borderColor` and `useUniqueCharacterBorderColors` for its active colour, `systemNameText`'s `color` and `usesUniqueColors`, `hideWhenNoEveFocus` and `hideDebounceMs`.
- `formatVersion` below 15 migrates on load: `combat`, `mining` and `bounty`'s `windowSeconds`, `updateIntervalMs`, `m3RateUnit` and `iskRateUnit` are copied to `listView`'s own, such as `dpsWindowSeconds` and `miningM3RateUnit`.
- `formatVersion` below 16 migrates on load: a `mapPanel.colors.selectionRingColor` still at the old default `0xFFE8E6E1` is removed, so it takes the new one.
- A profile with `thumbnailSpaces` but no `display.placementMode` gets `ThumbnailSpaces` if any space is enabled.

## Value formats

| Format | Syntax |
|---|---|
| **colour** | `"0xAARRGGBB"`. Also accepted: `0X`, `#`, or no prefix. Six digits read as alpha `00`. Text colours ignore alpha (always opaque); borders, backgrounds and the exclusion overlay use it, so a 6-digit colour there is invisible. |
| **keys** | A key name (`"F9"`), a combo (`"Ctrl+Alt+F9"`), a hex code (`"0x278"`), an array of up to 3 of these (any one triggers), or `null`/omitted for unbound. Saved back as hex: low byte = virtual key, bits 8–11 = modifiers (Alt `0x1`, Ctrl `0x2`, Shift `0x4`, Win `0x8`). Punctuation names in a profile are US-layout keys, plus `<` and `!` for the keys it lacks, so use a hex code for others; the dialog shows and takes these keys by what they type on the current layout. Unreadable keys are skipped with a warning; extra keys past 3 and duplicates are dropped. |
| **position** | `TopLeft` `TopCenter` `TopRight` `LeftCenter` `Center` `RightCenter` `BottomLeft` `BottomCenter` `BottomRight` |
| **weight** | `Regular` `Bold` `Italic` `BoldItalic` |
| **font size** | 6–72 |
| **offset** | Pixels from the anchor, −500–500 |
| **opacity** | 51–255 (255 = opaque) |
| **text style** | An object: `position` (position), `offsetX` and `offsetY` (offset; by default 5 px in from each edge the position touches, plus any offset its table gives), `fontName` (default `"Geist"`), `fontSize` (font size, default `12`), `fontWeight` (weight, default `Regular`) `bgColor` (colour, default `0xCC000000`) and `bgCornerRadius` (0–50 px, default `4`; corners touching the thumbnail's edges stay square). A text's table gives its own default place, which a `style` saved in part keeps. |
| **pixels** | Logical (96 DPI) pixels, scaled per monitor. Saved screen positions: −32768–32767. |

**Key names** (case-insensitive): `F1`–`F24`, `A`–`Z`, `0`–`9`, `Numpad0`–`Numpad9`, `NumpadAdd` `NumpadSubtract` `NumpadMultiply` `NumpadDivide` `NumpadDecimal`, `Left` `Right` `Up` `Down`, `PageUp` `PageDown` `Home` `End` `Insert` `Delete`, `Space` `Tab` `Enter` `Backspace` `Pause` `CapsLock` `NumLock` `ScrollLock` `PrintScreen` `Menu`, `;` `=` `,` `-` `.` `/` `` ` `` `[` `\` `]` `'` (shifted forms `:` `<` `_` `>` `?` `~` `{` `|` `}` `"` also accepted), `VolumeMute` `VolumeDown` `VolumeUp` `MediaNext` `MediaPrevious` `MediaStop` `MediaPlayPause`, `MButton` `XButton1` `XButton2` `WheelUp` `WheelDown`, and bare `Ctrl` `Alt` `Shift` `Win` as the trigger key. The dialog shows keys by short names in the app's language (PgUp, Mouse 4) and takes those as well as these when one is typed in; a profile takes only these.

**Modifiers**: `Ctrl`/`Control`, `Alt`, `Shift`, `Win`/`LWin`/`RWin`. A modifier can't also be the trigger (`Shift+Shift` is rejected).

## Profile

### Top level

| Key | Type | Default | Notes |
|---|---|---|---|
| `app` | string | `"eve-maj-preview"` | Rewritten on save. |
| `formatVersion` | int | `16` | Read only to migrate; rewritten on save. |
| `accentColor` | colour | `0xFFD9A441` | This profile's accent: the config dialog, the panels, and the unset `listView.activeColor` and `thumbnail.borderColor`. |
| `panelTheme` | enum | `EveMaj` | `Eve` draws the Client List, History, Intel and Map panels and their menus like EVE's own windows: its font in place of each panel's `fontName` (sizes and weights still apply), and its shades for colours still at their defaults and for the panels' accent. |

Sections: `thumbnail`, `notifications`, `timer`, `display`, `listView`, `historyPanel`, `mapPanel`, `intelPanel`, `intel`, `snapping`, `panelSnapping`, `interaction`, `autoMinimize`, `autoMovePosition`, `exclusion`, `checkMark`, `closeAll`, `combat`, `mining`, `bounty`, `resources`, `ping`, `travel`, `hotkeys` (objects); `windowFilters`, `characters`, `systemColors`, `chatAlerts`, `hotkeyGroups`, `thumbnailSpaces` (arrays).

### thumbnail

**Size and visibility**

| Key | Type | Default | Range / values | Notes |
|---|---|---|---|---|
| `width` | int | `282` | 50–3840 | |
| `height` | int | `158` | 50–2160 | |
| `showLivePreview` | bool | `true` | | Off skips the live preview: a plain fill (`blankThumbnailColor`, or `blankDimsBorder`'s) under the overlay, and no hover zoom. Overridden per character by `characters[].preview`. |
| `previewFrameRate` | int | `30` | 1–60 | Most times a second live previews update, the hover zoom's included; hidden thumbnails update once a second. Linux only: the settings window hides it on Windows, where DWM draws them. |
| `blankThumbnailColor` | colour | `0xFF000000` | | Fill of a thumbnail without a live preview; alpha ignored. |
| `blankDimsBorder` | bool | `true` | | Fill with a dark shade (25%) of each character's focused border colour instead of `blankThumbnailColor`. |
| `thumbnailOpacity` | int | `255` | opacity | Overridden per character by `characters[].opacity`. |
| `applyOpacityToOverlayTexts` | bool | `true` | | Below 100% opacity, opacity also applies to texts, text backgrounds and borders. |
| `activeThumbnailHidden` | bool | `false` | | Hide the focused client's thumbnail. |
| `hideWhenOneClient` | bool | `false` | | Hide all thumbnails while fewer than two clients run; one at the login screen, or a window filter's window, counts. The visibility toggle shows them until a second has opened. |
| `hideWhenNoEveFocus` | bool | `false` | | Hide all thumbnails while no EVE client has focus. |
| `hideDebounceMs` | int | `500` | 0–5000 | Delay before hiding. |
| `showText` | bool | `true` | | Master switch for every text overlay. |

**Borders**

| Key | Type | Default | Range / values |
|---|---|---|---|
| `showBorderWhenFocused` | bool | `true` | |
| `borderWidth` | int | `2` | 1–50 |
| `borderColor` | colour? | `null` | `null` = `accentColor`. |
| `borderStyle` | enum | `Solid` | `Solid` `Dashed` `Dotted` `Double` `DiagonalHatch` `DashDot` `CornerBrackets` |
| `showBorderWhenInactive` | bool | `false` | |
| `inactiveBorderWidth` | int | `2` | 1–50 |
| `inactiveBorderColor` | colour | `0xFF606060` | |
| `inactiveBorderStyle` | enum | `Solid` | as `borderStyle` |
| `showBorderWhenHovered` | bool | `false` | Replaces the inactive border on the thumbnail under the mouse, and the focused one only while `showBorderWhenFocused` is off; not a drag's or an alert's own colour or flash, nor while click-through. |
| `hoverBorderWidth` | int | `2` | 1–50 |
| `hoverBorderColor` | colour | `0xFFFFFFFF` | |
| `hoverBorderStyle` | enum | `Solid` | as `borderStyle` |
| `useUniqueCharacterBorderColors` | bool | `false` | Generated per-character focused border colour. `characters[].borderColors.activeBorderColor` wins. |

**Exclusion overlay**: drawn on characters excluded from cycling.

| Key | Type | Default | Values |
|---|---|---|---|
| `exclusionOverlayStyle` | enum | `X` | `X` (centred cross, matching the check mark), `DiagonalSlash` (one band), `DiagonalHatch` (45° stripes), `Checkerboard`, `SolidTint` (whole thumbnail), `CircleSlash` (no-entry sign), `None` |
| `exclusionOverlayColor` | colour | `0x33A62222` | |

**Check mark overlay**: drawn on characters given a check mark.

| Key | Type | Default | Values |
|---|---|---|---|
| `checkMarkOverlayStyle` | enum | `Check` | `Check` (centred), `CircleCheck` (in a ring), `CornerCheck` (small, top-right), `SolidTint` (whole thumbnail), `None` |
| `checkMarkOverlayColor` | colour | `0x332EB84D` | |

**Per-state overrides**: `active`, `inactive`, `alert`, `minimized`, `dragging`. Not shown in the dialog. Each is an object; an omitted or `null` field falls back to the base setting.

| Key | Type | Notes |
|---|---|---|
| `borderWidth` | int | 1–50 |
| `borderColor` | colour | |
| `borderStyle` | enum | as `borderStyle` |
| `textColor` | colour | Character name colour. Generated/per-character colours win. |
| `textBgColor` | colour | Background of every text overlay. |
| `showBorder` | bool | |
| `showThumbnail` | bool | Default `true`; `active` defaults to `null` (follows `activeThumbnailHidden`). |

### thumbnail.characterNameText

The character's name, or its `characters[].displayName`.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `shown` | bool | `true` | | |
| `color` | colour | `0x00FFFFFF` | | |
| `usesUniqueColors` | bool | `false` | | Generated per-character colour. `characters[].nameColor` wins. |
| `style` | text style | `TopLeft` | | |

### thumbnail.systemNameText

The character's system (needs chatlog monitoring).

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `shown` | bool | `false` | | |
| `color` | colour | `0x00FFFFFF` | | |
| `usesUniqueColors` | bool | `false` | | Generated colour for systems without a `systemColors` entry. |
| `style` | text style | `BottomLeft` | | |

### thumbnail.quickGroupBadgeText

Names of the character's hotkey groups that have `showBadge` (unnamed groups show their 1-based number).

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `shown` | bool | `false` | | |
| `color` | colour | `0xFF44FF44` | | |
| `style` | text style | `RightCenter` | | |

### thumbnail.sessionTimerText

Time logged in, as `42m` or `3h 07m`; resets on logout. A character already logged in at startup counts from its gamelog's session start (with chatlog monitoring) or from when the app first saw it.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `shown` | bool | `false` | | |
| `color` | colour | `0x00FFFFFF` | | |
| `style` | text style | `RightCenter`, `offsetY` `-24` | | |

### thumbnail.alertText

Where and how thumbnails draw their alerts; what an alert says and its colour are in [notifications](#notifications).

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `style` | text style | `Center` | | |

### thumbnail.combatText

The thumbnails' incoming and outgoing DPS texts; what's measured is in [combat](#combat).

**Each DPS text**: `incoming`, `outgoing`.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `shown` | bool | `false` | | |
| `showPrefix` | bool | `true` | | `IN:` and `OUT:` |
| `color` | colour | `0xFFE05A4E`, `0xFF68CA6B` | | |
| `style` | text style | `TopCenter`; outgoing's `offsetY` `24` | | Outgoing sits below incoming. |

### thumbnail.miningText

The thumbnails' mining rate text; what's measured, and the rates' units, are in [mining](#mining).

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `shown` | bool | `false` | | |
| `showIskRate` | bool | `true` | | Second line, priced from the [ore table](#global-settings). |
| `showTrend` | bool | `true` | | A green `▲` or `=` or a red `▼` after the m³ rate, on its line; see [mining](#mining). |
| `showPrefix` | bool | `true` | | `M:` |
| `color` | colour | `0xFF7E98E7` | | |
| `style` | text style | `BottomRight` | | |

### thumbnail.bountyText

The thumbnails' bounty rate text; what's measured, and the rate's unit, are in [bounty](#bounty).

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `shown` | bool | `false` | | |
| `showPrefix` | bool | `true` | | `ISK:` |
| `color` | colour | `0xFFE1C747` | | |
| `style` | text style | `TopRight` | | |

### thumbnail.resourcesText

The thumbnails' CPU / RAM / VRAM text; how often it's sampled is in [resources](#resources).

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `shown` | bool | `false` | | |
| `showCpu` | bool | `true` | | `GetProcessTimes`, normalised to all logical cores, 0–100 %. First sample reads 0 %. |
| `showRam` | bool | `true` | | Working set, MB. |
| `showVram` | bool | `true` | | Dedicated GPU memory, MB, via the "GPU Process Memory" perf counter. Omitted when unavailable. |
| `color` | colour | `0xFFFFFFFF` | | |
| `style` | text style | `LeftCenter` | | |

### thumbnail.pingText

The thumbnails' ping text; how often it's measured is in [ping](#ping).

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `shown` | bool | `false` | | |
| `color` | colour | `0xFFFFFFFF` | | |
| `style` | text style | `RightCenter`, `offsetY` `24` | | |

### notifications

Alerts, from game and chat logs (needs [chatlog](#chatlog)) and from your own actions: on thumbnails, in the Client List and in Alert History.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `enabled` | bool | `true` | | Every alert. Client List also needs `listView.showNotifications`. |
| `color` | colour | `0xFFFFFFFF` | | Text colour for types without `textColor`, on thumbnails and in the History and Intel panels. |
| `suppressClickDurationMs` | int | `2000` | 0–60000 | Window for `suppressWhenClicked`. |
| `ttsVolume` | int | `100` | 0–100 | |
| `ttsRate` | int | `0` | −10–10 | SAPI rate. |
| `ttsSpeakCharacterName` | bool | `true` | | Prefix speech with `"<character>, "`. |
| `ttsUseDisplayName` | bool | `false` | | Speak `displayName` instead, when set. |
| `ttsMaxWaiting` | int | `3` | 1–10 | Spoken alerts waiting behind the one speaking; past it the oldest waiting one is dropped. |
| `notifiedCycleRetentionSeconds` | int | `30` | 5–600 | How long a notified character stays in the `hotkeyCycleNotified` queue; renotifying resets it. |
| `typeConfigs` | object | | | One object per type name below. |

**`typeConfigs.<Type>`**

A key left out takes that type's own default.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `enabled` | bool | `true`; `false` for `MiningCompression`, `AttackedByPlayer`, `EnergyNeutralized`, `StoppedShooting` and `Docking` | | |
| `showText` | bool | `true` | | Show the text on thumbnails and the client list. Off keeps the border, sound, speech and history entry. |
| `durationMs` | int | `10000`; `3000` for user-action types | 0–60000 | |
| `throttleMs` | int | `10000`; `60000` for `TakingDamage`, `AttackedByPlayer` and `EnergyNeutralized`; `0` for user-action and Chat types | 0–300000 | Per thumbnail, from the last one shown. `0` = off. Repeats are still listed in Alert History. |
| `suppressWhenFocused` | bool | `false` | | Skip while that client has focus. Still listed in Alert History. |
| `suppressWhenClicked` | bool | `false` | | Skip for `suppressClickDurationMs` after clicking the thumbnail. Still listed in Alert History. |
| `showHiddenThumbnail` | bool | `false` | | Show a thumbnail hidden by an auto-hide or the visibility toggle while active. `hideThumbnail` still wins. |
| `showBorder` | bool | `false` | | Draw the alert border, on the thumbnail and round its Client List row. |
| `flashBorder` | bool | `false` | | Blink the border 6× (150 ms phases) first, even on the focused client. Needs `showBorder`. |
| `borderColor` | colour? | `null` | | `null` = `alert` state / `borderColor`. |
| `textColor` | colour? | `null` | | `null` = `color` (thumbnails) / `listView.notificationColor` (Client List). |
| `chipColor` | colour? | `null` | | Behind the text on the Client List row. `null` = `listView.notificationChipColor`. |
| `colorSystemName` | bool | `false` | | Chat intel only: draw the system in its usual name colour when the text starts with it. |
| `ttsEnabled` | bool | `false` | | Speak it. No global switch. |
| `soundEnabled` | bool | `false` | | Play `soundPath`. No global switch. The same file queued again within 2 s is skipped, so an event every client logs plays once. |
| `soundPath` | string? | `null` | | Absolute path to `.wav` or `.mp3`. Bundled sounds are in `sounds\` next to the exe. |
| `soundVolume` | int | `100` | 0–100 | |
| `customText` | string? | `null` | | Replaces built-in text (shown and spoken). Supports placeholders and `\n` (max 3 lines; one line in lists). Falls back to built-in if a used placeholder has no value. |
| `customTextAlt` | string? | `null` | | `customText` for the type's second state (see table). |

**Types**: user-action types are marked **U**; types shown on every client are marked **all**.

| Type | Category | Fires on | Placeholders | Alt state |
|---|---|---|---|---|
| `FleetInvite` | Fleet | Fleet invite | `{pilot}` | |
| `FleetFollow` | Fleet | Fleet follow command | `{leader}` | |
| `FleetRegroup` | Fleet | Fleet regroup command | `{leader}` | |
| `FleetDisband` | Fleet | Fleet disbanded | | |
| `MiningCompression` | Mining | Compression done | `{ore}`, `{result}` | |
| `AsteroidDepleted` | Mining | Asteroid depleted | `{module}` | |
| `MiningIdle` | Mining | See [mining](#mining) | | |
| `MiningStopped` | Mining | See [mining](#mining) | | |
| `CargoFull` | Mining | `Ship's cargo hold is full`, then not again until ore goes in or is compressed | `{module}` | |
| `CrystalBroke` | Mining | Mining crystal depleted | `{module}`, `{crystal}` | |
| `LaserOutOfRange` | Mining | A mining laser stopped because the ship strayed beyond its range | `{module}` | |
| `TakingDamage` | Combat | See [combat](#combat) | | |
| `AttackedByPlayer` | Combat | See [combat](#combat) | `{attacker}` | |
| `EnergyNeutralized` | Combat | A neut or nosferatu used on you, by a player or an NPC, even one that drained 0 GJ | `{attacker}` | |
| `StoppedShooting` | Combat | See [combat](#combat) | | |
| `WarpScrambled` | Combat | Scram landed on you | `{attacker}` | |
| `WarpDisrupted` | Combat | Point landed on you | `{attacker}` | |
| `EcmJammed` | Combat | ECM jammed you, or a burst jammer broke your locks | `{attacker}`, `{module}` | |
| `Decloak` | Combat | Decloaked by proximity | `{object}` | |
| `ObservatoryDecloak` | Combat | Decloaked by Mobile Observatory | | |
| `CloakFailed` | Combat | Cloak failed (too close) | | |
| `OutOfCharges` | Combat | A module out of charges: launchers, cap boosters, probe launchers | `{module}` | |
| `CapacitorEmpty` | Combat | Too little capacitor for a module or a jump drive | `{module}` | |
| `FuelMissing` | Combat | Too little fuel for a module, like an Industrial Core's Heavy Water, or for a jump | `{module}`, `{fuel}` | |
| `SelfDestruct` | Combat | Self-destruct started | | aborted |
| `WarpBubble` | Combat | Caught in a warp disruption field | `{object}` | |
| `WarpPathBubble` | Combat | Warp refused as a bubble lies across its path | `{object}` | |
| `Docking` | Navigation | Action blocked while docking | | |
| `AutopilotReached` | Navigation | Waypoint reached | | |
| `AutopilotApproaching` | Navigation | Autopilot approaching | | |
| `JumpRange` | Navigation | Too far from gate | | |
| `AggressionCantJump` | Navigation | Gate refuses jump (aggression) | | |
| `CloakedCantWarp` | Navigation | Warp refused while cloaked | | |
| `AnsiblexLowCapacitor` | Navigation | An Ansiblex gate too low on its own capacitor to jump you | | |
| `ConduitJump` | Navigation | Conduit Field jump | `{system}` | |
| `JumpCloning` | Navigation | Clone jump | | |
| `SystemChange` | Navigation | New solar system | `{system}` | |
| `TravelLeftBehind` | Navigation | See [travel](#travel) | `{system}`, `{group_system}` | |
| `ChatIntel` | Chat | An intel rule matched; see [chatAlerts](#chatalerts) | `{system}`, `{jumps}`, `{pilot}`, `{channel}`, `{message}` | |
| `ChatKeyword` | Chat | A keyword rule matched; see [chatAlerts](#chatalerts) | `{keyword}`, `{pilot}`, `{channel}`, `{message}` | |
| `ConversationInvite` | General | Conversation invite | `{pilot}` | |
| `GroupMembership` | General | **U** Group assign key | `{group}` | removed |
| `CycleExclusion` | General | **U** Exclusion toggled | | included |
| `HotkeySuspend` | General | **U**, **all** Hotkeys suspended | | resumed |
| `ProfileSwitch` | General | **U**, **all** Profile loaded | `{profile}` | |
| `AutoMinimizeToggle` | General | **U**, **all** Auto-minimize toggled | | off |
| `SavedPositionMove` | General | **U** Moved by `hotkeyMoveToSavedPositions` | | |
| `Generic` | General | Other game events | `{message}` | |

Every type except `HotkeySuspend`, `ProfileSwitch` and `AutoMinimizeToggle` also has `{character}`. Placeholder names are case-insensitive; unknown ones are left as typed. Category drives the Alert History filters. A chat alert looks and sounds as its rule's `alert` says; `typeConfigs.ChatIntel` and `ChatKeyword` are used only if that rule has since been removed, and the dialog doesn't show them.

### timer

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `scanIntervalMs` | int | `50` | 50–1000 | Main tick, for 2 s after input or a client event and while something is still changing; otherwise 1 s. |

### display

| Key | Type | Default | Range / values | Notes |
|---|---|---|---|---|
| `placementMode` | enum | `Manual` | `Manual` `ThumbnailSpaces` | `Manual` ignores `thumbnailSpaces`. |
| `viewMode` | enum | `Thumbnails` | `Thumbnails` `ClientList` `ThumbnailsAndList` `Nothing` | `ThumbnailsAndList`: both at once. `Nothing`: no visuals; tracking, hotkeys, alerts still run. |
| `startX`, `startY` | int | `10` | screen | Spawn point for thumbnails with no saved position. Monitor-relative when `monitorIndex` is set. |
| `newThumbnailSpacing` | int | `10` | 0–200 | Horizontal gap when lining up new thumbnails from `startX`/`startY`. |
| `monitorIndex` | int? | `null` | 0–9 | `null` = absolute coordinates. |
| `useMonitorWorkArea` | bool | `true` | | Exclude the taskbar. |
| `honorSavedPositions` | bool | `true` | | Use `characters[].position`. |

### listView

The Client List (`viewMode: ClientList` or `ThumbnailsAndList`): one row per client; click activates, Shift+click toggles exclusion, drag the header to move. Its settings are its own in every view mode, apart from the `thumbnail` ones; only per-character colours, display names and `systemColors` are shared. The visibility toggle hides and shows it together with the thumbnails. With `ClientList`, the History, Intel and Map panels colour names by its `useUnique…NameColors`, `useUniqueSystemColors` and `systemNameColor`; in every other view mode they follow the thumbnails'.

| Key | Type | Default | Range / values | Notes |
|---|---|---|---|---|
| `x`, `y` | int | `10`, `10` | screen | Saved when dragged while `rememberPosition` is on. One that leaves less than a 50 px square of the panel on every monitor is shown on the nearest monitor instead and stays saved, so it goes back once that monitor is. |
| `order` | enum | `ConfiguredCharacters` | `ConfiguredCharacters` `Tracked` `Alphabetical` | Custom, Found and A–Z. `ConfiguredCharacters` is `characters` order, with login screens last. Also set from the header's ⋯ menu. |
| `collapsed` | bool | `false` | | Folded to its header, by its chevron or a double-click; the header then shows the active client and any alerts. |
| `groupBySystem` | bool | `false` | | Rows under a heading per system, systems in the order of their first row. Also set from the header's ⋯ menu. |
| `lockPosition` | bool | `false` | | The header no longer drags the list. Also set from the header's ⋯ menu. |
| `rememberPosition` | bool | `true` | | |
| `alwaysOnTop` | bool | `true` | | Keep the list above other windows, game clients included. Also the header's pin. |
| `opacity` | int | `255` | opacity | |
| `columns` | int | `1` | 1–6 | |
| `columnWidth` | int | `230` | 120–500 | |
| `fontName` | string | `"Geist"` | | Rows only; right-hand and stats text are 2 px smaller. The header's font comes from `panelTheme`. |
| `fontSize` | int | `12` | font size | |
| `fontWeight` | enum | `Regular` | weight | |
| `indicatorStyle` | enum | `Dot` | `Dot` `Square` `None` | |
| `showSystemName` | bool | `true` | | |
| `showSystemSecurity` | bool | `false` | | The system's security beside its name, in EVE's colours. |
| `systemNameColor` | colour | `0xFF8B8F96` | | Also colours the headings while `groupBySystem` is on. |
| `useUniqueSystemColors` | bool | `false` | | As above. |
| `useUniqueCharacterNameColors` | bool | `false` | | Character's generated colour for its name. |
| `activeColor` | colour? | `null` | | Active row's dot, tint and name; `null` = `accentColor`. |
| `useUniqueActiveColors` | bool | `true` | | Character's generated colour as its active colour. |
| `showNotifications` | bool | `true` | | |
| `notificationColor` | colour | `0xFFFFFFFF` | | For types without `textColor`. |
| `notificationChipColor` | colour? | `null` | | For types without `chipColor`. `null` = a shade of the border colour. |
| `showIncomingDps`, `showOutgoingDps`, `showMiningRate`, `showBountyRate` | bool | `false` | | Independent of the thumbnails' texts (`thumbnail.miningText.shown` and the like). While any shows, every row keeps a second line for them under its name. |
| `showIncomingPrefix`, `showOutgoingPrefix`, `showMiningPrefix`, `showBountyPrefix` | bool | `true` | | `IN: `, `OUT: `, `M: `, `ISK: `, as on the thumbnails. |
| `miningMeasure` | enum | `Volume` | `Volume` `Isk` | The mining rate in m³, or in ISK priced from the [ore table](#global-settings), per `miningM3RateUnit` or `miningIskRateUnit`. |
| `miningM3RateUnit`, `miningIskRateUnit`, `bountyIskRateUnit` | enum | `Hour` | `Hour` `Minute` | Each rate's period. |
| `showMiningTrend` | bool | `true` | | A green `▲` or `=` or a red `▼` after the mining rate, as on the thumbnails. |
| `incomingDpsColor` | colour | `0xFFE05A4E` | | |
| `outgoingDpsColor` | colour | `0xFF68CA6B` | | |
| `miningRateColor` | colour | `0xFF7E98E7` | | |
| `bountyRateColor` | colour | `0xFFE1C747` | | |
| `dpsWindowSeconds`, `miningWindowSeconds`, `bountyWindowSeconds` | int | `60`, `60`, `1200` | 5–600, 30–3600, 60–3600 | **0 = default.** The time each rate, and mining's trend, is averaged over, as in [combat](#combat), [mining](#mining) and [bounty](#bounty). |
| `dpsUpdateIntervalMs`, `miningUpdateIntervalMs`, `bountyUpdateIntervalMs` | int | `1000` | 1000–10000 | How often each rate is refreshed. |
| `showTotals` | bool | `false` | | A line under the rows adding up their shown rates. |
| `hideWhenOneClient` | bool | `false` | | As `thumbnail.hideWhenOneClient`. |
| `hideWhenNoEveFocus` | bool | `false` | | |
| `hideDebounceMs` | int | `500` | 0–5000 | |

### historyPanel

The Alert History panel: recent alerts from all characters. Also toggled from the tray.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `show` | bool | `false` | | Turns the panel on. Showing it from the tray or a hotkey turns this on too. |
| `hidden` | bool | `false` | | Set by hiding the panel from the tray, a hotkey or its ⋯ menu, which leaves `show` on. The tray, a hotkey or turning the panel off and on again shows it. |
| `x`, `y` | int | `10`, `250` | screen | A place off every monitor is handled as [listView](#listview)'s is. |
| `width` | int | `300` | 100–3840 | |
| `height` | int | `400` | 60–2160 | |
| `collapsed` | bool | `false` | | Folded to its header, by its chevron or a double-click; the header then shows the newest row. |
| `lockPosition` | bool | `false` | | The header no longer drags the panel. Also set from the header's ⋯ menu. |
| `rememberPosition` | bool | `true` | | Save position on drag. |
| `alwaysOnTop` | bool | `true` | | Keep the panel above other windows, game clients included. Also the header's pin. |
| `hideWhenNoCharacters` | bool | `true` | | |
| `hideWhenOneClient` | bool | `false` | | Hide while fewer than two clients run, as `thumbnail.hideWhenOneClient`. The tray toggle or hotkey shows it until a second has opened. |
| `hideWhenNoEveFocus` | bool | `false` | | Hide while no EVE client has focus; this app's own windows count as focus. The tray toggle or hotkey shows it until EVE next has focus. |
| `hideDebounceMs` | int | `500` | 0–5000 | Delay before hiding. |
| `opacity` | int | `255` | opacity | |
| `clickThrough` | bool | `false` | | The mouse goes to whatever is beneath the panel, so its buttons and dragging stop working. `hotkeys.hotkeyTogglePanelClickThrough` or the tray pauses it. |
| `fontName` | string | `"Geist"` | | |
| `fontSize` | int | `12` | font size | |
| `fontWeight` | enum | `Regular` | weight | |
| `maxRows` | int | `15` | 1–30 | |
| `showTimestamp` | bool | `false` | | |
| `mergeEnabled` | bool | `false` | | Merge identical back-to-back notifications into one row marked `×N`; click it to list the characters. |
| `mergeWindowSec` | int | `10` | 1–300 | Max gap to merge. |
| `showCategoryFilters` | bool | `true` | | Chips above the rows, one per category with its count. |
| `showFleet`, `showMining`, `showCombat`, `showNavigation`, `showChat`, `showGeneral` | bool | `true` | | Category filters. |

### mapPanel

The Map: a schematic of one region, or up to four side by side (Ctrl+click a region or an exit to add it), with live stats, client positions and chat intel. Its Layers button turns each overlay on and off; clicking Kills, NPC or Sov in the metric bar again switches to Pods, NPC delta or ADM. Also toggled from the tray.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `show` | bool | `false` | | Turns the map on. Showing it from the tray or a hotkey turns this on too. |
| `hidden` | bool | `false` | | Set by closing the map's window, or hiding it from the tray or a hotkey, which leaves `show` on. The tray, a hotkey, an Intel Panel row or turning the map off and on again shows it. |
| `x`, `y` | int | `330`, `60` | screen | A place off every monitor is handled as [listView](#listview)'s is. |
| `width` | int | `760` | 520–3840 | Inside the window's frame. Saved when the window is resized. |
| `height` | int | `600` | 374–2160 | Inside the window's frame, title bar included. Saved when the window is resized. |
| `alwaysOnTop` | bool | `true` | | Keep the window above others, game clients included. |
| `aboveOverlays` | bool | `true` | | With `alwaysOnTop`, keep the window over the thumbnails and other panels too. Windows only. |
| `lockPosition` | bool | `false` | | Its title bar no longer drags the window. |
| `rememberPosition` | bool | `true` | | Save position on drag. |
| `hideWhenNoCharacters` | bool | `false` | | |
| `hideWhenOneClient` | bool | `false` | | As `historyPanel.hideWhenOneClient`. |
| `hideWhenNoEveFocus` | bool | `false` | | As `historyPanel.hideWhenNoEveFocus`. |
| `hideDebounceMs` | int | `500` | 0–5000 | Delay before hiding. |
| `opacity` | int | `255` | opacity | |
| `clickThrough` | bool | `false` | | As `historyPanel.clickThrough`. Meanwhile the map is a borderless window with no taskbar button. |
| `mapOnly` | bool | `false` | | While `clickThrough` is on and not paused, draws only what's on the map (systems, gates, names, intel, characters and whatever the show settings add), without the background, buttons, legends and lists. |
| `fontName` | string | `"Geist"` | | Names on the map only. Its cards, buttons and tooltips take their font and colours from `panelTheme`. |
| `fontSize` | int | `12` | font size | Names on the map only. |
| `fontWeight` | enum | `Bold` | weight | Names on the map only. |
| `regionId` | int | `10000002` | | The first region shown, by CCP's ID; The Forge by default. Set by picking a region. |
| `extraRegionId1` … `3` | int | `0` | | Further regions shown beside it, by CCP's ID; `0` for none. Set by Ctrl+clicking a region or an exit. |
| `compactMaps` | bool | `true` | | Fit regions shown together into each other's empty space, so they're drawn larger with shorter lines between them. Off, each keeps a box of its own, well apart from the others. |
| `spreadSystems` | bool | `false` | | Spread the systems of regions shown together evenly over the whole map, with few gates crossing, in place of `compactMaps`. Each region keeps to its own part of the map and gates run about the way they do on EVE's map, but systems no longer sit where it has them. |
| `showRegionDividers` | bool | `true` | | Draw a smooth line between regions shown together, as far from the systems either side as it can be. Systems shown past the regions' borders count as part of the region they sit beside. With `mapOnly`, each line fades out just past the regions. |
| `borderJumps` | int | `0` | 0–5 | Also show the systems this many jumps into neighboring regions, beside the gates leading there and named for their region. `0` for none. |
| `followActive` | bool | `true` | | Open the active client's region when it leaves those shown. Needs log monitoring. |
| `wheelOpensNewEden` | bool | `true` | | Scrolling out past the fit, after a pause in the wheel, opens New Eden. Off, only the map's title and zoom-out button open it. |
| `metric` | enum | `Security` | `Security`, `ShipKills`, `PodKills`, `NpcKills`, `NpcDelta`, `Jumps`, `Sovereignty`, `Adm`, `FactionWarfare` | What the markers show. `ShipKills` counts ships only. `Adm` colours each sov hub's system by its Activity Defense Multiplier, 1.0 to 6.0, and each region on the New Eden map by its hubs' average. `NpcDelta` is the change in NPC kills from the hour before, known once the panel has seen two hourly figures, or at once from Eve Stars with `evestarsToken`. `FactionWarfare` colours warzone systems by occupier, stronger the further each is contested. |
| `trafficSpan` | enum | `Hour` | `Hour`, `Day`, `Week` | How far back ship, pod and NPC kills and jumps reach, from the span bar beside the metric bar. Past `Hour` the figures are Eve Stars' sums, so they need `evestarsToken` and `liveStats`; Eve Stars keeps kills 30 days and jumps 7, and only from 14 November 2026. `NpcDelta` always uses the last hour. |
| `liveStats` | bool | `true` | | Fetch kills, jumps, sovereignty, sov hubs' ADMs and vulnerability windows, faction warfare, sov campaigns and incursions from ESI, and storms and Thera's and Turnur's connections from EVE-Scout, every 15 minutes while the panel shows; also each sov-holding alliance's logo, once, for its colour. |
| `showStorms` | bool | `true` | | Mark metaliminal storms and the gates they cover. Needs `liveStats`. Off only hides them. |
| `showIncursions` | bool | `true` | | Mark incursions, the systems they infest and where they stage. Needs `liveStats`. Off only hides them. |
| `showSovTimers` | bool | `true` | | Square each system with a sov campaign, with a countdown to its start beside its name, then the defender's score once it runs. Needs `liveStats`. Off only hides them. |
| `showWormholes` | bool | `true` | | Draw a stub labelled Thera or Turnur from each system with a wormhole to it, and ring Turnur. A card under the Intel card lists every connection in New Eden, one tab per hub; click a row to open its system. Needs `liveStats`. Off only hides them. |
| `showAnsiblex` | bool | `true` | | Draw the Eve Stars account's Ansiblex gates: an arc between two systems shown, or a stub naming the far end. Needs `evestarsToken`; a read-only token is enough. Fetched every 30 minutes while shown. |
| `showKills` | bool | `true` | | Follow zKillboard's live feed while the panel shows: each kill ripples and leaves a fading mark, and the Intel card gains a Kills tab listing those in the regions shown. Kills only NPCs took part in are left out. |
| `killLifetimeMin` | int | `30` | 1–120 | Minutes a kill stays on the map and in the Kills tab. |
| `showIntel` | bool | `true` | | Highlight systems named in intel channels, as [intel](#intel) sets. Off only hides the pins. |
| `intelCollapsed` | bool | `true` | | The card with the Intel and Kills tabs is folded to its header. Set by clicking a card's header, as are the four below. New Eden opens with every card folded, whatever these say; opening one there isn't saved. |
| `wormholesCollapsed` | bool | `true` | | The Thera and Turnur card is folded to its header. |
| `sovTimersCollapsed` | bool | `true` | | The sov timer card is folded to its header. |
| `pinnedCollapsed` | bool | `false` | | The Pinned card is folded to its header. Pinning a system opens it. |
| `legendCollapsed` | bool | `false` | | The legend is folded to its header. |
| `routePreference` | enum | `Shorter` | `Shorter`, `Safer`, `LessSecure` | How routes sent through Eve Stars are planned. Keep it the same as the game's autopilot setting. |
| `routeAnsiblex` | bool | `false` | | Plan routes sent through Eve Stars through the account's Ansiblex gates. Keep the game's Ansiblex setting the same. |
| `routeEveryWaypoint` | bool | `false` | | Set every system on a route sent through Eve Stars as a waypoint, so the game's autopilot settings can't change the way it flies. Uses more of each character's ESI limit, and takes longer. |
| `routeAvoidZone1` … `5` | bool | `false` | | With `routeAnsiblex`: refuse gates landing in that zone. Zone 1 is within 5 ly of the owning alliance's capital, each next zone 5 ly further out, and zone 5 is over 20 ly. |
| `pinnedSystemIds` | int[] | `[]` | up to 32 | The Pinned card's systems, by CCP's ID, in the order pinned. Set from a system's right-click menu: Pin System and Unpin System. |
| `peeredSystemIds` | int[] | `[]` | up to 32 | Systems just past a region, by CCP's ID, each showing up to 5 jumps past the region through it alone whenever a region it borders shows. Set by Shift+clicking a gate leading out of the map or a system just past it; a 33rd drops the earliest. |
| `activeClientColor` | colour? | `null` | | Marks the active client, which stays the last one used while another window has focus; `null` = `accentColor`. No palette changes it. |

### mapPanel.colors

The colour of everything drawn on the map, and of its marks in the legend and tooltips; buttons, cards and menus take theirs from `panelTheme`, whose `Eve` also shades the map's gray and white colours still at their defaults. Always solid: a saved alpha is ignored. The dialog's Palette fills them all in at once; only the colours are saved, not which palette they came from. The active client takes `mapPanel.activeClientColor`, an alliance a colour near its logo's, or any unlike the others' if it has no logo, and an NPC faction a fixed one.

| Key | Type | Default | Notes |
|---|---|---|---|
| `backgroundColor` | colour | `0xFF111214` | Also the dark edge around names, markers and lines. |
| `gridDotColor` | colour | `0xFF232428` | |
| `systemNameColor` | colour | `0xFFBAB8B2` | Systems with nothing happening in them, and region names on the New Eden map. |
| `highlightedNameColor` | colour | `0xFFE8E6E1` | Systems under the mouse, with a client or intel in them, or in jump range. |
| `selectedNameColor` | colour | `0xFFFFFFFF` | |
| `regionNameColor` | colour | `0xFF6B6E75` | The large names behind a region's systems. |
| `clientColor` | colour | `0xFFE8E6E1` | Clients whose character has no colour of its own. |
| `selectedSystemColor` | colour | `0xFF404145` | The disc behind the selected system. |
| `selectionRingColor` | colour | `0xFFFFFFFF` | Around the selected and hovered system or region. |
| `highlightedGateColor` | colour | `0xFFD6D3CB` | The selected and hovered systems' gates. |
| `pingColor` | colour | `0xFFFFFFFF` | The ripple on a system picked from the search or a list. |
| `localGateColor` | colour | `0xFF5C5E64` | Gates within a constellation, and the lines between regions on the New Eden map. |
| `constellationGateColor` | colour | `0xFF6E5A7A` | Gates between constellations, drawn dashed. |
| `regionGateColor` | colour | `0xFFD3C49C` | Gates between regions, drawn dashed where both ends show, and the names beside them. |
| `regionDividerColor` | colour | `0xFF2A2B2F` | Lines between regions shown together, with `showRegionDividers` on. |
| `ansiblexColor` | colour | `0xFF4ED8A8` | |
| `wormholeColor` | colour | `0xFF9AA4FF` | Thera's and Turnur's wormholes, and the ring around Turnur. |
| `deepestNullColor` | colour | `0xFF8E0A12` | Security -1.0; levels above it blend into `security00Color`. |
| `security00Color`, `security01Color`, `security02Color`, `security03Color`, `security04Color`, `security05Color`, `security06Color`, `security07Color`, `security08Color`, `security09Color`, `security10Color` | colour | `0xFFF00000`, `0xFFD73000`, `0xFFF04800`, `0xFFF06000`, `0xFFD77700`, `0xFFEFEF00`, `0xFF8FEF2F`, `0xFF00F000`, `0xFF00EF47`, `0xFF48F0C0`, `0xFF2FEFEF` | Security 0.0 to 1.0, in tenths. |
| `quietColor` | colour | `0xFF808182` | No kills or jumps, no holder, no sov hub, or no figures yet. |
| `lowActivityColor`, `highActivityColor` | colour | `0xFFE1C747`, `0xFFFF3B30` | The fewest and most kills or jumps on the map; the rest blend. |
| `smallDropColor`, `largeDropColor` | colour | `0xFF6FA8DC`, `0xFF3D6FF2` | NPC kills fallen since the hour before, least and most; the rest blend. |
| `alliance1Color`, `alliance2Color`, `alliance3Color`, `alliance4Color`, `alliance5Color`, `alliance6Color`, `alliance7Color`, `alliance8Color`, `alliance9Color`, `alliance10Color` | colour | `0xFF4F9DFF`, `0xFFFF7A59`, `0xFF54D18C`, `0xFFE8C547`, `0xFFC77DFF`, `0xFF3FD0D8`, `0xFFFF6FAE`, `0xFF9CCB3B`, `0xFFB08D6E`, `0xFF8E9BFF` | Alliances whose logo is grey, or not downloaded yet, the largest on the map first; one too like a colour already on the map is used last. |
| `otherHolderColor` | colour | `0xFF96948F` | Alliances past those ten. |
| `lowAdmColor`, `highAdmColor` | colour | `0xFFFF7A2E`, `0xFF3FCF7F` | Sov hubs at ADM 1.0 and 6.0; the rest blend. |
| `electricStormColor`, `exoticStormColor`, `gammaStormColor`, `plasmaStormColor` | colour | `0xFF3FE0E0`, `0xFFB58CFF`, `0xFF66E07F`, `0xFFFF9D45` | |
| `incursionColor` | colour | `0xFFB5F23A` | |
| `sovTimerColor` | colour | `0xFF5CB8FF` | |
| `killColor` | colour | `0xFFFF6E40` | |
| `intelColor`, `clearIntelColor` | colour | `0xFFFF4B3E`, `0xFFFFD23F` | A system named in intel, and one called clear. |
| `routeColor` | colour | `0xFFFFC857` | |
| `avoidedColor` | colour | `0xFFFFFFFF` | The cross on systems your routes avoid. |
| `jumpRangeColor`, `outOfRangeColor` | colour | `0xFFFF4FD8`, `0xFF2A2B2F` | |

### intelPanel

The Intel Panel lists every report that names a system in a channel an intel rule follows, at any distance, against the nearest client. It uses the default wording, whatever a rule's `customText` or `textColor`. A rule's exclusions don't apply here: `clr` and `nv` lines list too, though they stay off the map and don't alert. Clicking a row opens its system on the map and pings it, showing a hidden map as the tray toggle does; a map that's turned off stays off. Right-clicking a row opens a menu on its system: the pilots the report links, on zKillboard (with `lookUpPilots` on), Set Destination, as on the map, Show on Map while the map is on, the system's page on each site, and Copy System. The map's Intel card opens the map's own menu instead, with those pilots added. Also toggled from the tray or a hotkey, which shows a hidden map too while the panel is `attached`. Clearing the history clears both. Both keep every report from the last hour, and always the last 30, and scroll by the mouse wheel or their scrollbar; a new report takes the list back to its top once the mouse is off it.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `show` | bool | `false` | | Turns the panel on. Showing it from the tray or a hotkey turns this on too. Reports are collected whether or not this is on. Intel never goes to the Alert History panel. |
| `hidden` | bool | `false` | | Set by hiding the panel, or its card on the map, from the tray, a hotkey or its ⋯ menu, which leaves `show` on. The tray, a hotkey or turning the panel off and on again shows it. |
| `attached` | bool | `true` | | Draw it as a card over the map, below its search, showing up to 6 reports at once as they fit and scrolling through the rest, with a Kills tab beside it while `mapPanel.showKills` is on; the settings below marked *detached* don't apply. Turned off, the panel stays up with no character logged in, like the tray toggle. |
| `x`, `y` | int | `1100`, `60` | screen | *Detached.* A place off every monitor is handled as [listView](#listview)'s is. |
| `width` | int | `340` | 160–3840 | *Detached.* |
| `height` | int | `400` | 120–2160 | *Detached.* |
| `collapsed` | bool | `false` | | *Detached.* Folded to its header, which then shows the newest report in range. |
| `lockPosition` | bool | `false` | | *Detached.* The header no longer drags the panel. Also set from the header's ⋯ menu. |
| `rememberPosition` | bool | `true` | | *Detached.* Save position on drag. |
| `alwaysOnTop` | bool | `true` | | *Detached.* Keep the panel above other windows, game clients included. Also the header's pin. |
| `hideWhenNoCharacters` | bool | `false` | | *Detached.* |
| `hideWhenOneClient` | bool | `false` | | *Detached.* As `historyPanel.hideWhenOneClient`. |
| `hideWhenNoEveFocus` | bool | `false` | | *Detached.* As `historyPanel.hideWhenNoEveFocus`. |
| `hideDebounceMs` | int | `500` | 0–5000 | *Detached.* Delay before hiding. |
| `opacity` | int | `255` | opacity | *Detached.* Inside the map it takes the map's. |
| `clickThrough` | bool | `false` | | *Detached.* As `historyPanel.clickThrough`. Inside the map it takes the map's. |
| `fontName` | string | `"Geist"` | | *Detached.* |
| `fontSize` | int | `12` | font size | *Detached.* |
| `fontWeight` | enum | `Regular` | weight | *Detached.* |
| `showTimestamp` | bool | `false` | | Also the map's Intel card. |
| `mergeEnabled` | bool | `false` | | Merge identical back-to-back reports into one row marked `×N`; also the map's Intel card. |
| `mergeWindowSec` | int | `10` | 1–300 | Max gap to merge. |
| `groupByJumps` | bool | `true` | | List reports under a heading per distance from the nearest client, nearest first and newest first in each: within 1 jump, 2–3, 4–5, 6–10, over 10, and unknown when no client can reach the system. Also in the header's ⋯ menu, and the map's Intel card. |
| `colorSystemNames` | bool | `true` | | Draw each row's system in its name colour: `systemColors`, then unique colours if on, then the default. Doesn't need a rule's `colorSystemName`. |
| `lookUpPilots` | bool | `false` | | While the panel shows, alone or as the map's card, asks ESI which names linked in the reports are pilots, so a report's menu can open them on zKillboard. The names of characters with a client running aren't sent. |
| `peekOnHover` | bool | `true` | | Resting the mouse on a report, in the panel or the map's card, shows its system's region on the map until the mouse leaves the row. A system already on the map is only highlighted, as if the mouse were on it but without its tooltip. Needs the map on screen; nothing about the view is saved. |
| `range` | enum | `All` | `OneJump` `FiveJumps` `TenJumps` `All` | *Detached.* Lists only reports this close to the nearest client; set by the range filter. Reports no client can reach show only under `All`. |
| `muteSounds` | bool | `false` | | Silences intel alerts' sound and speech; the detached panel's speaker button. |

### intel

How chat intel marks systems on the map (`mapPanel.showIntel`).

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `shrinkSec` | int | `300` | 1–900 | Seconds an intel pin shows, its halo shrinking all the while. |
| `showClear` | bool | `true` | | Turn a live pin `mapPanel.colors.clearIntelColor` and restart its shrink when intel calls its system `clear` or `clr`, even if the rule excludes those words. Only the first system a message names is cleared. Off, those messages are ignored. |

### thumbnailSpaces

Screen rectangles whose characters' thumbnails are auto-sized into a grid. Used only while `display.placementMode` is `ThumbnailSpaces`. A held thumbnail ignores saved positions, dragging, `thumbnail.width`/`height` and `characters[].thumbnailSize`.

| Key | Type | Default | Range / values | Notes |
|---|---|---|---|---|
| `name` | string | `""` | | |
| `enabled` | bool | `true` | | |
| `groups` | string[] | `[]` | | Hotkey group names held. |
| `holdsLoginScreen` | bool | `false` | | Marks the Login Screen space. |
| `holdsUnassigned` | bool | `false` | | Marks the Unassigned space. |
| `takesUnassigned` | bool | `false` | | Append unassigned characters after its own. |
| `takesLoginScreen` | bool | `false` | | Append login-screen clients last. |
| `x`, `y` | int? | `null` | screen | |
| `width` | int? | `null` | 1–65535 | |
| `height` | int? | `null` | 1–65535 | |
| `order` | enum | `Characters` | `Characters` `HotkeyGroups` | `HotkeyGroups`: by group order in `hotkeyGroups`, then member order. |
| `direction` | enum | `RowFirst_LTR_TTB` | `RowFirst_LTR_TTB` `RowFirst_RTL_TTB` `RowFirst_LTR_BTT` `RowFirst_RTL_BTT` `ColumnFirst_TTB_LTR` `ColumnFirst_TTB_RTL` `ColumnFirst_BTT_LTR` `ColumnFirst_BTT_RTL` | Start corner and fill axis. |
| `spacing` | int | `0` | 0–200 | Gap between cells. |
| `limitToThumbnailSize` | bool | `false` | | Cap cells at `thumbnail.width`/`height` (DPI-scaled). |

Rules:
- Every profile has one Login Screen and one Unassigned space, kept first and second; missing ones are added disabled. Only the first space with each mark keeps it.
- A space places thumbnails only when enabled with `x`, `y`, `width` and `height` all set.
- A character goes to the first enabled space holding any of its groups.
- Characters no space holds go to the Unassigned space if usable, else the first space with `takesUnassigned`, else are placed by hand.
- Login-screen clients go to Login Screen if usable, else the first space with `takesLoginScreen`, else are placed by hand.
- Cells keep the thumbnail aspect ratio. The grid adds a row or column, whichever gives the bigger cell. Slack collects at the far edge.
- Spaces reflow on login, logout, thumbnail open/close and group membership change.

### snapping

Thumbnail drags.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `enabled` | bool | `true` | | |
| `threshold` | int | `10` | 0–20 | Pixels. |
| `screenEdges` | bool | `true` | | |
| `thumbnailEdges` | bool | `true` | | |
| `panelEdges` | bool | `true` | | Client List and the History, Map and Intel panels. |
| `ghostPositions` | bool | `true` | | Snap to other characters' saved positions while dragging. |
| `showGhostPositionBorders` | bool | `true` | | Outline those positions while dragging. Turned off by import. |

### panelSnapping

Client List and History, Map and Intel panel drags. Panels measure by their visible frame, so the Map Panel's invisible resize borders leave no gap.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `enabled` | bool | `true` | | |
| `threshold` | int | `10` | 0–20 | Pixels. |
| `screenEdges` | bool | `true` | | |
| `panelEdges` | bool | `true` | | |
| `thumbnailEdges` | bool | `true` | | |

### interaction

| Key | Type | Default | Range / values | Notes |
|---|---|---|---|---|
| `enableDragging` | bool | `true` | | Right-drag moves a thumbnail; Ctrl+right-drag moves all. |
| `animationStyle` | enum | `NoAnimation` | `NoAnimation` `OriginalAnimation` | `NoAnimation` turns off a client's own window animation when the app first minimizes or restores it, until the app exits; the Windows-wide setting is untouched. Windows only: on Linux the window manager decides. |
| `hideTaskbarOverClients` | bool | `true` | | Marks EVE clients fullscreen for Explorer, so the taskbar goes behind the active one even when it doesn't cover the monitor; it's in front, of the panels and thumbnails too, while you use it. Windows only: the settings window hides it on Linux. |
| `blockTaskbarPeek` | bool | `true` | | Stops Windows showing an EVE client full size, over the thumbnails, while the mouse is over its taskbar preview; the small previews still work. Windows only: the settings window hides it on Linux. |
| `blockFocusStealing` | bool | `true` | | After the app switches to an EVE client, Windows' foreground lock keeps other programs from taking focus. Windows lifts it on a click or an Alt press, and the app when focus leaves EVE. |
| `clickTrigger` | enum | `MouseDown` | `MouseDown` `MouseUp` | When left-click activates. |
| `clickThrough` | bool | `false` | | Thumbnails and Client List ignore the mouse. Disables clicking, exclusion, dragging and hover zoom. |
| `hoverCursor` | enum | `Default` | `Default` `Hand` `Crosshair` `Move` `Help` | Over thumbnails and Client List rows. |
| `hoverZoomEnabled` | bool | `false` | | Enlarged live copy over the hovered thumbnail. |
| `hoverZoomPercent` | int | `200` | 110–1000 | Shrunk to fit the monitor. |
| `hoverZoomAnchor` | enum | `Center` | position | Point that stays fixed as the zoom grows. |

### exclusion

Excluded characters are skipped by group cycling and [travel](#travel), and by all-clients cycling and Close All when `cycleAllClientsRespectExclusions` / `closeAll.excludeCycleExcludedClients` is on. Exclusion is runtime-only. Toggled by Shift+left-click or `hotkeyToggleExclusion`.

| Key | Type | Default | Notes |
|---|---|---|---|
| `enableShiftClickExclude` | bool | `true` | `false`: Shift+click activates like a plain click. |
| `autoMinimizeExcluded` | bool | `false` | Minimize a client when it's excluded. |
| `logoutClearsExclusion` | bool | `true` | Logging out to the login screen, or closing the client, re-includes the character. |

### checkMark

A check mark is a visual marker only, toggled by Ctrl+left-click. Runtime-only, like exclusion.

| Key | Type | Default | Notes |
|---|---|---|---|
| `enableCtrlClickCheck` | bool | `false` | `false`: Ctrl+click activates like a plain click. Shift+Ctrl+click excludes. |
| `logoutClearsCheckMark` | bool | `true` | Logging out to the login screen, or closing the client, removes the check mark. |

### autoMinimize

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `enabled` | bool | `false` | | Minimize unfocused clients after `delayMs`. The last-focused client on each monitor stays up. |
| `delayMs` | int | `5000` | 0–10000 | |
| `exemptLastActiveOnFocusLoss` | bool | `true` | | Keep each monitor's last-active client up when focus leaves EVE. |
| `startMinimized` | bool | `false` | | Minimize each newly launched client. Independent of `enabled`. |

Per-character opt-out: `characters[].excludeFromMinimize`.

### autoMovePosition

Moves client windows to `characters[].windowPosition`.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `enabled` | bool | `false` | | On login. |
| `moveOnStartup` | bool | `false` | | Clients already running at startup. Independent of `enabled`. |
| `restoresSize` | bool | `false` | | Every move to a saved position, the Move to Saved Positions hotkey's included, also applies `characters[].windowSize`. |
| `verifyIntervalMs` | int | `2000` | 250–10000 | Recheck interval after a move. |
| `verifyCount` | int | `6` | 0–30 | Rechecks; reapplied if EVE moved or resized the window. `0` = none. |

Per-character opt-out: `characters[].excludeFromAutoMove`.

### closeAll

| Key | Type | Default | Notes |
|---|---|---|---|
| `excludeCycleExcludedClients` | bool | `false` | Skip characters excluded from cycling. |
| `excludeLoginScreenClients` | bool | `false` | Skip clients at character select. |

Per-character opt-out: `characters[].excludeFromCloseAll`.

### combat

Incoming/outgoing DPS from gamelog `(combat)` lines, for [thumbnail.combatText](#thumbnailcombattext) and the Client List; the tracker runs while either shows the rate or `TakingDamage`, `AttackedByPlayer` or `StoppedShooting` is on. Lines with `" from "` after the amount are incoming, else `" to "` outgoing. Misses don't affect DPS: an enemy's (`misses you completely`) counts only as a hit for `TakingDamage`, and your own only as a shot for `StoppedShooting`. Repairs, boosts and transfers are ignored. `windowSeconds` and `updateIntervalMs` here, and in `mining` and `bounty`, are the thumbnails'; the Client List has [its own](#listview).

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `windowSeconds` | int | `60` | 5–600 | **0 = default.** DPS = damage in window ÷ window. Early in a fight, damage after the first second ÷ elapsed; hidden for the first 3 s. |
| `updateIntervalMs` | int | `1000` | 1000–10000 | Display refresh. Alerts check every second. |
| `damageAlertExcludedWeapons` | string | `""` | | Comma-separated, case-insensitive weapon-name substrings that count toward DPS but don't raise `TakingDamage` or `AttackedByPlayer`. |
| `stoppedAlertWindowSeconds` | int | `45` | 30–3600 | **0 = default.** How long without a shot before `StoppedShooting` fires. |

`TakingDamage` fires on incoming hits, at most once per its `throttleMs`, and stops when the hits stop.

`AttackedByPlayer` does the same for players' hits alone, told by the `[TICKER](Ship)` EVE logs after a player's name in every language. `TakingDamage` still fires for them too. Misses don't count, as EVE logs no ticker with them.

`StoppedShooting` fires once when a character whose shots spanned at least 15 s hasn't fired for `stoppedAlertWindowSeconds`; another 15 s of shooting rearms it. Hits and misses both count as shots, and so do drones', so a character whose drones still fire counts as shooting. The log records a missile only when it hits, so reloads and flight time count as silence. Undocking or changing system cancels a pending alert; docking doesn't, as EVE doesn't log it.

### mining

m³ and ISK rates from gamelog `(mining)` lines (normal and critical yields; residue ignored), for [thumbnail.miningText](#thumbnailminingtext) and the Client List; the tracker runs while either shows the rate or `MiningIdle` or `MiningStopped` is on. It also learns the laser cycle, again whenever boosts change it, and how many lasers are fitted from the yields' timing, ignoring yields under a quarter of a full cycle's as mining drones'; a `CargoFull`, `CrystalBroke`, `AsteroidDepleted` or `LaserOutOfRange` line stops a laser, except a mining drone's `AsteroidDepleted`. Undocking or changing system forgets them, and a laser idle for 5 minutes no longer counts as fitted.

The trend compares what the lasers mining yield at full cycles with its average over about `windowSeconds`, so critical successes and cut-short yields don't move it, and shows once the cycle is learned:

- `▼` (red) as soon as one of those lines stops a laser, once a laser has missed its cycle and another has kept to it since, or while every laser is overdue. It clears when every laser mines again.
- `▲` (green) while they yield over 20% more than the average, as after a laser starts again or a boost shortens the cycle.
- `=` (green) otherwise.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `windowSeconds` | int | `60` | 30–3600 | **0 = default.** Rate = m³ in window ÷ window. Early on, units after the first cycle ÷ time from first to latest yield. |
| `updateIntervalMs` | int | `1000` | 1000–10000 | |
| `m3RateUnit` | enum | `Hour` | `Hour` `Minute` | The m3 rate's period on thumbnails. |
| `iskRateUnit` | enum | `Hour` | `Hour` `Minute` | The ISK rate's period on thumbnails. |
| `idleAlertWindowSeconds` | int | `15` | 10–240 | **0 = default.** `MiningIdle` fires once when a laser has been idle this long, a cycle or so later if it was stopped or cut short first, as it may have started again; rearms once every laser mines again. It also fires when every laser stops; if the log gives no reason, only once they had kept two steady cycles. Not after `CargoFull` or `CrystalBroke`. |
| `stoppedAlertWindowSeconds` | int | `60` | 30–3600 | **0 = default.** `MiningStopped` fires once after this long with no events, or once a yield is overdue if the learned laser cycle is longer; rearms on mining. |

### bounty

ISK rate from gamelog `(bounty)` lines (`… ISK added to next bounty payout`), for [thumbnail.bountyText](#thumbnailbountytext) and the Client List. Same formula as mining; the tracker runs while either shows the rate.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `windowSeconds` | int | `1200` | 60–3600 | **0 = default.** |
| `updateIntervalMs` | int | `1000` | 1000–10000 | |
| `iskRateUnit` | enum | `Hour` | `Hour` `Minute` | The ISK rate's period on thumbnails. |

### resources

Per-client CPU / RAM / VRAM, sampled from the OS (no logs needed) while [thumbnail.resourcesText](#thumbnailresourcestext) shows.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `updateIntervalMs` | int | `10000` | 1000–60000 | |

### ping

Per-client round trip to its game server, measured while [thumbnail.pingText](#thumbnailpingtext) shows: an ICMP echo to the address of the client's connection on port 26000. Shows `?? ms` until the first reply and after a timeout (1 s); hidden while the client has no server connection. Tranquility connects through Cloudflare, so this is the time to the nearest Cloudflare edge, not to CCP's servers.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `updateIntervalMs` | int | `10000` | 1000–60000 | |

### travel

Fires `TravelLeftBehind` when a character isn't in the group's system. Checked about every 2 s.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `enabled` | bool | `false` | | |
| `windowSeconds` | int | `30` | 1–3600 | **0 = default.** Grace period after the last group member arrives. |
| `thresholdMode` | enum | `Percent` | `Percent` `Count` | |
| `thresholdPercent` | float | `50.0` | 1–100 | Share of eligible characters that must share a system for it to count as the group. |
| `thresholdCount` | int | `2` | 1–50 | As above, as a count. |

Only eligible characters count: those that have jumped (by gate or Conduit, not undocking) at least once this session and aren't [excluded](#exclusion) from cycling. Exclude a character you've set aside, like a scout ahead or a parked hauler, so it isn't flagged for being on its own. The group system is the one most eligible characters share. A straggler is flagged once; its next jump rearms.

### hotkeys

Four switches, then the global hotkeys; every `hotkey*` value is **keys**.

| Key | Type | Default | Notes |
|---|---|---|---|
| `requireEveFocus` | bool | `false` | Hotkeys only fire while an EVE client has focus; elsewhere their keys reach the focused app as normal. Suspend works anywhere. |
| `resetGroupIndexOnNonGroupFocus` | bool | `false` | Reset a group's cycle position when focus leaves the group. |
| `allowHotkeyAutoRepeat` | bool | `false` | Holding a keyboard hotkey repeats it. |
| `exactHotkeyModifiers` | bool | `false` | `false`: an unbound combo falls back to its bare key's binding (`Alt+1` fires `1`). `true`: modifiers must match exactly; unbound combos pass to the game. |
| `hotkeyMinimizeAll` | keys | | Minimize all clients. |
| `hotkeyCloseAll` | keys | | Close all clients, per [closeAll](#closeall). |
| `hotkeyCloseActive` | keys | | Close the focused client, ignoring Close All exclusions. |
| `hotkeyToggleVisibility` | keys | | Show/hide all thumbnails and the client list. |
| `hotkeyToggleAutoMinimize` | keys | | Toggle `autoMinimize.enabled`. |
| `hotkeyToggleAlertMute` | keys | | Mute TTS and sounds for this session. |
| `hotkeyToggleExclusion` | keys | | Toggle the focused client's exclusion. |
| `hotkeyNextExcluded`, `hotkeyPreviousExcluded` | keys | | Cycle excluded characters, in exclusion order. |
| `hotkeySuspend` | keys | | Suspend/resume all other hotkeys. |
| `hotkeyExitApp` | keys | | Exit the app (clients stay open). |
| `hotkeyCycleNotified`, `hotkeyPreviousNotified` | keys | | Cycle recently notified characters, oldest first, one shared cursor. |
| `hotkeyMoveToSavedPositions` | keys | | Move clients to `windowPosition`, honouring `excludeFromAutoMove`. |
| `hotkeyToggleDragging` | keys | | Toggle `interaction.enableDragging`. |
| `hotkeyToggleTravelMode` | keys | | Toggle `travel.enabled`. |
| `hotkeyToggleNotificationHistory` | keys | | Show/hide the Alert History panel. |
| `hotkeyClearNotificationHistory` | keys | | Clear the alert history. |
| `hotkeyToggleMapPanel` | keys | | Show/hide the map panel. |
| `hotkeyToggleIntelPanel` | keys | | Show/hide the intel panel. |
| `hotkeyTogglePanelClickThrough` | keys | | Pause `clickThrough` on every panel that has it on, and resume it. The pause isn't saved, and ends when `clickThrough` is turned on for another panel. |

### hotkeyGroups

| Key | Type | Default | Notes |
|---|---|---|---|
| `name` | string | `""` | Used by `thumbnailSpaces[].groups` and the badge. |
| `characters` | string[] | `[]` | Cycle order. |
| `forwardKey`, `backwardKey` | keys | | Cycle. Both optional. |
| `assignKey` | keys | | Toggle the hovered thumbnail's character in/out of the group. Can't be shared. |
| `minimizeKey` | keys | | Minimize every running member of the group. Can't be shared. |
| `closeKey` | keys | | Close every running member of the group, ignoring Close All exclusions. Can't be shared. |
| `temporaryMembership` | bool | `false` | Members aren't saved; the group starts empty each launch. |
| `showBadge` | bool | `true` | Show the group on members' [group badge](#thumbnail), which is itself off by default. |
| `includeNotLoggedIn` | bool | `false` | Append login-screen clients, oldest logout first. |
| `stopAtEnds` | bool | `false` | Stop at the first/last running member instead of wrapping; pressing again refocuses it. |
| `sameSystemFirst` | bool | `false` | Cycle each system's members together, systems in the order of their first member. Needs log monitoring. |

Groups sharing a `forwardKey` (or `backwardKey`) cycle as one list in group order. Login-screen clients are appended if any shares `includeNotLoggedIn`; ends stop only if all set `stopAtEnds`; the whole list is ordered by system if any sets `sameSystemFirst`. One group's forward key can't be another's backward key.

### characters

Matched by exact `name`. Each character is added as its client logs in, or when a profile without it is switched to. Their order is the Client List's Custom order, also followed by the cycle-all-clients hotkeys and by thumbnail spaces whose `order` is `Characters`. Positions are saved automatically on drag.

| Key | Type | Default | Notes |
|---|---|---|---|
| `name` | string | `""` | |
| `position` | `{x, y}`? | `null` | Thumbnail position. One that leaves less than a 50 px square of the thumbnail on every monitor, as after unplugging one, is shown on the nearest monitor instead and stays saved, so it goes back once that monitor is. Checked whenever monitors come or go. |
| `windowPosition` | `{x, y}`? | `null` | Client window top-left, including Windows' invisible border (a left-snapped window is about `x: -7`). Pulled onto a monitor if off-screen. |
| `windowSize` | `{width, height}`? | `null` | Saved with `windowPosition`, frame included; applied only with `autoMovePosition.restoresSize`. |
| `thumbnailSize` | `{width?, height?}`? | `null` | 50–3840 × 50–2160. Ignored inside a space. |
| `borderColors` | `{activeBorderColor?, inactiveBorderColor?, hoverBorderColor?}`? | `null` | Colours. |
| `nameColor` | colour? | `null` | |
| `displayName` | string? | `null` | Shown instead of `name` on thumbnails and the Client List. |
| `opacity` | int? | `null` | opacity; `null` = `thumbnail.thumbnailOpacity`. |
| `preview` | enum | `Default` | `Default` (= `thumbnail.showLivePreview`) `Live` `Blank` |
| `blankThumbnailColor` | colour? | `null` | `null` = `thumbnail.blankThumbnailColor`, or the dimmed border with `thumbnail.blankDimsBorder`. |
| `hotkey` | keys | | Activate this character. Shared keys cycle the sharers in profile order. |
| `excludeFromMinimize` | bool | `false` | |
| `excludeFromCloseAll` | bool | `false` | |
| `excludeFromAutoMove` | bool | `false` | |
| `excludeFromChatAlerts` | bool | `false` | This client never receives chat alerts. |
| `excludeFromCpuPriority` | bool | `false` | CPU Priority never slows this client in the background, and Windows' efficiency mode is kept off it. |
| `hideThumbnail` | bool | `false` | Hide its thumbnail; takes no space cell. |
| `hideFromClientList` | bool | `false` | Hide its row in the client list. |
| `notificationsMuted` | bool | `false` | No alerts on this character, from game events or chat. |

### systemColors

| Key | Type | Default | Notes |
|---|---|---|---|
| `systemName` | string | `""` | Comma-separated names and patterns, case-insensitive. `*` any text, `?` one character, `#` one digit (`J######` = wormholes). |
| `color` | colour | `0x00000000` | |

An exact name beats a pattern regardless of order; otherwise the first match wins. The key is `systemName`; an entry using `name` never matches.

### chatAlerts

Rules for chat messages that raise an alert. Needs [chatlog](#chatlog). Rules are checked intel first, smallest `maxJumps` first, then keyword, ties in list order; a message alerts once, for the first rule it matches. Your own characters' messages never alert, and a line logged by several clients alerts once.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `name` | string | `""` | | |
| `enabled` | bool | `true` | | |
| `kind` | enum | `Intel` | `Intel` `Keyword` | `Intel`: a system named in the message within `maxJumps` of a client alerts the nearest clients. `Keyword`: one of `keywords` in the message alerts the client that logged it. |
| `channels` | string | `""` | | Comma-separated channel names, with `*` `?` `#` patterns as in `systemColors`. Empty never matches. |
| `keywords` | string | `""` | | Keyword rules: comma-separated words or phrases, case-insensitive, matched as whole words. Empty never matches. |
| `exclude` | string | `""` | | Comma-separated words or phrases that stop the message matching this rule. |
| `maxJumps` | int | `5` | 0–30 | Intel rules: how far the system may be from a client. |
| `cooldownMs` | int | `15000` | 0–300000 | How long the same system or keyword stays quiet for this rule after alerting. |
| `alert` | object | | | How the alert looks and sounds, as [`typeConfigs.<Type>`](#notifications); `throttleMs` and `showText` default to `0` and `false`. |

System names that are ordinary words (`Pain`) only count written as spelled; names with a digit or hyphen match in any case. An intel message with no client in range doesn't alert. A client with `excludeFromChatAlerts` or `notificationsMuted` never receives an alert; a keyword alert its listener can't receive goes to another client.

`customText` placeholders: intel `{system}` `{jumps}` `{pilot}` `{channel}` `{message}` `{character}`; keyword `{keyword}` `{pilot}` `{channel}` `{message}` `{character}`.

### windowFilters

Which windows get thumbnails. A profile without the key gets the EVE filter below; an empty array tracks nothing.

| Key | Type | Default | Notes |
|---|---|---|---|
| `name` | string | `""` | Thumbnail label for non-EVE windows. |
| `enabled` | bool | `true` | |
| `classNames` | string[] | `[]` | Exact, case-sensitive. Empty = any. |
| `executableNames` | string[] | `[]` | Case-insensitive suffix of the executable path. Empty = any. |

A window must pass both lists; a filter with both empty matches nothing. Non-EVE windows get thumbnails and hotkeys but no log features, and are ignored by Minimize All, Close All, auto-minimize and auto-move.

```json
"windowFilters": [
  { "name": "EVE Online", "enabled": true, "class_names": ["trinityWindow"], "executable_names": ["exefile.exe"] }
]
```

## Global settings

`profiles\global.settings.json`. Applies to every profile.

| Key | Type | Default | Notes |
|---|---|---|---|
| `lastUsedProfile` | string | `"default.json"` | Set by the app. |
| `chatlog` | object | | Log monitoring; see [chatlog](#chatlog). |
| `logLevel` | enum | `err` | `debug` `info` `warn` `err` |
| `hideNamesInLogs` | bool | `true` | Write characters, character IDs and profiles (all but `default`) as codes like `Pilot-3FA9C1`, the home and Documents folders as `%USERPROFILE%`, `~` or `%DOCUMENTS%`, and game text only as its length, so a log is safe to post. |
| `logNameKey` | string | `""` | Random key, in hex, that makes those codes, so a name keeps its code across starts. Made at the first start; left out of the log. Set by the app. |
| `hideFromScreenCapture` | bool | `false` | Keep every window of the app, the configuration window included, out of screenshots, recordings and streams. Windows 10 version 2004 or later; the settings window hides it on Linux. |
| `hideCharacterNames` | bool | `false` | Show your characters as `Pilot 1`, `Pilot 2` and on, numbered in the order the app first meets them this run, everywhere but the configuration window: thumbnails, the Client List, drag outlines, the Map Panel, alerts, Alert History and the Intel Panel, and speech. Their names in game text, such as a fleet invite from your main, are swapped too. Turning it on hides the names already in the histories; turning it off leaves them hidden there. |
| `language` | enum | `en` | `en` `de` `es` `fr` `pl` `pt` `ru`. Dialog and on-screen hints. |
| `advancedMode` | bool | `false` | Show the dialog's advanced settings. |
| `simpleMode` | bool | `false` | Offer only the basics in the config dialog: the Overview without Get Started, its What's On only for thumbnails and the Client List, Display Mode with a few thumbnail settings in the same sections, borders included (Lock Thumbnail Positions among them, the inverse of `interaction.enableDragging`; flipping Show Live Preview there turns `thumbnail.blankDimsBorder` on) and Client List settings, characters' names, hotkeys, appearance and colors, a few hotkeys (cycling every client, Minimize All, visibility and Suspend), hotkey groups' cycle keys and members, General's Language, Always on Top, Show Character Portraits, Run on Startup and update settings, and About. Overrides `advancedMode`. While on, the app also ignores what it hides, without changing those settings: cycle exclusions, check marks and per-character exclusions, the Map, Intel and Alert History panels, alerts for game events (feedback for the user's own actions, such as Profile Switch, still shows), Travel Mode, Auto-Minimize, auto-moving windows, `cpuPriority`, Thumbnail Spaces, the game logs (`chatlog.enabled`) and Group by System, and every hotkey its pages don't show; the tray and taskbar menus leave out their items. |
| `alwaysOnTop` | bool | `true` | Keep the config dialog on top. |
| `showPortraits` | bool | `false` | Show characters' portraits in the configuration window, fetched from EVE's image server by character ID. |
| `moveOnProfileSwitch` | bool | `false` | On a profile switch, move running clients to the new profile's saved window positions. |
| `dialogX`, `dialogY` | int? | `null` | Dialog position. Set by the app. |
| `lastSeenVersion` | string | `""` | The version that last opened the configuration window; a newer one shows What's New first. Set by the app. |
| `lastSeenChanges` | `[number]` | `[]` | Fingerprints of that version's unreleased changelog lines, so What's New leaves out what it already showed. Set by the app. |
| `lastAutoUpdateVersion` | string | `""` | The release tag Auto-Update last installed and restarted into; offered again, it isn't reinstalled at startup. Set by the app. |
| `runOnStartup` | bool | `false` | `HKCU\…\Run` entry on Windows, `~/.config/autostart/eve-maj-preview.desktop` on Linux; re-applied each launch, and removed while off. |
| `autoRegisterProtocol` | bool | `false` | Register `evemajpreview://` at startup if missing. While off, a handler pointing at this executable is removed. |
| `protocolLinks` | object | | Which closing protocol URLs may run; see [Command line and protocol](#command-line-and-protocol). |
| `protocolLinks.allowCloseAll` | bool | `false` | Let `hotkey/close_all` URLs run. Off, they're refused and logged, since any web page can open a link. |
| `protocolLinks.allowCloseActive` | bool | `false` | As above, `hotkey/close_active`. |
| `protocolLinks.allowCloseGroup` | bool | `false` | As above, `group/close/<group>`. |
| `protocolLinks.allowExitApp` | bool | `false` | As above, `hotkey/exit_app`. |
| `cpuPriority` | object | | CPU priority and efficiency mode of EVE clients; each put back to Windows' default when turned off or the app exits. Windows only: the settings window hides it on Linux. A client running as administrator needs the app to as well. |
| `cpuPriority.raiseFocusedClient` | bool | `false` | Above Normal priority for the focused client, set before it comes forward. |
| `cpuPriority.lowerBackgroundClients` | bool | `false` | Below Normal priority for the others, 1.5 s after focus last moved, so cycling never waits on it. |
| `cpuPriority.backgroundEfficiencyMode` | bool | `false` | Windows' efficiency mode for the others, on the same delay. |
| `disableUpdateChecks` | bool | `true` | Stops checking for a new version at startup and when the configuration window opens, so no update notice, Update Now or Auto-Update. |
| `autoUpdate` | bool | `false` | Installs a new version the startup check finds before the app starts, then restarts. |
| `updateChannel` | enum | `Stable` | `Stable`, `Dev`. `Dev` also offers prereleases (`vX.Y.Z-dev.N`), and installs them with Update Now. |
| `hotkeyNextProfile`, `hotkeyPreviousProfile` | keys | | Cycle profiles in directory order, wrapping. |
| `profileSwitchHotkeys` | `[{hotkey, targetProfile}]` | `[]` | `targetProfile` is a file name, e.g. `"pvp.json"`. |
| `hotkeyCycleAllClientsForward`, `hotkeyCycleAllClientsBackward` | keys | | All logged-in clients, in `characters` order, then the rest. |
| `cycleAllClientsRespectExclusions` | bool | `false` | Skip excluded characters in the above. |
| `hotkeyPreviousClient` | keys | | Switch to the open EVE client focused most recently before the focused window, so pressing it again flips back. |
| `hotkeyCycleNotLoggedInForward`, `hotkeyCycleNotLoggedInBackward` | keys | | Login-screen clients, oldest logout first. |
| `hotkeyReturnToLastApp` | keys | | Focus the last non-EVE window. |
| `appHotkeys` | `[{hotkey, executableName}]` | `[]` | Focus the frontmost window of that executable; nothing if not running. |
| `hotkeyCycleAppsForward`, `hotkeyCycleAppsBackward` | keys | | Step through running `appHotkeys` apps in list order. |
| `urlHotkeys` | `[{hotkey, url}]` | `[]` | Open `url` in the default browser; only `http://` and `https://` links open. |
| `oreTable` | `[{name, price}]` | `[]` | ISK/unit overrides, 0–1e12. A name also covers its grade variants (`Veldspar` → `Veldspar II-Grade`). Others use built-in Jita prices. |
| `orePriceRefresh` | enum | `Never` | `Never`, `OneDay`, `SevenDays`, `ThirtyDays`. Prices older than this, or never fetched, are fetched again in the background and saved. Checked hourly, and only while no EVE client is open. |
| `orePricesFetchedAtSeconds` | int | `0` | Unix time of the last price fetch. |
| `evestarsEnabled` | bool | `true` | Off, the map and Intel Panel drop their right-click destinations, and the map its Avoid System, whatever `evestarsToken` holds. |
| `evestarsToken` | string | `""` | Eve Stars API token. Set, it adds the map's and Intel Panel's right-click destinations, and to the map Spread Over Constellation, Show Route, Avoid System and Ansiblex gates. Routes avoid the account's saved avoid list, which Avoid System changes; a read-only token can't. Always saved empty: the token goes in `evestarsTokenProtected`. One typed in here by hand is read and encrypted when the app starts. Left out of the log. |
| `evestarsTokenProtected` | string | `""` | `evestarsToken` encrypted with Windows DPAPI, in base64. Only the Windows account that saved it can decrypt it, so after moving this file to another account or PC, enter the token again. |

### chatlog

Reads EVE's chat and game logs on a worker thread. Required by system names, notifications from game events, combat, mining, bounty and travel. Profiles saved before it moved here kept their own; the first start after the move takes the last-used profile's.

| Key | Type | Default | Range | Notes |
|---|---|---|---|---|
| `chatlog.enabled` | bool | `false` | | |
| `chatlog.chatlogDir` | string | `""` | | `""` = `<Documents>\EVE\logs\Chatlogs` (follows OneDrive redirection). On Linux, Documents is in the first Wine or Proton prefix that has EVE's logs: `WINEPREFIX`, then EVE's Proton prefix in each Steam library, then each Lutris (`~/Games`) or Bottles prefix, then `~/.wine`. While a folder is missing, a running client's own prefix replaces it and is saved. `%VAR%` expanded; unknown variables kept literally. On Windows, `/` is read as `\`. |
| `chatlog.gamelogDir` | string | `""` | | As above, `Gamelogs`. |
| `chatlog.pollIntervalMs` | int | `250` | 100–5000 | Gamelogs are read on every poll. One channel's logs take turns, so one is read on each poll, and Local is read once a second unless a chat alert follows it. Polling pauses while no clients are running. |
| `chatlog.idlePollThreshold` | int | `600` | 1–1000 | Idle polls before a file's poll interval doubles. |
| `chatlog.maxPollMultiplier` | int | `1` | 1–8 | Backoff cap. Any change resets to 1×. |

## Command line and protocol

| Argument | Effect |
|---|---|
| `--profile <file>`, `-p <file>` | Load this profile instead of `lastUsedProfile`. |
| `--config` | Open the config dialog. A second launch that names no other window forwards this to the running instance. |
| `--map`, `--intel`, `--history` | Turn on the map, the Intel Panel or Alert History and bring it forward, in the running instance if there is one. An Intel Panel attached to the map opens the map with it. Does nothing in Simple Mode. |
| `--protocol <url>` | Forward a protocol URL to the running instance and exit. |

`evemajpreview://` URLs are forwarded to the running instance and dropped if none is running. While `autoRegisterProtocol` is on, registered under `HKCU\Software\Classes\evemajpreview` (no admin) with the current executable's path; re-registered at startup if the exe has moved. Turning it off, or uninstalling, removes the handler if it points at this copy. Names are percent-encoded (`%20` for a space); `+` is kept as written. URLs that close clients or exit the app run only with their [`protocolLinks`](#global-settings) setting on.

| URL | Effect |
|---|---|
| `evemajpreview://switch/<character>` | Activate that character. |
| `evemajpreview://profile/<file>` | Load `<file>` (e.g. `pvp.json`, case-insensitive). Invalid or missing → `default.json`. |
| `evemajpreview://hotkey/<action>` | Run a global hotkey action. |
| `evemajpreview://group/<action>/<group>` | Run a [hotkey group](#hotkeygroups) action on the group with that name (case-insensitive). |
| `evemajpreview://config` | Open the config dialog. |
| `evemajpreview://map`, `evemajpreview://intel`, `evemajpreview://history` | As `--map`, `--intel` and `--history`. Unlike the `hotkey/toggle_…` actions, they never hide a panel already shown. |

| Group action | Same as |
|---|---|
| `next`, `previous` | `forwardKey`, `backwardKey`, cycling this group alone even if its key is shared |
| `assign` | `assignKey` |
| `minimize` | `minimizeKey` |
| `close` | `closeKey` |

| Action | Same as |
|---|---|
| `minimize_all` | `hotkeyMinimizeAll` |
| `close_all` | `hotkeyCloseAll` |
| `close_active` | `hotkeyCloseActive` |
| `toggle_visibility` | `hotkeyToggleVisibility` |
| `toggle_auto_minimize` | `hotkeyToggleAutoMinimize` |
| `toggle_alert_mute` | `hotkeyToggleAlertMute` |
| `toggle_exclusion` | `hotkeyToggleExclusion` |
| `next_excluded`, `previous_excluded` | `hotkeyNextExcluded`, `hotkeyPreviousExcluded` |
| `suspend_hotkeys` | `hotkeySuspend` |
| `cycle_notified`, `previous_notified` | `hotkeyCycleNotified`, `hotkeyPreviousNotified` |
| `move_to_saved_positions` | `hotkeyMoveToSavedPositions` |
| `exit_app` | `hotkeyExitApp` |
| `next_profile`, `previous_profile` | `hotkeyNextProfile`, `hotkeyPreviousProfile` |
| `next_all_clients`, `previous_all_clients` | `hotkeyCycleAllClientsForward`, `…Backward` |
| `previous_client` | `hotkeyPreviousClient` |
| `next_not_logged_in`, `previous_not_logged_in` | `hotkeyCycleNotLoggedInForward`, `…Backward` |
| `return_to_last_app` | `hotkeyReturnToLastApp` |
| `next_app`, `previous_app` | `hotkeyCycleAppsForward`, `…Backward` |
| `toggle_dragging` | `hotkeyToggleDragging` |
| `toggle_travel_mode` | `hotkeyToggleTravelMode` |
| `toggle_notification_history` | `hotkeyToggleNotificationHistory` |
| `clear_notification_history` | `hotkeyClearNotificationHistory` |
| `toggle_map_panel` | `hotkeyToggleMapPanel` |
| `toggle_intel_panel` | `hotkeyToggleIntelPanel` |
| `toggle_panel_click_through` | `hotkeyTogglePanelClickThrough` |

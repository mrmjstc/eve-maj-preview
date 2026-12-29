//! Upgrades older settings JSON before it's parsed, so the loaders and the profile importer see the current schema; no I/O.
const std = @import("std");
const values = @import("import/values.zig");
const spaces_mod = @import("spaces.zig");
const wire = @import("wire.zig");

const Value = std.json.Value;

/// Profiles from before this saved positions in DPI-unaware pixels.
pub const DPI_AWARE_VERSION = 2;
/// Profiles from before thumbnailSpaces kept one fit region and a not-logged-in space as display settings.
const SPACES_VERSION = 3;
/// Profiles from before this kept the client list's and panels' settings in display, each name prefixed.
const PANELS_VERSION = 4;
/// Profiles from before this saved the old default amber as the list's active colour and focused border, rather than following the accent.
const FOLLOWS_ACCENT_VERSION = 5;
/// Profiles from before this showed the client list's rates only while the thumbnails' overlay was on.
const LIST_RATES_VERSION = 6;
/// Profiles from before this kept the client list's position in display.startX/startY, the unplaced thumbnails' start.
const LIST_POSITION_VERSION = 7;
/// Profiles from before this kept settings with the view that first showed them; see regroupFromViews.
const REGROUP_VERSION = 8;
/// Profiles from before this saved some keys in snake_case and some enum tags in lowercase; see camelFromSnake.
const CASE_VERSION = 9;
/// Profiles from before this kept each rate and alert text's font, background and place beside its other settings; see stylesIntoSections.
const STYLE_VERSION = 10;
/// Profiles from before this kept the name, badge and timer texts' settings flat in thumbnail; see textsIntoSections.
const TEXT_SECTIONS_VERSION = 11;
/// Profiles from before this showed a circle per laser, and waited 30 s before Mining Idle; see trendsFromLasers.
const TREND_VERSION = 12;
/// Profiles from before this had one switch for both DPS texts beside each one's own; see dpsSwitchesFromShared.
const DPS_SWITCHES_VERSION = 13;
/// Profiles from before this shared client list settings with the map and the thumbnails; see listSettingsApart.
const LIST_SETTINGS_VERSION = 14;
/// Profiles from before this had the client list average, refresh and count its rates by the overlays' settings; see listRatesApart.
const LIST_RATES_APART_VERSION = 15;
/// Profiles from before this saved the old default off-white as the ring round the map's selected system.
pub const WHITE_RING_VERSION = 16;

/// The amber both colours defaulted to before FOLLOWS_ACCENT_VERSION.
const OLD_ACCENT_DEFAULT: u32 = 0xFFD9A441;
/// What mapPanel.colors.selectionRingColor defaulted to before WHITE_RING_VERSION.
const OLD_RING_DEFAULT: u32 = 0xFFE8E6E1;
/// What mining.idleAlertWindowSeconds defaulted to before TREND_VERSION.
const OLD_IDLE_SECONDS = 30;
/// Section and key of each colour that follows the accent when unset.
const ACCENT_FOLLOWERS = [_]struct { section: []const u8, key: []const u8 }{
    .{ .section = "listView", .key = "activeColor" },
    .{ .section = "thumbnail", .key = "borderColor" },
};

/// The thumbnail settings the client list followed beside thumbnails, and what each defaulted to before LIST_SETTINGS_VERSION.
const LIST_FOLLOWED = [_]struct { from: []const []const u8, to: []const u8, default: Value }{
    .{ .from = &.{ "thumbnail", "borderColor" }, .to = "activeColor", .default = .null },
    .{ .from = &.{ "thumbnail", "useUniqueCharacterBorderColors" }, .to = "useUniqueActiveColors", .default = .{ .bool = false } },
    .{ .from = &.{ "thumbnail", "systemNameText", "color" }, .to = "systemNameColor", .default = .{ .string = "0xFFFFFFFF" } },
    .{ .from = &.{ "thumbnail", "systemNameText", "usesUniqueColors" }, .to = "useUniqueSystemColors", .default = .{ .bool = false } },
    .{ .from = &.{ "thumbnail", "hideWhenNoEveFocus" }, .to = "hideWhenNoEveFocus", .default = .{ .bool = false } },
    .{ .from = &.{ "thumbnail", "hideDebounceMs" }, .to = "hideDebounceMs", .default = .{ .integer = 500 } },
};

/// The overlays' rate settings the client list went by before LIST_RATES_APART_VERSION; its own have the same defaults.
const LIST_RATE_SETTINGS = [_]struct { section: []const u8, from: []const u8, to: []const u8 }{
    .{ .section = "combat", .from = "windowSeconds", .to = "dpsWindowSeconds" },
    .{ .section = "combat", .from = "updateIntervalMs", .to = "dpsUpdateIntervalMs" },
    .{ .section = "mining", .from = "windowSeconds", .to = "miningWindowSeconds" },
    .{ .section = "mining", .from = "updateIntervalMs", .to = "miningUpdateIntervalMs" },
    .{ .section = "mining", .from = "m3RateUnit", .to = "miningM3RateUnit" },
    .{ .section = "mining", .from = "iskRateUnit", .to = "miningIskRateUnit" },
    .{ .section = "bounty", .from = "windowSeconds", .to = "bountyWindowSeconds" },
    .{ .section = "bounty", .from = "updateIntervalMs", .to = "bountyUpdateIntervalMs" },
    .{ .section = "bounty", .from = "iskRateUnit", .to = "bountyIskRateUnit" },
};

/// Each client list rate's switch, and the overlay section whose `enabled` it used to need.
const LIST_RATES = [_]struct { key: []const u8, overlay: []const u8 }{
    .{ .key = "showIncomingDps", .overlay = "combat" },
    .{ .key = "showOutgoingDps", .overlay = "combat" },
    .{ .key = "showMiningRate", .overlay = "mining" },
    .{ .key = "showBountyRate", .overlay = "bounty" },
};

/// The thumbnail.notifications keys that only style the thumbnail's alert text, which go to thumbnail.alertText; the rest go to notifications.
const ALERT_TEXT_KEYS = [_][]const u8{ "position", "offset_x", "offset_y", "font_name", "font_size", "font_weight", "bg_color" };

/// A tracker's section whose keys, all but `tracking`, move to thumbnail.`text`, its `enabled` as `shown`.
const TEXT_SPLITS = [_]TextSplit{
    .{ .section = "combat", .text = "combatText", .tracking = &.{ "window_seconds", "update_interval_ms", "damage_alert_excluded_weapons" } },
    .{ .section = "mining", .text = "miningText", .tracking = &.{ "window_seconds", "update_interval_ms", "idle_alert_window_seconds", "idle_alert_threshold", "stopped_alert_window_seconds", "m3_rate_unit", "isk_rate_unit" } },
    .{ .section = "bounty", .text = "bountyText", .tracking = &.{ "window_seconds", "update_interval_ms", "isk_rate_unit" } },
    .{ .section = "resources", .text = "resourcesText", .tracking = &.{"update_interval_ms"} },
    .{ .section = "ping", .text = "pingText", .tracking = &.{"update_interval_ms"} },
};

/// The History Panel's settings the Intel Panel used to follow, copied so it keeps looking the same.
const INTEL_LIST_KEYS = [_][]const u8{ "fontName", "fontSize", "fontWeight", "showTimestamp", "mergeEnabled", "mergeWindowSec" };

/// Sections, by path from the root, whose keys were saved in snake_case at any depth.
const SNAKE_SECTIONS = [_][]const []const u8{
    &.{ "thumbnail", "alertText" },
    &.{ "thumbnail", "combatText" },
    &.{ "thumbnail", "miningText" },
    &.{ "thumbnail", "bountyText" },
    &.{ "thumbnail", "resourcesText" },
    &.{ "thumbnail", "pingText" },
    &.{"combat"},
    &.{"mining"},
    &.{"bounty"},
    &.{"resources"},
    &.{"ping"},
    &.{"travel"},
    &.{"notifications"},
    &.{"chatAlerts"},
    &.{"windowFilters"},
};

/// Enum values, by section and renamed key, saved in lowercase.
const LOWERCASE_TAGS = [_]struct { section: []const u8, key: []const u8 }{
    .{ .section = "mining", .key = "m3RateUnit" },
    .{ .section = "mining", .key = "iskRateUnit" },
    .{ .section = "bounty", .key = "iskRateUnit" },
    .{ .section = "travel", .key = "thresholdMode" },
};

/// The keys of a text's style, which moved into its `style`.
const STYLE_KEYS = [_][]const u8{ "position", "offsetX", "offsetY", "fontName", "fontSize", "fontWeight", "bgColor" };

/// The thumbnail texts whose style keys moved into their `style`.
const STYLED_TEXTS = [_][]const u8{ "alertText", "miningText", "bountyText", "resourcesText", "pingText" };

/// combatText's two texts, which took the keys named after them.
const DPS_TEXTS = [_]PrefixedText{
    .{ .prefix = "incoming", .section = "incoming", .renames = &.{.{ .old = "showIncoming", .new = "shown" }} },
    .{ .prefix = "outgoing", .section = "outgoing", .renames = &.{.{ .old = "showOutgoing", .new = "shown" }} },
};

/// The thumbnail's own texts, which took the keys named after them.
const THUMBNAIL_TEXTS = [_]PrefixedText{
    .{ .prefix = "characterName", .section = "characterNameText", .renames = &.{
        .{ .old = "showCharacterName", .new = "shown" },
        .{ .old = "useUniqueCharacterNameColors", .new = "usesUniqueColors" },
    } },
    .{ .prefix = "systemName", .section = "systemNameText", .renames = &.{
        .{ .old = "showSystemName", .new = "shown" },
        .{ .old = "useUniqueSystemColors", .new = "usesUniqueColors" },
    } },
    .{ .prefix = "quickGroupBadge", .section = "quickGroupBadgeText", .renames = &.{.{ .old = "showQuickGroupBadge", .new = "shown" }} },
    .{ .prefix = "sessionTimer", .section = "sessionTimerText", .renames = &.{.{ .old = "showSessionTimer", .new = "shown" }} },
};

const REGROUP_MOVES = [_]SectionMove{
    .{ .from = "mapPanel", .old = "intelShrinkSec", .to = "intel", .new = "shrinkSec" },
    .{ .from = "mapPanel", .old = "intelShowClear", .to = "intel", .new = "showClear" },
};

const PANEL_MOVES = [_]Move{
    .{ .old = "listViewOrder", .section = "listView", .new = "order" },
    .{ .old = "rememberListViewPosition", .section = "listView", .new = "rememberPosition" },
    .{ .old = "listViewAlwaysOnTop", .section = "listView", .new = "alwaysOnTop" },
    .{ .old = "listViewOpacity", .section = "listView", .new = "opacity" },
    .{ .old = "listViewColumns", .section = "listView", .new = "columns" },
    .{ .old = "listViewColumnWidth", .section = "listView", .new = "columnWidth" },
    .{ .old = "listViewFontName", .section = "listView", .new = "fontName" },
    .{ .old = "listViewFontSize", .section = "listView", .new = "fontSize" },
    .{ .old = "listViewFontWeight", .section = "listView", .new = "fontWeight" },
    .{ .old = "listViewIndicatorStyle", .section = "listView", .new = "indicatorStyle" },
    .{ .old = "listViewShowSystemName", .section = "listView", .new = "showSystemName" },
    .{ .old = "listViewSystemNameColor", .section = "listView", .new = "systemNameColor" },
    .{ .old = "listViewUseUniqueSystemColors", .section = "listView", .new = "useUniqueSystemColors" },
    .{ .old = "listViewUseUniqueCharacterNameColors", .section = "listView", .new = "useUniqueCharacterNameColors" },
    .{ .old = "listViewActiveColor", .section = "listView", .new = "activeColor" },
    .{ .old = "listViewUseUniqueActiveColors", .section = "listView", .new = "useUniqueActiveColors" },
    .{ .old = "listViewShowNotifications", .section = "listView", .new = "showNotifications" },
    .{ .old = "listViewNotificationColor", .section = "listView", .new = "notificationColor" },
    .{ .old = "listViewShowIncomingDps", .section = "listView", .new = "showIncomingDps" },
    .{ .old = "listViewShowIncomingPrefix", .section = "listView", .new = "showIncomingPrefix" },
    .{ .old = "listViewIncomingDpsColor", .section = "listView", .new = "incomingDpsColor" },
    .{ .old = "listViewShowOutgoingDps", .section = "listView", .new = "showOutgoingDps" },
    .{ .old = "listViewShowOutgoingPrefix", .section = "listView", .new = "showOutgoingPrefix" },
    .{ .old = "listViewOutgoingDpsColor", .section = "listView", .new = "outgoingDpsColor" },
    .{ .old = "listViewShowMiningRate", .section = "listView", .new = "showMiningRate" },
    .{ .old = "listViewShowMiningPrefix", .section = "listView", .new = "showMiningPrefix" },
    .{ .old = "listViewMiningRateColor", .section = "listView", .new = "miningRateColor" },
    .{ .old = "listViewShowBountyRate", .section = "listView", .new = "showBountyRate" },
    .{ .old = "listViewShowBountyPrefix", .section = "listView", .new = "showBountyPrefix" },
    .{ .old = "listViewBountyRateColor", .section = "listView", .new = "bountyRateColor" },
    .{ .old = "listViewHideWhenNoEveFocus", .section = "listView", .new = "hideWhenNoEveFocus" },
    .{ .old = "listViewHideDebounceMs", .section = "listView", .new = "hideDebounceMs" },
    .{ .old = "showNotifInfoPanel", .section = "historyPanel", .new = "show" },
    .{ .old = "notifInfoPanelX", .section = "historyPanel", .new = "x" },
    .{ .old = "notifInfoPanelY", .section = "historyPanel", .new = "y" },
    .{ .old = "notifInfoPanelWidth", .section = "historyPanel", .new = "width" },
    .{ .old = "notifInfoPanelHeight", .section = "historyPanel", .new = "height" },
    .{ .old = "rememberNotifInfoPanelPosition", .section = "historyPanel", .new = "rememberPosition" },
    .{ .old = "notifInfoPanelAlwaysOnTop", .section = "historyPanel", .new = "alwaysOnTop" },
    .{ .old = "hideNotifInfoPanelWhenNoCharacters", .section = "historyPanel", .new = "hideWhenNoCharacters" },
    .{ .old = "hideNotifInfoPanelWhenNoEveFocus", .section = "historyPanel", .new = "hideWhenNoEveFocus" },
    .{ .old = "notifInfoPanelHideDebounceMs", .section = "historyPanel", .new = "hideDebounceMs" },
    .{ .old = "notifInfoPanelOpacity", .section = "historyPanel", .new = "opacity" },
    .{ .old = "notifInfoPanelFontName", .section = "historyPanel", .new = "fontName" },
    .{ .old = "notifInfoPanelFontSize", .section = "historyPanel", .new = "fontSize" },
    .{ .old = "notifInfoPanelFontWeight", .section = "historyPanel", .new = "fontWeight" },
    .{ .old = "notifInfoPanelMaxRows", .section = "historyPanel", .new = "maxRows" },
    .{ .old = "notifInfoPanelShowTimestamp", .section = "historyPanel", .new = "showTimestamp" },
    .{ .old = "notifInfoPanelMergeEnabled", .section = "historyPanel", .new = "mergeEnabled" },
    .{ .old = "notifInfoPanelMergeWindowSec", .section = "historyPanel", .new = "mergeWindowSec" },
    .{ .old = "notifInfoPanelShowCategoryFilters", .section = "historyPanel", .new = "showCategoryFilters" },
    .{ .old = "notifInfoPanelShowFleet", .section = "historyPanel", .new = "showFleet" },
    .{ .old = "notifInfoPanelShowMining", .section = "historyPanel", .new = "showMining" },
    .{ .old = "notifInfoPanelShowCombat", .section = "historyPanel", .new = "showCombat" },
    .{ .old = "notifInfoPanelShowNavigation", .section = "historyPanel", .new = "showNavigation" },
    .{ .old = "notifInfoPanelShowChat", .section = "historyPanel", .new = "showChat" },
    .{ .old = "notifInfoPanelShowGeneral", .section = "historyPanel", .new = "showGeneral" },
    .{ .old = "showMapPanel", .section = "mapPanel", .new = "show" },
    .{ .old = "mapPanelX", .section = "mapPanel", .new = "x" },
    .{ .old = "mapPanelY", .section = "mapPanel", .new = "y" },
    .{ .old = "mapPanelWidth", .section = "mapPanel", .new = "width" },
    .{ .old = "mapPanelHeight", .section = "mapPanel", .new = "height" },
    .{ .old = "mapPanelAlwaysOnTop", .section = "mapPanel", .new = "alwaysOnTop" },
    .{ .old = "rememberMapPanelPosition", .section = "mapPanel", .new = "rememberPosition" },
    .{ .old = "hideMapPanelWhenNoCharacters", .section = "mapPanel", .new = "hideWhenNoCharacters" },
    .{ .old = "hideMapPanelWhenNoEveFocus", .section = "mapPanel", .new = "hideWhenNoEveFocus" },
    .{ .old = "mapPanelHideDebounceMs", .section = "mapPanel", .new = "hideDebounceMs" },
    .{ .old = "mapPanelOpacity", .section = "mapPanel", .new = "opacity" },
    .{ .old = "mapPanelFontName", .section = "mapPanel", .new = "fontName" },
    .{ .old = "mapPanelFontSize", .section = "mapPanel", .new = "fontSize" },
    .{ .old = "mapPanelFontWeight", .section = "mapPanel", .new = "fontWeight" },
    .{ .old = "mapPanelRegionId", .section = "mapPanel", .new = "regionId" },
    .{ .old = "mapPanelExtraRegionId1", .section = "mapPanel", .new = "extraRegionId1" },
    .{ .old = "mapPanelExtraRegionId2", .section = "mapPanel", .new = "extraRegionId2" },
    .{ .old = "mapPanelExtraRegionId3", .section = "mapPanel", .new = "extraRegionId3" },
    .{ .old = "mapPanelFollowActive", .section = "mapPanel", .new = "followActive" },
    .{ .old = "mapPanelMetric", .section = "mapPanel", .new = "metric" },
    .{ .old = "mapPanelLiveStats", .section = "mapPanel", .new = "liveStats" },
    .{ .old = "mapPanelShowStorms", .section = "mapPanel", .new = "showStorms" },
    .{ .old = "mapPanelShowIncursions", .section = "mapPanel", .new = "showIncursions" },
    .{ .old = "mapPanelShowIntel", .section = "mapPanel", .new = "showIntel" },
    .{ .old = "mapPanelIntelShrinkSec", .section = "mapPanel", .new = "intelShrinkSec" },
    .{ .old = "mapPanelIntelShowClear", .section = "mapPanel", .new = "intelShowClear" },
    .{ .old = "mapPanelRoutePreference", .section = "mapPanel", .new = "routePreference" },
    .{ .old = "mapPanelRouteAnsiblex", .section = "mapPanel", .new = "routeAnsiblex" },
    .{ .old = "mapPanelRouteEveryWaypoint", .section = "mapPanel", .new = "routeEveryWaypoint" },
    .{ .old = "mapPanelRouteAvoidZone1", .section = "mapPanel", .new = "routeAvoidZone1" },
    .{ .old = "mapPanelRouteAvoidZone2", .section = "mapPanel", .new = "routeAvoidZone2" },
    .{ .old = "mapPanelRouteAvoidZone3", .section = "mapPanel", .new = "routeAvoidZone3" },
    .{ .old = "mapPanelRouteAvoidZone4", .section = "mapPanel", .new = "routeAvoidZone4" },
    .{ .old = "mapPanelRouteAvoidZone5", .section = "mapPanel", .new = "routeAvoidZone5" },
    .{ .old = "showIntelPanel", .section = "intelPanel", .new = "show" },
    .{ .old = "intelPanelAttached", .section = "intelPanel", .new = "attached" },
    .{ .old = "intelPanelX", .section = "intelPanel", .new = "x" },
    .{ .old = "intelPanelY", .section = "intelPanel", .new = "y" },
    .{ .old = "intelPanelWidth", .section = "intelPanel", .new = "width" },
    .{ .old = "intelPanelHeight", .section = "intelPanel", .new = "height" },
    .{ .old = "rememberIntelPanelPosition", .section = "intelPanel", .new = "rememberPosition" },
    .{ .old = "intelPanelAlwaysOnTop", .section = "intelPanel", .new = "alwaysOnTop" },
    .{ .old = "hideIntelPanelWhenNoCharacters", .section = "intelPanel", .new = "hideWhenNoCharacters" },
    .{ .old = "hideIntelPanelWhenNoEveFocus", .section = "intelPanel", .new = "hideWhenNoEveFocus" },
    .{ .old = "intelPanelHideDebounceMs", .section = "intelPanel", .new = "hideDebounceMs" },
    .{ .old = "intelPanelOpacity", .section = "intelPanel", .new = "opacity" },
    .{ .old = "intelPanelColorSystemNames", .section = "intelPanel", .new = "colorSystemNames" },
};

/// A display setting that moved into its own section under a new name.
const Move = struct { old: []const u8, section: []const u8, new: []const u8 };

const TextSplit = struct { section: []const u8, text: []const u8, tracking: []const []const u8 };

/// A text whose keys were each `prefix`ed, e.g. incomingFontSize, beside those named in `renames`.
const PrefixedText = struct { prefix: []const u8, section: []const u8, renames: []const Rename };

const Rename = struct { old: []const u8, new: []const u8 };

/// A setting that moved from one section to another under a new name.
const SectionMove = struct { from: []const u8, old: []const u8, to: []const u8, new: []const u8 };

/// A profile already on the current schema is left alone.
pub fn upgradeProfile(arena: std.mem.Allocator, root: *Value) !void {
    try spacesFromDisplay(arena, root);
    try placementModeFromSpaces(arena, root);
    try panelsFromDisplay(arena, root);
    followAccentFromOldDefault(root);
    try listRatesFromOverlays(arena, root);
    try listPositionFromStart(arena, root);
    try regroupFromViews(arena, root);
    try camelFromSnake(arena, root);
    try stylesIntoSections(arena, root);
    try textsIntoSections(arena, root);
    try trendsFromLasers(arena, root);
    try dpsSwitchesFromShared(arena, root);
    try listSettingsApart(arena, root);
    try listRatesApart(arena, root);
    whitenOldDefaultRing(root);
}

/// A profile's own chatlog section, from before Log Monitoring was shared by every profile; null when it has none.
pub fn profileChatlog(root: Value) ?Value {
    if (root != .object) return null;
    const section = root.object.get("chatlog") orelse return null;
    return if (section == .object) section else null;
}

/// The global settings already hold the shared chatlog section, so no profile's is taken.
pub fn hasSharedChatlog(global_root: Value) bool {
    return global_root == .object and global_root.object.contains("chatlog");
}

/// Unsets a colour still at the old default, so it follows the accent; one set by hand to anything else stays.
fn followAccentFromOldDefault(root: *Value) void {
    if (!isBefore(root, FOLLOWS_ACCENT_VERSION)) return;
    for (ACCENT_FOLLOWERS) |follower| {
        if (root.object.getPtr(follower.section)) |section| unsetOldColor(section, follower.key, OLD_ACCENT_DEFAULT);
    }
}

/// Unsets a ring still at the old default, so it takes the new one; one set by hand to anything else stays.
fn whitenOldDefaultRing(root: *Value) void {
    if (!isBefore(root, WHITE_RING_VERSION)) return;
    if (valueAt(root, &.{ "mapPanel", "colors" })) |colors| unsetOldColor(colors, "selectionRingColor", OLD_RING_DEFAULT);
}

/// Leaves anything but `old_default` alone.
fn unsetOldColor(section: *Value, key: []const u8, old_default: u32) void {
    if (colorAt(section.*, key) == old_default) _ = section.object.orderedRemove(key);
}

/// Null unless `section` is an object with a colour under `key`.
fn colorAt(section: Value, key: []const u8) ?u32 {
    const text = values.stringAt(section, key) orelse return null;
    return wire.parseHexColor(text) catch null;
}

/// Keeps each list rate shown only where its overlay was on; a hidden one is unset, as the switches now default to hidden.
fn listRatesFromOverlays(arena: std.mem.Allocator, root: *Value) !void {
    if (!isBefore(root, LIST_RATES_VERSION)) return;
    for (LIST_RATES) |rate| {
        const is_overlay_on = values.boolAt(root.object.get(rate.overlay), "enabled") orelse false;
        const was_shown = values.boolAt(root.object.get("listView"), rate.key) orelse true;
        if (is_overlay_on and was_shown) {
            const list_view = try sectionObject(arena, root, "listView") orelse return;
            try list_view.put(arena, rate.key, .{ .bool = true });
        } else if (root.object.getPtr("listView")) |list_view| {
            if (list_view.* == .object) _ = list_view.object.orderedRemove(rate.key);
        }
    }
}

/// Copies, not moves: startX/startY stay where unplaced thumbnails line up.
fn listPositionFromStart(arena: std.mem.Allocator, root: *Value) !void {
    if (!isBefore(root, LIST_POSITION_VERSION)) return;
    const display = root.object.get("display") orelse return;
    if (display != .object) return;
    if (values.get(display, "startX") == null and values.get(display, "startY") == null) return;
    const list_view = try sectionObject(arena, root, "listView") orelse return;
    try copy(arena, list_view, display, "startX", "x");
    try copy(arena, list_view, display, "startY", "y");
}

/// Moves settings out of the view that first showed them; one already in its new section wins, so a part-migrated profile migrates again.
fn regroupFromViews(arena: std.mem.Allocator, root: *Value) !void {
    if (!isBefore(root, REGROUP_VERSION)) return;
    try alertsFromThumbnail(arena, root);
    for (TEXT_SPLITS) |split| try textFromTracker(arena, root, split);
    for (REGROUP_MOVES) |move| {
        const value = values.get(root.object.get(move.from), move.old) orelse continue;
        const section = try sectionObject(arena, root, move.to) orelse continue;
        if (section.get(move.new) == null) try section.put(arena, move.new, value);
        // Looked up again, as making the new section can move the old one.
        if (root.object.getPtr(move.from)) |from| _ = from.object.orderedRemove(move.old);
    }
    const history_panel = root.object.get("historyPanel") orelse return;
    if (history_panel != .object) return;
    const intel_panel = try sectionObject(arena, root, "intelPanel") orelse return;
    for (INTEL_LIST_KEYS) |key| {
        const value = values.get(history_panel, key) orelse continue;
        if (intel_panel.get(key) == null) try intel_panel.put(arena, key, value);
    }
}

/// Splits thumbnail.notifications into notifications and thumbnail.alertText; a key already in its new section wins.
fn alertsFromThumbnail(arena: std.mem.Allocator, root: *Value) !void {
    const old = values.get(root.object.get("thumbnail"), "notifications") orelse return;
    if (old != .object) return;
    const behaviour = try sectionObject(arena, root, "notifications") orelse return;
    // Looked up after making notifications, which can move it.
    const thumbnail = root.object.getPtr("thumbnail") orelse return;
    const alert_text = try objectIn(arena, &thumbnail.object, "alertText") orelse return;
    var it = old.object.iterator();
    while (it.next()) |entry| {
        const section = if (isAlertTextKey(entry.key_ptr.*)) alert_text else behaviour;
        if (section.get(entry.key_ptr.*) == null) try section.put(arena, entry.key_ptr.*, entry.value_ptr.*);
    }
    _ = thumbnail.object.orderedRemove("notifications");
}

fn isAlertTextKey(key: []const u8) bool {
    return isListed(&ALERT_TEXT_KEYS, key);
}

/// Moves a rate text's keys out of its tracker's section into thumbnail; a key already there wins.
fn textFromTracker(arena: std.mem.Allocator, root: *Value, split: TextSplit) !void {
    const tracker = root.object.getPtr(split.section) orelse return;
    if (tracker.* != .object) return;
    var moved: std.ArrayList([]const u8) = .empty;
    var it = tracker.object.iterator();
    while (it.next()) |entry| {
        if (!isListed(split.tracking, entry.key_ptr.*)) try moved.append(arena, entry.key_ptr.*);
    }
    if (moved.items.len == 0) return;
    // Copied out first, as making the thumbnail section can move the tracker's.
    const old = tracker.*;
    const thumbnail = try sectionObject(arena, root, "thumbnail") orelse return;
    const text = try objectIn(arena, thumbnail, split.text) orelse return;
    for (moved.items) |key| {
        const new_key = if (std.mem.eql(u8, key, "enabled")) "shown" else key;
        if (text.get(new_key) == null) try text.put(arena, new_key, old.object.get(key).?);
    }
    const section = root.object.getPtr(split.section) orelse return;
    for (moved.items) |key| _ = section.object.orderedRemove(key);
}

fn isListed(list: []const []const u8, key: []const u8) bool {
    for (list) |listed| {
        if (std.mem.eql(u8, listed, key)) return true;
    }
    return false;
}

/// Renames to the camelCase keys and TitleCase tags wire.zig saves.
fn camelFromSnake(arena: std.mem.Allocator, root: *Value) !void {
    if (!isBefore(root, CASE_VERSION)) return;
    for (SNAKE_SECTIONS) |path| {
        if (valueAt(root, path)) |section| try camelKeys(arena, section);
    }
    for (LOWERCASE_TAGS) |tag| {
        const section = root.object.getPtr(tag.section) orelse continue;
        try titleTag(arena, section, tag.key);
    }
    const chat_alerts = root.object.getPtr("chatAlerts") orelse return;
    if (chat_alerts.* != .array) return;
    for (chat_alerts.array.items) |*alert| try titleTag(arena, alert, "kind");
}

fn valueAt(root: *Value, path: []const []const u8) ?*Value {
    var value = root;
    for (path) |name| {
        if (value.* != .object) return null;
        value = value.object.getPtr(name) orelse return null;
    }
    return value;
}

/// Renames the keys of every object in `value`; a key already in camelCase wins over its snake_case twin.
fn camelKeys(arena: std.mem.Allocator, value: *Value) !void {
    switch (value.*) {
        .object => |*object| {
            var renamed: std.json.ObjectMap = .empty;
            var it = object.iterator();
            while (it.next()) |entry| {
                try camelKeys(arena, entry.value_ptr);
                const key = try camelKey(arena, entry.key_ptr.*);
                const was_camel = key.ptr == entry.key_ptr.ptr;
                const slot = try renamed.getOrPut(arena, key);
                if (!slot.found_existing or was_camel) slot.value_ptr.* = entry.value_ptr.*;
            }
            object.* = renamed;
        },
        .array => |*array| for (array.items) |*item| try camelKeys(arena, item),
        else => {},
    }
}

/// Borrows `key` when it has no underscore.
fn camelKey(arena: std.mem.Allocator, key: []const u8) ![]const u8 {
    if (std.mem.findScalar(u8, key, '_') == null) return key;
    var out: std.ArrayList(u8) = .empty;
    var starts_word = false;
    for (key) |char| {
        if (char == '_') {
            starts_word = true;
            continue;
        }
        try out.append(arena, if (starts_word) std.ascii.toUpper(char) else char);
        starts_word = false;
    }
    return out.items;
}

fn titleTag(arena: std.mem.Allocator, object: *Value, key: []const u8) !void {
    if (object.* != .object) return;
    const tag = object.object.getPtr(key) orelse return;
    if (tag.* != .string or tag.string.len == 0) return;
    const titled = try arena.dupe(u8, tag.string);
    titled[0] = std.ascii.toUpper(titled[0]);
    tag.* = .{ .string = titled };
}

/// Moves each text's style keys into its `style`, and combatText's incoming and outgoing keys into sections of their own; a key already moved wins.
fn stylesIntoSections(arena: std.mem.Allocator, root: *Value) !void {
    if (!isBefore(root, STYLE_VERSION)) return;
    const thumbnail = root.object.getPtr("thumbnail") orelse return;
    if (thumbnail.* != .object) return;
    for (STYLED_TEXTS) |name| {
        const text = thumbnail.object.getPtr(name) orelse continue;
        if (text.* != .object) continue;
        try styleIntoSection(arena, &text.object);
    }
    const combat = thumbnail.object.getPtr("combatText") orelse return;
    if (combat.* != .object) return;
    for (DPS_TEXTS) |text| try prefixedIntoSection(arena, &combat.object, text);
}

/// Moves each of the thumbnail's own texts' keys into a section of its own; a key already moved wins.
fn textsIntoSections(arena: std.mem.Allocator, root: *Value) !void {
    if (!isBefore(root, TEXT_SECTIONS_VERSION)) return;
    const thumbnail = root.object.getPtr("thumbnail") orelse return;
    if (thumbnail.* != .object) return;
    for (THUMBNAIL_TEXTS) |text| try prefixedIntoSection(arena, &thumbnail.object, text);
}

/// Whoever hid the laser circles gets the mark that replaced them hidden too; an alert wait still at the old default is unset, so it takes the new one.
fn trendsFromLasers(arena: std.mem.Allocator, root: *Value) !void {
    if (!isBefore(root, TREND_VERSION)) return;
    if (root.object.getPtr("listView")) |list_view| try renameKey(arena, list_view, .{ .old = "showMiningLasers", .new = "showMiningTrend" });
    if (root.object.getPtr("thumbnail")) |thumbnail| {
        if (thumbnail.* == .object) {
            if (thumbnail.object.getPtr("miningText")) |text| try renameKey(arena, text, .{ .old = "showLasers", .new = "showTrend" });
        }
    }
    const mining = root.object.getPtr("mining") orelse return;
    if (values.integerAt(mining.*, "idleAlertWindowSeconds") == OLD_IDLE_SECONDS) _ = mining.object.orderedRemove("idleAlertWindowSeconds");
}

/// A DPS text needed both switches on, so one hidden by either stays hidden.
fn dpsSwitchesFromShared(arena: std.mem.Allocator, root: *Value) !void {
    if (!isBefore(root, DPS_SWITCHES_VERSION)) return;
    const combat = valueAt(root, &.{ "thumbnail", "combatText" }) orelse return;
    if (combat.* != .object) return;
    const were_shown = values.boolAt(combat.*, "shown") orelse false;
    for (DPS_TEXTS) |text| {
        const section = try objectIn(arena, &combat.object, text.section) orelse continue;
        const was_shown = values.boolAt(.{ .object = section.* }, "shown") orelse true;
        try section.put(arena, "shown", .{ .bool = were_shown and was_shown });
    }
    _ = combat.object.orderedRemove("shown");
}

/// Copies what the map and, beside thumbnails, the client list were showing into their own settings.
fn listSettingsApart(arena: std.mem.Allocator, root: *Value) !void {
    if (!isBefore(root, LIST_SETTINGS_VERSION)) return;
    // Before the list's active colour is replaced below.
    if (values.get(root.object.get("listView"), "activeColor")) |active_color| {
        if (try sectionObject(arena, root, "mapPanel")) |map_panel| try map_panel.put(arena, "activeClientColor", active_color);
    }
    const view_mode = values.stringAt(root.object.get("display"), "viewMode") orelse return;
    if (!std.mem.eql(u8, view_mode, "ThumbnailsAndList")) return;
    const list_view = try sectionObject(arena, root, "listView") orelse return;
    for (LIST_FOLLOWED) |followed| {
        const value = if (valueAt(root, followed.from)) |thumbnail_value| thumbnail_value.* else followed.default;
        try list_view.put(arena, followed.to, value);
    }
}

/// Copies the overlays' rate settings into the client list's own.
fn listRatesApart(arena: std.mem.Allocator, root: *Value) !void {
    if (!isBefore(root, LIST_RATES_APART_VERSION)) return;
    for (LIST_RATE_SETTINGS) |setting| {
        const value = values.get(root.object.get(setting.section), setting.from) orelse continue;
        const list_view = try sectionObject(arena, root, "listView") orelse return;
        try list_view.put(arena, setting.to, value);
    }
}

/// A key already under its new name wins; nothing happens unless `section` holds an object.
fn renameKey(arena: std.mem.Allocator, section: *Value, rename: Rename) !void {
    if (section.* != .object) return;
    const old = section.object.fetchOrderedRemove(rename.old) orelse return;
    if (section.object.get(rename.new) == null) try section.object.put(arena, rename.new, old.value);
}

fn styleIntoSection(arena: std.mem.Allocator, text: *std.json.ObjectMap) !void {
    var style = objectOrEmpty(text.get("style"));
    for (STYLE_KEYS) |key| {
        const value = text.get(key) orelse continue;
        _ = text.orderedRemove(key);
        if (style.get(key) == null) try style.put(arena, key, value);
    }
    try text.put(arena, "style", .{ .object = style });
}

/// Moves `text`'s keys into its section without the prefix, its style keys into the section's `style`.
fn prefixedIntoSection(arena: std.mem.Allocator, parent: *std.json.ObjectMap, text: PrefixedText) !void {
    var moved: std.ArrayList([]const u8) = .empty;
    var it = parent.iterator();
    while (it.next()) |entry| {
        const key = entry.key_ptr.*;
        if (std.mem.eql(u8, key, text.section)) continue;
        const is_prefixed = key.len > text.prefix.len and std.mem.startsWith(u8, key, text.prefix) and std.ascii.isUpper(key[text.prefix.len]);
        if (is_prefixed or newKey(text.renames, key) != null) try moved.append(arena, key);
    }
    if (moved.items.len == 0) return;
    var section = objectOrEmpty(parent.get(text.section));
    var style = objectOrEmpty(section.get("style"));
    for (moved.items) |key| {
        const value = parent.get(key).?;
        _ = parent.orderedRemove(key);
        const new_key = newKey(text.renames, key) orelse try lowerFirst(arena, key[text.prefix.len..]);
        const target = if (isListed(&STYLE_KEYS, new_key)) &style else &section;
        if (target.get(new_key) == null) try target.put(arena, new_key, value);
    }
    try section.put(arena, "style", .{ .object = style });
    try parent.put(arena, text.section, .{ .object = section });
}

fn newKey(renames: []const Rename, key: []const u8) ?[]const u8 {
    for (renames) |rename| {
        if (std.mem.eql(u8, rename.old, key)) return rename.new;
    }
    return null;
}

/// `value`'s object, or a new one when it's missing or holds something else.
fn objectOrEmpty(value: ?Value) std.json.ObjectMap {
    const object = value orelse return .empty;
    return if (object == .object) object.object else .empty;
}

/// `word` must not be empty.
fn lowerFirst(arena: std.mem.Allocator, word: []const u8) ![]const u8 {
    const lowered = try arena.dupe(u8, word);
    lowered[0] = std.ascii.toLower(lowered[0]);
    return lowered;
}

/// Copies the old fit region and not-logged-in space into thumbnailSpaces.
fn spacesFromDisplay(arena: std.mem.Allocator, root: *Value) !void {
    if (!isBefore(root, SPACES_VERSION) or root.object.get("thumbnailSpaces") != null) return;
    const display = root.object.get("display") orelse return;
    if (display != .object) return;

    var spaces: std.json.Array = .init(arena);
    // First, so a client at the login screen keeps landing in its own space ahead of the catch-all.
    if (try rectFields(arena, display, "notLoggedInSpaceX", "notLoggedInSpaceY", "notLoggedInSpaceWidth", "notLoggedInSpaceHeight")) |fields| {
        var space = fields;
        try space.put(arena, "name", .{ .string = spaces_mod.LOGIN_SCREEN_NAME });
        try space.put(arena, "enabled", .{ .bool = values.boolAt(display, "notLoggedInSpaceEnabled") orelse false });
        try space.put(arena, "holdsLoginScreen", .{ .bool = true });
        try copy(arena, &space, display, "notLoggedInSpaceSpacing", "spacing");
        try copy(arena, &space, display, "notLoggedInSpaceLimitToThumbnailSize", "limitToThumbnailSize");
        try copy(arena, &space, display, "regionFitDirection", "direction");
        try spaces.append(.{ .object = space });
    }
    if (try rectFields(arena, display, "regionX", "regionY", "regionWidth", "regionHeight")) |fields| {
        var space = fields;
        const layout_mode = values.stringAt(display, "layoutMode") orelse "";
        try space.put(arena, "name", .{ .string = "Everyone" });
        try space.put(arena, "enabled", .{ .bool = std.mem.eql(u8, layout_mode, "RegionFit") });
        try space.put(arena, "takesUnassigned", .{ .bool = true });
        try space.put(arena, "takesLoginScreen", .{ .bool = true });
        try copy(arena, &space, display, "spacing", "spacing");
        try copy(arena, &space, display, "regionFitLimitToThumbnailSize", "limitToThumbnailSize");
        try copy(arena, &space, display, "regionFitDirection", "direction");
        try copy(arena, &space, display, "regionFitOrder", "order");
        try spaces.append(.{ .object = space });
    }
    if (spaces.items.len == 0) return;
    try root.object.put(arena, "thumbnailSpaces", .{ .array = spaces });
}

/// A new space object holding the region's x/y/width/height, or null unless all four are numbers.
fn rectFields(arena: std.mem.Allocator, display: Value, comptime x: []const u8, comptime y: []const u8, comptime width: []const u8, comptime height: []const u8) !?std.json.ObjectMap {
    const names = [_][]const u8{ x, y, width, height };
    const keys = [_][]const u8{ "x", "y", "width", "height" };
    var space: std.json.ObjectMap = .empty;
    for (names, keys) |name, key| {
        const value = values.integerAt(display, name) orelse return null;
        try space.put(arena, key, .{ .integer = value });
    }
    return space;
}

/// Before placementMode, any enabled space placed thumbnails, so a profile with one keeps them placed.
fn placementModeFromSpaces(arena: std.mem.Allocator, root: *Value) !void {
    if (root.* != .object) return;
    const spaces = root.object.get("thumbnailSpaces") orelse return;
    if (spaces != .array) return;
    const display = root.object.getPtr("display") orelse return;
    if (display.* != .object or display.object.get("placementMode") != null) return;
    for (spaces.array.items) |space| {
        if (!(values.boolAt(space, "enabled") orelse true)) continue;
        try display.object.put(arena, "placementMode", .{ .string = "ThumbnailSpaces" });
        return;
    }
}

/// Copies the client list's and panels' settings out of display; one already in its section wins.
fn panelsFromDisplay(arena: std.mem.Allocator, root: *Value) !void {
    if (!isBefore(root, PANELS_VERSION)) return;
    const display = root.object.get("display") orelse return;
    if (display != .object) return;
    for (PANEL_MOVES) |move| {
        const value = values.get(display, move.old) orelse continue;
        const section = try sectionObject(arena, root, move.section) orelse continue;
        if (section.get(move.new) == null) try section.put(arena, move.new, value);
    }
}

/// Whether `root` is an object saved before `version`; false for anything but an object.
fn isBefore(root: *const Value, version: i64) bool {
    return root.* == .object and (values.integerAt(root.*, "formatVersion") orelse 1) < version;
}

/// `name`'s object in `root`, made if missing; null if it holds something else.
fn sectionObject(arena: std.mem.Allocator, root: *Value, name: []const u8) !?*std.json.ObjectMap {
    return objectIn(arena, &root.object, name);
}

/// `name`'s object in `parent`, made if missing; null if it holds something else.
fn objectIn(arena: std.mem.Allocator, parent: *std.json.ObjectMap, name: []const u8) !?*std.json.ObjectMap {
    const entry = try parent.getOrPut(arena, name);
    if (!entry.found_existing) entry.value_ptr.* = .{ .object = .empty };
    if (entry.value_ptr.* != .object) return null;
    return &entry.value_ptr.object;
}

fn copy(arena: std.mem.Allocator, section: *std.json.ObjectMap, display: Value, from: []const u8, to: []const u8) !void {
    const value = values.get(display, from) orelse return;
    try section.put(arena, to, value);
}

const testing = std.testing;

fn migrated(arena: std.mem.Allocator, json: []const u8) !Value {
    var root = try std.json.parseFromSliceLeaky(Value, arena, json, .{});
    try upgradeProfile(arena, &root);
    return root;
}

test "an old fit region becomes an enabled catch-all space, login-screen clients included, with its settings" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":2,"display":{"layoutMode":"RegionFit","regionX":10,"regionY":20,"regionWidth":300,"regionHeight":200,
        \\"spacing":6,"regionFitOrder":"HotkeyGroups","regionFitDirection":"ColumnFirst_TTB_LTR","regionFitLimitToThumbnailSize":true}}
    );
    const spaces = root.object.get("thumbnailSpaces").?.array.items;
    try testing.expectEqual(1, spaces.len);
    const space = spaces[0];
    try testing.expectEqualStrings("Everyone", values.stringAt(space, "name").?);
    try testing.expectEqual(true, values.boolAt(space, "enabled").?);
    try testing.expectEqual(true, values.boolAt(space, "takesUnassigned").?);
    try testing.expectEqual(true, values.boolAt(space, "takesLoginScreen").?);
    try testing.expectEqual(300, values.integerAt(space, "width").?);
    try testing.expectEqual(6, values.integerAt(space, "spacing").?);
    try testing.expectEqualStrings("HotkeyGroups", values.stringAt(space, "order").?);
    try testing.expectEqualStrings("ColumnFirst_TTB_LTR", values.stringAt(space, "direction").?);
    try testing.expectEqual(true, values.boolAt(space, "limitToThumbnailSize").?);
}

test "the not-logged-in space comes first and holds the login screen" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":2,"display":{"layoutMode":"RegionFit","regionX":0,"regionY":0,"regionWidth":800,"regionHeight":400,
        \\"notLoggedInSpaceEnabled":true,"notLoggedInSpaceX":900,"notLoggedInSpaceY":0,"notLoggedInSpaceWidth":200,"notLoggedInSpaceHeight":100,"notLoggedInSpaceSpacing":4}}
    );
    const spaces = root.object.get("thumbnailSpaces").?.array.items;
    try testing.expectEqual(2, spaces.len);
    try testing.expectEqualStrings(spaces_mod.LOGIN_SCREEN_NAME, values.stringAt(spaces[0], "name").?);
    try testing.expectEqual(true, values.boolAt(spaces[0], "holdsLoginScreen").?);
    try testing.expectEqual(true, values.boolAt(spaces[0], "enabled").?);
    try testing.expectEqual(900, values.integerAt(spaces[0], "x").?);
    try testing.expectEqual(4, values.integerAt(spaces[0], "spacing").?);
    try testing.expectEqualStrings("Everyone", values.stringAt(spaces[1], "name").?);
}

test "a region drawn but left unused migrates as a disabled space" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":2,"display":{"layoutMode":"Custom","regionX":0,"regionY":0,"regionWidth":800,"regionHeight":400}}
    );
    const space = root.object.get("thumbnailSpaces").?.array.items[0];
    try testing.expectEqual(false, values.boolAt(space, "enabled").?);
}

test "a region missing a coordinate and a current profile are left alone" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const partial = try migrated(arena.allocator(),
        \\{"formatVersion":2,"display":{"layoutMode":"RegionFit","regionX":0,"regionY":0,"regionWidth":800}}
    );
    try testing.expect(partial.object.get("thumbnailSpaces") == null);
    const current = try migrated(arena.allocator(),
        \\{"formatVersion":3,"display":{"layoutMode":"RegionFit","regionX":0,"regionY":0,"regionWidth":800,"regionHeight":400}}
    );
    try testing.expect(current.object.get("thumbnailSpaces") == null);
}

test "a profile with an enabled space from before placementMode uses thumbnail spaces" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":3,"display":{},"thumbnailSpaces":[{"name":"Off","enabled":false},{"name":"On"}]}
    );
    try testing.expectEqualStrings("ThumbnailSpaces", values.stringAt(root.object.get("display").?, "placementMode").?);
}

test "a saved placementMode, or no enabled space, is left alone" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const saved = try migrated(arena.allocator(),
        \\{"formatVersion":3,"display":{"placementMode":"Manual"},"thumbnailSpaces":[{"name":"On"}]}
    );
    try testing.expectEqualStrings("Manual", values.stringAt(saved.object.get("display").?, "placementMode").?);
    const disabled = try migrated(arena.allocator(),
        \\{"formatVersion":3,"display":{},"thumbnailSpaces":[{"name":"Off","enabled":false}]}
    );
    try testing.expect(values.get(disabled.object.get("display").?, "placementMode") == null);
}

test "the client list's and panels' display settings move into their own sections, renamed" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":3,"display":{"startX":5,"listViewColumns":3,"showMapPanel":true,"mapPanelRouteAvoidZone2":true,
        \\"notifInfoPanelX":50,"rememberNotifInfoPanelPosition":false,"hideIntelPanelWhenNoEveFocus":true}}
    );
    try testing.expectEqual(3, values.integerAt(root.object.get("listView").?, "columns").?);
    try testing.expectEqual(true, values.boolAt(root.object.get("mapPanel").?, "show").?);
    try testing.expectEqual(true, values.boolAt(root.object.get("mapPanel").?, "routeAvoidZone2").?);
    try testing.expectEqual(50, values.integerAt(root.object.get("historyPanel").?, "x").?);
    try testing.expectEqual(false, values.boolAt(root.object.get("historyPanel").?, "rememberPosition").?);
    try testing.expectEqual(true, values.boolAt(root.object.get("intelPanel").?, "hideWhenNoEveFocus").?);
    try testing.expectEqual(5, values.integerAt(root.object.get("display").?, "startX").?);
}

test "the old default amber is unset so it follows the accent, and a picked colour stays" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":4,"listView":{"activeColor":"0xFFD9A441"},"thumbnail":{"borderColor":"0xFF112233"}}
    );
    try testing.expect(values.get(root.object.get("listView").?, "activeColor") == null);
    try testing.expectEqualStrings("0xFF112233", values.stringAt(root.object.get("thumbnail").?, "borderColor").?);
}

test "a current profile's amber is a picked colour and stays" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":5,"listView":{"activeColor":"0xFFD9A441"}}
    );
    try testing.expectEqualStrings("0xFFD9A441", values.stringAt(root.object.get("listView").?, "activeColor").?);
}

test "an old profile's list rates stay shown only where their overlay was on" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":5,"combat":{"enabled":true},"mining":{"enabled":false},"listView":{"showOutgoingDps":false}}
    );
    const list_view = root.object.get("listView").?;
    try testing.expectEqual(true, values.boolAt(list_view, "showIncomingDps").?);
    try testing.expect(values.get(list_view, "showOutgoingDps") == null);
    try testing.expect(values.get(list_view, "showMiningRate") == null);
    try testing.expect(values.get(list_view, "showBountyRate") == null);
    const current = try migrated(arena.allocator(),
        \\{"formatVersion":6,"listView":{"showMiningRate":true}}
    );
    try testing.expectEqual(true, values.boolAt(current.object.get("listView").?, "showMiningRate").?);
}

test "an old profile's client list takes its position from the thumbnails' start position, and a current profile's is left alone" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":6,"display":{"startX":120,"startY":340}}
    );
    try testing.expectEqual(120, values.integerAt(root.object.get("listView").?, "x").?);
    try testing.expectEqual(340, values.integerAt(root.object.get("listView").?, "y").?);
    try testing.expectEqual(120, values.integerAt(root.object.get("display").?, "startX").?);
    const current = try migrated(arena.allocator(),
        \\{"formatVersion":7,"display":{"startX":120},"listView":{"x":5}}
    );
    try testing.expectEqual(5, values.integerAt(current.object.get("listView").?, "x").?);
}

test "a panel setting already in its section wins, and a current profile's display is left alone" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const both = try migrated(arena.allocator(),
        \\{"formatVersion":3,"display":{"listViewColumns":3},"listView":{"columns":2}}
    );
    try testing.expectEqual(2, values.integerAt(both.object.get("listView").?, "columns").?);
    const current = try migrated(arena.allocator(),
        \\{"formatVersion":4,"display":{"listViewColumns":3}}
    );
    try testing.expect(current.object.get("listView") == null);
}

test "an old profile's alerts split into notifications and thumbnail.alertText" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":7,"thumbnail":{"width":300,"notifications":{"enabled":false,"color":"0xFF112233","font_size":14,"bg_color":"0x80000000","tts_volume":40,"type_configs":{"FleetInvite":{"enabled":false}}}}}
    );
    const notifications = root.object.get("notifications").?;
    try testing.expectEqual(false, values.boolAt(notifications, "enabled").?);
    try testing.expectEqualStrings("0xFF112233", values.stringAt(notifications, "color").?);
    try testing.expectEqual(40, values.integerAt(notifications, "ttsVolume").?);
    try testing.expect(values.get(values.get(notifications, "typeConfigs"), "FleetInvite") != null);
    try testing.expect(values.get(notifications, "fontSize") == null);
    const thumbnail = root.object.get("thumbnail").?;
    const alert_text = values.get(thumbnail, "alertText").?;
    try testing.expectEqual(14, values.integerAt(values.get(alert_text, "style"), "fontSize").?);
    try testing.expectEqualStrings("0x80000000", values.stringAt(values.get(alert_text, "style"), "bgColor").?);
    try testing.expect(values.get(alert_text, "color") == null);
    try testing.expect(values.get(thumbnail, "notifications") == null);
    try testing.expectEqual(300, values.integerAt(thumbnail, "width").?);
}

test "an alert setting already in its new section wins, and a regrouped profile's thumbnail alerts are left alone" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const both = try migrated(arena.allocator(),
        \\{"formatVersion":7,"thumbnail":{"notifications":{"tts_volume":40,"font_size":14},"alertText":{"font_size":20}},"notifications":{"tts_volume":70}}
    );
    try testing.expectEqual(70, values.integerAt(both.object.get("notifications").?, "ttsVolume").?);
    try testing.expectEqual(20, values.integerAt(values.get(values.get(both.object.get("thumbnail"), "alertText"), "style"), "fontSize").?);
    const current = try migrated(arena.allocator(),
        \\{"formatVersion":8,"thumbnail":{"notifications":{"tts_volume":40}}}
    );
    try testing.expect(current.object.get("notifications") == null);
}

test "an old profile's combat and mining texts move to thumbnail, enabled as shown, and the tracking stays" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":7,"combat":{"enabled":true,"window_seconds":30,"incoming_font_size":16,"damage_alert_excluded_weapons":"Smartbomb"},
        \\"mining":{"enabled":true,"show_isk_rate":false,"m3_rate_unit":"minute","idle_alert_threshold":3,"offset_x":12}}
    );
    const thumbnail = root.object.get("thumbnail").?;
    const combat_text = values.get(thumbnail, "combatText").?;
    try testing.expectEqual(true, values.boolAt(values.get(combat_text, "incoming"), "shown").?);
    try testing.expectEqual(16, values.integerAt(values.get(values.get(combat_text, "incoming"), "style"), "fontSize").?);
    const combat = root.object.get("combat").?;
    try testing.expect(values.get(combat, "enabled") == null);
    try testing.expect(values.get(combat, "incomingFontSize") == null);
    try testing.expectEqual(30, values.integerAt(combat, "windowSeconds").?);
    try testing.expectEqualStrings("Smartbomb", values.stringAt(combat, "damageAlertExcludedWeapons").?);
    const mining_text = values.get(thumbnail, "miningText").?;
    try testing.expectEqual(false, values.boolAt(mining_text, "showIskRate").?);
    try testing.expectEqual(12, values.integerAt(values.get(mining_text, "style"), "offsetX").?);
    const mining = root.object.get("mining").?;
    try testing.expectEqualStrings("Minute", values.stringAt(mining, "m3RateUnit").?);
    try testing.expectEqual(3, values.integerAt(mining, "idleAlertThreshold").?);
    try testing.expect(values.get(mining, "showIskRate") == null);
}

test "an old profile's bounty, resources and ping texts move to thumbnail, keeping their sampling" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":7,"bounty":{"enabled":true,"isk_rate_unit":"minute","position":"Center"},
        \\"resources":{"enabled":true,"show_ram":false,"update_interval_ms":5000},"ping":{"enabled":true,"offset_y":30}}
    );
    const thumbnail = root.object.get("thumbnail").?;
    try testing.expectEqualStrings("Center", values.stringAt(values.get(values.get(thumbnail, "bountyText"), "style"), "position").?);
    try testing.expectEqualStrings("Minute", values.stringAt(root.object.get("bounty"), "iskRateUnit").?);
    const resources_text = values.get(thumbnail, "resourcesText").?;
    try testing.expectEqual(true, values.boolAt(resources_text, "shown").?);
    try testing.expectEqual(false, values.boolAt(resources_text, "showRam").?);
    try testing.expectEqual(5000, values.integerAt(root.object.get("resources"), "updateIntervalMs").?);
    try testing.expectEqual(30, values.integerAt(values.get(values.get(thumbnail, "pingText"), "style"), "offsetY").?);
    try testing.expect(values.get(root.object.get("ping"), "enabled") == null);
}

test "a rate text setting already in thumbnail wins over its tracker's" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":7,"ping":{"enabled":true},"thumbnail":{"pingText":{"shown":false}}}
    );
    try testing.expectEqual(false, values.boolAt(values.get(root.object.get("thumbnail"), "pingText"), "shown").?);
    try testing.expect(values.get(root.object.get("ping"), "enabled") == null);
}

test "an old profile's intel pin settings move out of mapPanel, and a value already in intel wins" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":7,"mapPanel":{"intelShrinkSec":120,"intelShowClear":false,"showIntel":true}}
    );
    try testing.expectEqual(120, values.integerAt(root.object.get("intel").?, "shrinkSec").?);
    try testing.expectEqual(false, values.boolAt(root.object.get("intel").?, "showClear").?);
    try testing.expect(values.get(root.object.get("mapPanel").?, "intelShrinkSec") == null);
    try testing.expectEqual(true, values.boolAt(root.object.get("mapPanel").?, "showIntel").?);
    const both = try migrated(arena.allocator(),
        \\{"formatVersion":7,"mapPanel":{"intelShrinkSec":120},"intel":{"shrinkSec":60}}
    );
    try testing.expectEqual(60, values.integerAt(both.object.get("intel").?, "shrinkSec").?);
    try testing.expect(values.get(both.object.get("mapPanel").?, "intelShrinkSec") == null);
}

test "a display-era intel setting reaches intel through mapPanel" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":3,"display":{"mapPanelIntelShrinkSec":45}}
    );
    try testing.expectEqual(45, values.integerAt(root.object.get("intel").?, "shrinkSec").?);
}

test "the Intel Panel takes a copy of the History Panel's list settings, keeping any of its own" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":7,"historyPanel":{"fontSize":14,"showTimestamp":true,"mergeWindowSec":30,"maxRows":20},"intelPanel":{"mergeWindowSec":5}}
    );
    const intel_panel = root.object.get("intelPanel").?;
    try testing.expectEqual(14, values.integerAt(intel_panel, "fontSize").?);
    try testing.expectEqual(true, values.boolAt(intel_panel, "showTimestamp").?);
    try testing.expectEqual(5, values.integerAt(intel_panel, "mergeWindowSec").?);
    try testing.expect(values.get(intel_panel, "maxRows") == null);
    try testing.expectEqual(14, values.integerAt(root.object.get("historyPanel").?, "fontSize").?);
}

test "a regrouped profile's intel settings are left alone" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":8,"mapPanel":{"intelShrinkSec":120},"historyPanel":{"fontSize":14}}
    );
    try testing.expect(root.object.get("intel") == null);
    try testing.expect(root.object.get("intelPanel") == null);
}

test "a profile's chatlog section is found, and nothing else passes for one" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const with = try std.json.parseFromSliceLeaky(Value, arena.allocator(), "{\"chatlog\":{\"enabled\":true}}", .{});
    try testing.expect(values.boolAt(profileChatlog(with).?, "enabled").?);
    const without = try std.json.parseFromSliceLeaky(Value, arena.allocator(), "{\"chatlog\":true}", .{});
    try testing.expect(profileChatlog(without) == null);
}

test "global settings saved before Log Monitoring was shared have no chatlog section" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const older = try std.json.parseFromSliceLeaky(Value, arena.allocator(), "{\"lastUsedProfile\":\"default.json\"}", .{});
    try testing.expect(!hasSharedChatlog(older));
    const newer = try std.json.parseFromSliceLeaky(Value, arena.allocator(), "{\"chatlog\":{}}", .{});
    try testing.expect(hasSharedChatlog(newer));
}

test "an old profile's snake_case keys and lowercase tags become camelCase and TitleCase" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":8,"thumbnail":{"miningText":{"font_size":12},"borderColor":"#FF000000"},
        \\"mining":{"m3_rate_unit":"minute","isk_rate_unit":"hour"},"travel":{"threshold_mode":"count","window_seconds":60},
        \\"notifications":{"type_configs":{"Decloak":{"custom_text":"Gone"}}},
        \\"chatAlerts":[{"kind":"keyword","max_jumps":3}],"windowFilters":[{"class_names":["trinityWindow"]}]}
    );
    const thumbnail = root.object.get("thumbnail").?;
    try testing.expectEqual(12, values.integerAt(values.get(values.get(thumbnail, "miningText"), "style"), "fontSize").?);
    try testing.expect(values.get(thumbnail, "borderColor") != null);
    const mining = root.object.get("mining");
    try testing.expectEqualStrings("Minute", values.stringAt(mining, "m3RateUnit").?);
    try testing.expectEqualStrings("Hour", values.stringAt(mining, "iskRateUnit").?);
    const travel = root.object.get("travel");
    try testing.expectEqualStrings("Count", values.stringAt(travel, "thresholdMode").?);
    try testing.expectEqual(60, values.integerAt(travel, "windowSeconds").?);
    const type_configs = values.get(root.object.get("notifications"), "typeConfigs");
    try testing.expectEqualStrings("Gone", values.stringAt(values.get(type_configs, "Decloak"), "customText").?);
    const alert = root.object.get("chatAlerts").?.array.items[0];
    try testing.expectEqualStrings("Keyword", values.stringAt(alert, "kind").?);
    try testing.expectEqual(3, values.integerAt(alert, "maxJumps").?);
    try testing.expectEqual(1, values.arrayAt(root.object.get("windowFilters").?.array.items[0], "classNames").len);
}

test "a camelCase key wins over its snake_case twin, and a current profile is left alone" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const old = try migrated(arena.allocator(),
        \\{"formatVersion":8,"travel":{"windowSeconds":45,"window_seconds":60}}
    );
    try testing.expectEqual(45, values.integerAt(old.object.get("travel"), "windowSeconds").?);
    const current = try migrated(arena.allocator(),
        \\{"formatVersion":9,"travel":{"window_seconds":60,"thresholdMode":"count"}}
    );
    try testing.expectEqual(60, values.integerAt(current.object.get("travel"), "window_seconds").?);
    try testing.expectEqualStrings("count", values.stringAt(current.object.get("travel"), "thresholdMode").?);
}

test "an old profile's text styles move into style, and combat's into incoming and outgoing" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":9,"thumbnail":{"pingText":{"shown":true,"color":"0xFF00FF00","fontSize":14,"bgColor":"0x80000000"},
        \\"combatText":{"shown":true,"showOutgoing":false,"incomingColor":"0xFFFF0000","incomingShowPrefix":false,"incomingOffsetY":8,"outgoingFontName":"Arial"}}}
    );
    const thumbnail = root.object.get("thumbnail").?;
    const ping = values.get(thumbnail, "pingText");
    try testing.expectEqual(true, values.boolAt(ping, "shown").?);
    try testing.expectEqualStrings("0xFF00FF00", values.stringAt(ping, "color").?);
    try testing.expectEqual(14, values.integerAt(values.get(ping, "style"), "fontSize").?);
    try testing.expectEqualStrings("0x80000000", values.stringAt(values.get(ping, "style"), "bgColor").?);
    try testing.expect(values.get(ping, "fontSize") == null);
    const combat = values.get(thumbnail, "combatText");
    const incoming = values.get(combat, "incoming");
    try testing.expectEqual(true, values.boolAt(incoming, "shown").?);
    try testing.expectEqualStrings("0xFFFF0000", values.stringAt(incoming, "color").?);
    try testing.expectEqual(false, values.boolAt(incoming, "showPrefix").?);
    try testing.expectEqual(8, values.integerAt(values.get(incoming, "style"), "offsetY").?);
    const outgoing = values.get(combat, "outgoing");
    try testing.expectEqual(false, values.boolAt(outgoing, "shown").?);
    try testing.expectEqualStrings("Arial", values.stringAt(values.get(outgoing, "style"), "fontName").?);
    try testing.expect(values.get(combat, "incomingColor") == null);
    try testing.expect(values.get(combat, "showOutgoing") == null);
}

test "a text style already in style wins, and a current profile's styles are left alone" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const old = try migrated(arena.allocator(),
        \\{"formatVersion":9,"thumbnail":{"miningText":{"fontSize":14,"style":{"fontSize":20}}}}
    );
    try testing.expectEqual(20, values.integerAt(values.get(values.get(old.object.get("thumbnail"), "miningText"), "style"), "fontSize").?);
    const current = try migrated(arena.allocator(),
        \\{"formatVersion":10,"thumbnail":{"miningText":{"fontSize":14}}}
    );
    try testing.expectEqual(14, values.integerAt(values.get(current.object.get("thumbnail"), "miningText"), "fontSize").?);
}

test "an old profile's name, badge and timer texts move into sections of their own" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try migrated(arena.allocator(),
        \\{"formatVersion":10,"thumbnail":{"showText":true,"showCharacterName":false,"characterNameColor":"0xFF00FF00","characterNameFontSize":14,
        \\"useUniqueCharacterNameColors":true,"useUniqueCharacterBorderColors":true,"systemNameOffsetY":-8,
        \\"showQuickGroupBadge":false,"sessionTimerPosition":"TopRight"}}
    );
    const thumbnail = root.object.get("thumbnail").?;
    try testing.expectEqual(true, values.boolAt(thumbnail, "showText").?);
    try testing.expectEqual(true, values.boolAt(thumbnail, "useUniqueCharacterBorderColors").?);
    try testing.expect(values.get(thumbnail, "characterNameColor") == null);
    const character_name = values.get(thumbnail, "characterNameText");
    try testing.expectEqual(false, values.boolAt(character_name, "shown").?);
    try testing.expectEqualStrings("0xFF00FF00", values.stringAt(character_name, "color").?);
    try testing.expectEqual(true, values.boolAt(character_name, "usesUniqueColors").?);
    try testing.expectEqual(14, values.integerAt(values.get(character_name, "style"), "fontSize").?);
    const system_name = values.get(thumbnail, "systemNameText");
    try testing.expectEqual(-8, values.integerAt(values.get(system_name, "style"), "offsetY").?);
    try testing.expectEqual(false, values.boolAt(values.get(thumbnail, "quickGroupBadgeText"), "shown").?);
    try testing.expectEqualStrings("TopRight", values.stringAt(values.get(values.get(thumbnail, "sessionTimerText"), "style"), "position").?);
}

test "a text setting already in its section wins, and a current profile's texts are left alone" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const old = try migrated(arena.allocator(),
        \\{"formatVersion":10,"thumbnail":{"showSessionTimer":false,"sessionTimerText":{"shown":true}}}
    );
    try testing.expectEqual(true, values.boolAt(values.get(old.object.get("thumbnail"), "sessionTimerText"), "shown").?);
    const current = try migrated(arena.allocator(),
        \\{"formatVersion":11,"thumbnail":{"showSessionTimer":true}}
    );
    try testing.expectEqual(true, values.boolAt(current.object.get("thumbnail"), "showSessionTimer").?);
    try testing.expect(values.get(current.object.get("thumbnail"), "sessionTimerText") == null);
}

test "hidden laser circles become a hidden trend, and only the old default idle wait is unset" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const old = try migrated(arena.allocator(),
        \\{"formatVersion":11,"thumbnail":{"miningText":{"showLasers":false}},"listView":{"showMiningLasers":false},"mining":{"idleAlertWindowSeconds":30}}
    );
    const text = values.get(old.object.get("thumbnail"), "miningText");
    try testing.expectEqual(false, values.boolAt(text, "showTrend").?);
    try testing.expect(values.get(text, "showLasers") == null);
    try testing.expectEqual(false, values.boolAt(old.object.get("listView"), "showMiningTrend").?);
    try testing.expect(values.get(old.object.get("mining"), "idleAlertWindowSeconds") == null);
    const chosen = try migrated(arena.allocator(),
        \\{"formatVersion":11,"mining":{"idleAlertWindowSeconds":45}}
    );
    try testing.expectEqual(45, values.integerAt(chosen.object.get("mining"), "idleAlertWindowSeconds").?);
    const current = try migrated(arena.allocator(),
        \\{"formatVersion":12,"mining":{"idleAlertWindowSeconds":30}}
    );
    try testing.expectEqual(30, values.integerAt(current.object.get("mining"), "idleAlertWindowSeconds").?);
}

test "a DPS text stays shown only where both it and the shared switch were on" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const on = try migrated(arena.allocator(),
        \\{"formatVersion":12,"thumbnail":{"combatText":{"shown":true,"outgoing":{"shown":false,"showPrefix":false}}}}
    );
    const combat = values.get(on.object.get("thumbnail"), "combatText");
    try testing.expectEqual(true, values.boolAt(values.get(combat, "incoming"), "shown").?);
    try testing.expectEqual(false, values.boolAt(values.get(combat, "outgoing"), "shown").?);
    try testing.expectEqual(false, values.boolAt(values.get(combat, "outgoing"), "showPrefix").?);
    try testing.expect(values.get(combat, "shown") == null);
    const off = try migrated(arena.allocator(),
        \\{"formatVersion":12,"thumbnail":{"combatText":{"incoming":{"shown":true}}}}
    );
    const hidden = values.get(off.object.get("thumbnail"), "combatText");
    try testing.expectEqual(false, values.boolAt(values.get(hidden, "incoming"), "shown").?);
    try testing.expectEqual(false, values.boolAt(values.get(hidden, "outgoing"), "shown").?);
    const current = try migrated(arena.allocator(),
        \\{"formatVersion":13,"thumbnail":{"combatText":{"incoming":{"shown":true}}}}
    );
    const kept = values.get(current.object.get("thumbnail"), "combatText");
    try testing.expectEqual(true, values.boolAt(values.get(kept, "incoming"), "shown").?);
    try testing.expect(values.get(kept, "outgoing") == null);
}

test "beside thumbnails, the client list takes over the thumbnail settings it followed" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const customized = try migrated(arena.allocator(),
        \\{"formatVersion":13,"display":{"viewMode":"ThumbnailsAndList"},"listView":{"activeColor":"0xFF000001","columns":3},
        \\ "thumbnail":{"borderColor":"0xFF000002","useUniqueCharacterBorderColors":true,"systemNameText":{"color":"0xFF000003","usesUniqueColors":true},
        \\ "hideWhenNoEveFocus":true,"hideDebounceMs":1500}}
    );
    const list_view = customized.object.get("listView");
    try testing.expectEqualStrings("0xFF000002", values.stringAt(list_view, "activeColor").?);
    try testing.expectEqual(true, values.boolAt(list_view, "useUniqueActiveColors").?);
    try testing.expectEqualStrings("0xFF000003", values.stringAt(list_view, "systemNameColor").?);
    try testing.expectEqual(true, values.boolAt(list_view, "useUniqueSystemColors").?);
    try testing.expectEqual(true, values.boolAt(list_view, "hideWhenNoEveFocus").?);
    try testing.expectEqual(1500, values.integerAt(list_view, "hideDebounceMs").?);
    try testing.expectEqual(3, values.integerAt(list_view, "columns").?);

    // Unset thumbnail settings were followed at their defaults, which the list's own differ from.
    const unset = try migrated(arena.allocator(),
        \\{"formatVersion":13,"display":{"viewMode":"ThumbnailsAndList"},"listView":{"activeColor":"0xFF000001"}}
    );
    const from_defaults = unset.object.get("listView");
    try testing.expect(values.get(from_defaults, "activeColor").? == .null);
    try testing.expectEqual(false, values.boolAt(from_defaults, "useUniqueActiveColors").?);
    try testing.expectEqualStrings("0xFFFFFFFF", values.stringAt(from_defaults, "systemNameColor").?);
}

test "a client list shown alone, or already apart, keeps its own settings" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const alone = try migrated(arena.allocator(),
        \\{"formatVersion":13,"display":{"viewMode":"ClientList"},"listView":{"hideWhenNoEveFocus":false},"thumbnail":{"hideWhenNoEveFocus":true}}
    );
    try testing.expectEqual(false, values.boolAt(alone.object.get("listView"), "hideWhenNoEveFocus").?);
    const current = try migrated(arena.allocator(),
        \\{"formatVersion":14,"display":{"viewMode":"ThumbnailsAndList"},"listView":{"activeColor":"0xFF000001"},"thumbnail":{"borderColor":"0xFF000002"}}
    );
    try testing.expectEqualStrings("0xFF000001", values.stringAt(current.object.get("listView"), "activeColor").?);
    try testing.expect(current.object.get("mapPanel") == null);
}

test "the map takes over the client list's active colour, whatever the view" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const beside = try migrated(arena.allocator(),
        \\{"formatVersion":13,"display":{"viewMode":"ThumbnailsAndList"},"listView":{"activeColor":"0xFF000001"},"thumbnail":{"borderColor":"0xFF000002"},"mapPanel":{"show":true}}
    );
    try testing.expectEqualStrings("0xFF000001", values.stringAt(beside.object.get("mapPanel"), "activeClientColor").?);
    try testing.expectEqual(true, values.boolAt(beside.object.get("mapPanel"), "show").?);
    const unset = try migrated(arena.allocator(),
        \\{"formatVersion":13,"listView":{"columns":2}}
    );
    try testing.expect(unset.object.get("mapPanel") == null);
}

test "the client list takes over the overlays' rate settings, whatever the view" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const customized = try migrated(arena.allocator(),
        \\{"formatVersion":14,"display":{"viewMode":"Thumbnails"},"combat":{"windowSeconds":30,"updateIntervalMs":2000},
        \\ "mining":{"windowSeconds":300,"m3RateUnit":"Minute"},"bounty":{"iskRateUnit":"Minute"}}
    );
    const list_view = customized.object.get("listView");
    try testing.expectEqual(30, values.integerAt(list_view, "dpsWindowSeconds").?);
    try testing.expectEqual(2000, values.integerAt(list_view, "dpsUpdateIntervalMs").?);
    try testing.expectEqual(300, values.integerAt(list_view, "miningWindowSeconds").?);
    try testing.expectEqualStrings("Minute", values.stringAt(list_view, "miningM3RateUnit").?);
    try testing.expect(values.get(list_view, "miningIskRateUnit") == null);
    try testing.expectEqualStrings("Minute", values.stringAt(list_view, "bountyIskRateUnit").?);
    try testing.expectEqual(30, values.integerAt(customized.object.get("combat"), "windowSeconds").?);

    const current = try migrated(arena.allocator(),
        \\{"formatVersion":15,"combat":{"windowSeconds":30},"listView":{"dpsWindowSeconds":90}}
    );
    try testing.expectEqual(90, values.integerAt(current.object.get("listView"), "dpsWindowSeconds").?);
}

test "a selection ring at the old default is unset so it turns white, and a picked colour or a current profile's stays" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const old = try migrated(arena.allocator(),
        \\{"formatVersion":15,"mapPanel":{"colors":{"selectionRingColor":"0xFFE8E6E1","pingColor":"0xFFE8E6E1"}}}
    );
    const colors = values.get(old.object.get("mapPanel"), "colors").?;
    try testing.expect(values.get(colors, "selectionRingColor") == null);
    try testing.expectEqualStrings("0xFFE8E6E1", values.stringAt(colors, "pingColor").?);
    const picked = try migrated(arena.allocator(),
        \\{"formatVersion":15,"mapPanel":{"colors":{"selectionRingColor":"0xFF112233"}}}
    );
    try testing.expectEqualStrings("0xFF112233", values.stringAt(values.get(picked.object.get("mapPanel"), "colors"), "selectionRingColor").?);
    const current = try migrated(arena.allocator(),
        \\{"formatVersion":16,"mapPanel":{"colors":{"selectionRingColor":"0xFFE8E6E1"}}}
    );
    try testing.expectEqualStrings("0xFFE8E6E1", values.stringAt(values.get(current.object.get("mapPanel"), "colors"), "selectionRingColor").?);
}

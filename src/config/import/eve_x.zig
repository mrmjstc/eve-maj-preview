//! EVE-X Preview and its fork EVE-MultiPreview: a JSON file of named profiles under "_Profiles".
const std = @import("std");
const values = @import("values.zig");
const draft_mod = @import("draft.zig");

const Value = std.json.Value;
const BoundKeys = draft_mod.BoundKeys;
const Draft = draft_mod.Draft;
const Section = draft_mod.Section;

const DEFAULT_PROFILE = "Default";

/// The rest of EVE-X's events, such as fighting a faction battleship, have no notification type here and are reported as unsupported.
const EVENT_TYPES = [_]EventType{
    .{ .name = "stoppedShooting", .alerts = &.{"StoppedShooting"} },
    .{ .name = "underAttackByPlayer", .alerts = &.{"AttackedByPlayer"} },
    .{ .name = "underAttackByNPC", .alerts = &.{"TakingDamage"} },
    .{ .name = "warpDisrupted", .alerts = &.{ "WarpDisrupted", "WarpScrambled" } },
    .{ .name = "decloaked", .alerts = &.{ "Decloak", "ObservatoryDecloak" } },
    .{ .name = "gateJumped", .alerts = &.{"SystemChange"} },
    .{ .name = "convoRequest", .alerts = &.{"ConversationInvite"} },
    .{ .name = "fleetInvited", .alerts = &.{"FleetInvite"} },
    .{ .name = "fleetWarped", .alerts = &.{"FleetFollow"} },
    .{ .name = "fleetRegrouped", .alerts = &.{"FleetRegroup"} },
    .{ .name = "conduited", .alerts = &.{"ConduitJump"} },
    .{ .name = "crystalBroke", .alerts = &.{"CrystalBroke"} },
    .{ .name = "miningStopped", .alerts = &.{"MiningStopped"} },
    .{ .name = "miningBayIsFull", .alerts = &.{"CargoFull"} },
};

/// The text colours MultiPreview saves for a character given only border colours, though it never draws them.
const UNCHOSEN_TEXT_COLORS = [_][]const u8{ "FFFFFF", "0xfac57a" };

const EventType = struct {
    name: []const u8,
    /// Its keys in notifications.typeConfigs; several where one of its events covers more than one here.
    alerts: []const []const u8,
};

/// A part of EVE-X's settings that a profile can take from Default instead of its own.
const Part = struct {
    /// Its key in SettingsInheritance from SettingsSectionsVersion 1 on.
    id: []const u8,
    /// The larger group it was in before that.
    group: []const u8,
};

/// Older versions keep app-wide settings apart, while version 3 puts nearly all of them in the profile, so both places are read.
const Source = struct {
    /// The profile itself, for the thumbnail and window positions it never shares.
    profile: ?Value,
    global: ?Value,
    is_multi_preview: bool,
    visuals: ?Value,
    labels: ?Value,
    layout: ?Value,
    visibility: ?Value,
    shortcuts: ?Value,
    character_shortcuts: ?Value,
    window_behavior: ?Value,
    close_protection: ?Value,
    logs: ?Value,
    systems: ?Value,
    alert_behavior: ?Value,
    events: ?Value,
    colors: ?Value,
    groups: ?Value,
    /// Characters without a thumbnail, each with a 1.
    hidden: ?Value,

    fn init(root: Value, profile_name: []const u8) Source {
        const own: Owner = .{ .profiles = values.objectAt(root, "_Profiles"), .name = profile_name };
        const thumbnails_behavior = "Thumbnails Behavior";
        const client_settings = "Client Settings";
        const game_logs = "Game Logs Monitoring";
        const appearance_owner = own.settingsFor(.{ .id = "appearance", .group = "Thumbnails Visuals" });
        const labels_owner = own.settingsFor(.{ .id = "labels", .group = "Thumbnails Visuals" });
        return .{
            .profile = own.profile(),
            .global = globals(root),
            .is_multi_preview = values.has(root, "EveManager"),
            .visuals = visualsOf(appearance_owner),
            .labels = visualsOf(labels_owner),
            .layout = values.objectAt(own.settingsFor(.{ .id = "layout", .group = thumbnails_behavior }), thumbnails_behavior),
            .visibility = values.objectAt(own.settingsFor(.{ .id = "visibility", .group = thumbnails_behavior }), thumbnails_behavior),
            .shortcuts = values.objectAt(own.settingsFor(.{ .id = "shortcuts", .group = "Hotkeys Settings" }), "Hotkeys Settings"),
            .character_shortcuts = own.settingsFor(.{ .id = "character-shortcuts", .group = "Character shortcuts" }),
            .window_behavior = values.objectAt(own.settingsFor(.{ .id = "window-behavior", .group = client_settings }), client_settings),
            .close_protection = values.objectAt(own.settingsFor(.{ .id = "close-protection", .group = client_settings }), client_settings),
            .logs = values.objectAt(own.settingsFor(.{ .id = "sources", .group = game_logs }), game_logs),
            .systems = values.objectAt(own.settingsFor(.{ .id = "systems", .group = game_logs }), game_logs),
            .alert_behavior = values.objectAt(own.settingsFor(.{ .id = "alert-behavior", .group = game_logs }), game_logs),
            .events = values.objectAt(values.objectAt(own.settingsFor(.{ .id = "events", .group = "Monitored Events" }), game_logs), "monitoredEvents"),
            .colors = values.objectAt(own.settingsFor(.{ .id = "character-appearance", .group = "Custom Colors" }), "Custom Colors"),
            .groups = values.objectAt(own.settingsFor(.{ .id = "character-groups", .group = "Character groups" }), "Hotkey Groups"),
            .hidden = values.objectAt(own.settingsFor(.{ .id = "hidden-characters", .group = "Thumbnail Visibility" }), "Thumbnail Visibility"),
        };
    }

    fn characterHotkeys(self: Source) []const Value {
        const old = values.arrayAt(self.character_shortcuts, "Hotkeys");
        return if (old.len > 0) old else values.arrayAt(values.objectAt(self.character_shortcuts, "Hotkeys Settings"), "CharacterHotkeys");
    }

    fn startLocation(self: Source) ?Value {
        return values.objectAt(self.global, "ThumbnailStartLocation") orelse values.objectAt(self.layout, "ThumbnailStartLocation");
    }

    fn areColorsActive(self: Source) bool {
        const active = values.get(self.colors, "cColorActive") orelse return false;
        return switch (active) {
            .bool => |b| b,
            .integer => |i| i == 1,
            .string => |s| std.mem.eql(u8, s, "1"),
            else => false,
        };
    }

    fn customColors(self: Source) ?Value {
        return values.objectAt(self.colors, "cColors");
    }

    /// Null when nobody chose it.
    fn textColor(self: Source, raw: []const u8) ?u32 {
        if (self.is_multi_preview) {
            for (UNCHOSEN_TEXT_COLORS) |unchosen| {
                if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, raw, " \t"), unchosen)) return null;
            }
        }
        return values.rgbColor(raw);
    }

    fn displayNames(self: Source) NamePairs {
        return .init(values.objectAt(self.labels, "CustomThumbnailNames"));
    }
};

/// Finds whether a profile's own settings or Default's apply to each part of it.
const Owner = struct {
    profiles: ?Value,
    name: []const u8,

    fn profile(self: Owner) ?Value {
        return values.objectAt(self.profiles, self.name);
    }

    fn settingsFor(self: Owner, part: Part) ?Value {
        const default = values.objectAt(self.profiles, DEFAULT_PROFILE) orelse return self.profile();
        if (std.mem.eql(u8, self.name, DEFAULT_PROFILE)) return default;
        return if (self.isInherited(default, part)) default else self.profile();
    }

    fn isInherited(self: Owner, default: Value, part: Part) bool {
        const own = self.profile() orelse return false;
        if (values.objectAt(own, "SettingsInheritance")) |inherited| {
            const has_parts = (values.number(values.get(own, "SettingsSectionsVersion")) orelse 0) >= 1;
            return values.truthy(values.get(inherited, if (has_parts) part.id else part.group));
        }
        // Before that, Default shared whole groups and a profile's own flag opted it out of one.
        return isGlobalGroup(default, part.group) and !isGlobalGroup(own, part.group);
    }
};

/// A character and what EVE-X shows for it; both borrow from the parsed file.
const NamePair = struct { character: []const u8, shown: []const u8 };

/// EVE-X's custom thumbnail names: a list of characters and one of names, a line each, paired by line.
const NamePairs = struct {
    characters: std.mem.SplitIterator(u8, .scalar),
    names: std.mem.SplitIterator(u8, .scalar),

    fn init(custom_names: ?Value) NamePairs {
        return .{
            .characters = std.mem.splitScalar(u8, values.stringAt(custom_names, "Characters") orelse "", '\n'),
            .names = std.mem.splitScalar(u8, values.stringAt(custom_names, "Names") orelse "", '\n'),
        };
    }

    /// Skips a placeholder character and a blank name, which EVE-X treats as keeping the character's own.
    fn next(self: *NamePairs) ?NamePair {
        while (self.characters.next()) |raw_character| {
            const raw_name = self.names.next() orelse return null;
            const character = values.characterName(std.mem.trimEnd(u8, raw_character, "\r")) orelse continue;
            const shown = std.mem.trim(u8, raw_name, " \t\r");
            if (shown.len > 0) return .{ .character = character, .shown = shown };
        }
        return null;
    }
};

pub fn isFile(root: Value) bool {
    return values.objectAt(root, "_Profiles") != null;
}

pub fn profileNames(arena: std.mem.Allocator, root: Value) ![]const []const u8 {
    const profiles = values.objectAt(root, "_Profiles") orelse return &.{};
    return arena.dupe([]const u8, profiles.object.keys());
}

/// The profile EVE-X last ran, or its first.
pub fn defaultProfile(root: Value) ?[]const u8 {
    const profiles = values.objectAt(root, "_Profiles") orelse return null;
    if (values.stringAt(globals(root), "LastUsedProfile") orelse values.stringAt(root, "LastUsedProfile")) |last| {
        if (profiles.object.contains(last)) return last;
    }
    const names = profiles.object.keys();
    return if (names.len > 0) names[0] else null;
}

pub fn sections(draft: *Draft, root: Value, profile_name: []const u8) ![]const Section {
    const source: Source = .init(root, profile_name);
    const position_count = countCharacters(values.objectAt(source.profile, "Thumbnail Positions"));
    // The hint counts only saved thumbnail positions.
    const has_positions = position_count + countCharacters(source.hidden) + countCharacters(values.objectAt(source.profile, "Client Possitions")) > 0;
    const color_count = if (source.areColorsActive()) countNames(values.arrayAt(source.customColors(), "CharNames")) else 0;
    const hotkey_count = countHotkeys(source.characterHotkeys());
    const display_name_count = countDisplayNames(source.displayNames());
    const group_count = values.count(source.groups);

    const has_appearance = values.count(source.visuals) > 0 or source.startLocation() != null or
        values.has(source.global, "ShowSystemName") or values.has(source.global, "HideActiveThumbnail");
    const has_auto_minimize = values.has(source.window_behavior, "MinimizeInactiveClients") or
        countNames(values.arrayAt(source.close_protection, "Dont_Minimize_Clients")) > 0 or
        countNames(values.arrayAt(source.close_protection, "DontCloseClients")) > 0 or values.has(source.close_protection, "DontCloseOnLoginScreen") or
        values.jsonNumber(values.get(source.global, "Minimize_Delay")) != null;
    const has_snapping = firstSetting(&.{ .{ source.global, "ThumbnailSnap" }, .{ source.layout, "ThumbnailSnap" }, .{ source.global, "ThumbnailSnap_Distance" }, .{ source.layout, "ThumbnailSnap_Distance" } }) != null or
        values.hasText(suspendHotkey(source));
    const has_global_hotkeys = firstSetting(&.{ .{ source.global, "HideShowThumbnailsHotkey" }, .{ source.global, "CycleWhileHeld" }, .{ source.global, "LockPositions" }, .{ source.global, "CloseAllClientsHotkey" }, .{ source.layout, "LockThumbnailPositions" } }) != null or
        values.count(source.shortcuts) > 0;
    const has_chatlog = firstSetting(&.{ .{ source.global, "EnableChatLogMonitoring" }, .{ source.global, "EnableGameLogMonitoring" }, .{ source.global, "ChatLogDirectory" }, .{ source.global, "GameLogDirectory" }, .{ source.logs, "gameLogsMonitoringEnabled" } }) != null;

    return draft.arena.dupe(Section, &.{
        .{ .id = "thumbnailAppearance", .title = "Thumbnail Appearance", .hint = .{ .key = "Border colors/thickness, text overlay, opacity" }, .is_available = has_appearance },
        .{ .id = "characterPositions", .title = "Character Positions & Sizes", .hint = try draft.countText("{n} character(s) with saved positions", position_count), .is_available = has_positions },
        .{ .id = "characterColorsHotkeys", .title = "Character Colors & Hotkeys", .hint = try draft.colorsHint(color_count, hotkey_count), .is_available = color_count + hotkey_count > 0 },
        .{ .id = "displayNames", .title = "Display Names", .hint = try draft.countText("{n} character(s) with a display name", display_name_count), .is_available = display_name_count > 0 },
        .{ .id = "hotkeyGroups", .title = "Hotkey Groups", .hint = try draft.countText("{n} group(s)", group_count), .is_available = group_count > 0 },
        .{ .id = "autoMinimize", .title = "Auto-Minimize", .hint = .{ .key = "Minimize inactive clients + excluded characters" }, .is_available = has_auto_minimize },
        .{ .id = "snapping", .title = "Snapping & Suspend Hotkey", .hint = .{ .key = "Thumbnail snapping + global suspend-hotkeys key" }, .is_available = has_snapping },
        .{ .id = "globalHotkeys", .title = "Global Hotkeys & Behavior", .hint = .{ .key = "Toggle-visibility hotkey, hold-to-repeat cycling, lock positions" }, .is_available = has_global_hotkeys },
        .{ .id = "chatlog", .title = "Chatlog Monitoring", .hint = .{ .key = "Chatlog/gamelog folders" }, .is_available = has_chatlog },
        .{ .id = "notifications", .title = "Fleet/Event Notifications", .hint = .{ .key = "Fleet invite, decloak, mining, etc." }, .is_available = hasEnabledEvent(source) },
    });
}

pub fn build(draft: *Draft, root: Value, profile_name: []const u8, chosen: []const []const u8) !void {
    const source: Source = .init(root, profile_name);
    if (draft_mod.isChosen(chosen, "thumbnailAppearance")) try appearance(draft, source);
    if (draft_mod.isChosen(chosen, "characterPositions")) {
        try characterPositions(draft, source);
        try clientWindows(draft, source);
        try hiddenCharacters(draft, source);
    }
    if (draft_mod.isChosen(chosen, "characterColorsHotkeys")) try colorsAndHotkeys(draft, source);
    if (draft_mod.isChosen(chosen, "displayNames")) try displayNames(draft, source);
    if (draft_mod.isChosen(chosen, "hotkeyGroups")) try hotkeyGroups(draft, source);
    if (draft_mod.isChosen(chosen, "autoMinimize")) try autoMinimize(draft, source);
    if (draft_mod.isChosen(chosen, "snapping")) try snapping(draft, source);
    if (draft_mod.isChosen(chosen, "globalHotkeys")) try globalHotkeys(draft, source);
    if (draft_mod.isChosen(chosen, "chatlog")) try chatlog(draft, source);
    if (draft_mod.isChosen(chosen, "notifications")) try notifications(draft, source);
}

/// The first of these settings the file has.
fn firstSetting(places: []const struct { ?Value, []const u8 }) ?Value {
    for (places) |place| {
        if (values.get(place[0], place[1])) |v| return v;
    }
    return null;
}

fn isGlobalGroup(profile: Value, group: []const u8) bool {
    return values.truthy(values.get(values.objectAt(values.objectAt(profile, "Other"), "Global_Groups"), group));
}

fn visualsOf(profile: ?Value) ?Value {
    return values.objectAt(profile, "Thumbnail Settings") orelse values.objectAt(profile, "Thumbnails Visuals");
}

/// Version 3 has no "global_Settings" and keeps its few app-wide settings at the top level.
fn globals(root: Value) ?Value {
    return values.objectAt(root, "global_Settings") orelse root;
}

fn countNames(names: []const Value) usize {
    var name_count: usize = 0;
    for (names) |name| {
        if (name == .string and values.characterName(name.string) != null) name_count += 1;
    }
    return name_count;
}

fn countHotkeys(entries: []const Value) usize {
    var hotkey_count: usize = 0;
    for (entries) |entry| {
        if (entry != .object) continue;
        for (entry.object.keys()) |name| {
            if (values.characterName(name) != null) hotkey_count += 1;
        }
    }
    return hotkey_count;
}

fn countDisplayNames(pairs: NamePairs) usize {
    var remaining = pairs;
    var name_count: usize = 0;
    while (remaining.next()) |_| name_count += 1;
    return name_count;
}

fn countCharacters(map: ?Value) usize {
    const characters = map orelse return 0;
    var character_count: usize = 0;
    for (characters.object.keys()) |key| {
        if (values.characterName(key) != null) character_count += 1;
    }
    return character_count;
}

fn hasEnabledEvent(source: Source) bool {
    const events = source.events orelse return false;
    for (events.object.values()) |event| {
        if (values.truthy(values.get(event, "enabled"))) return true;
    }
    return false;
}

fn eventType(name: []const u8) ?EventType {
    for (EVENT_TYPES) |entry| {
        if (std.mem.eql(u8, entry.name, name)) return entry;
    }
    return null;
}

fn suspendHotkey(source: Source) ?[]const u8 {
    const value = firstSetting(&.{ .{ source.global, "Suspend_Hotkeys_Hotkey" }, .{ source.shortcuts, "Suspend_Hotkeys_Hotkey" } }) orelse return null;
    return if (value == .string) value.string else null;
}

fn appearance(draft: *Draft, source: Source) !void {
    const visuals = source.visuals;
    try draft.setNumber("thumbnail.borderWidth", values.number(values.get(visuals, "ClientHighligtBorderthickness")));
    try draft.setColor("thumbnail.borderColor", values.rgbColor(values.stringAt(visuals, "ClientHighligtColor")));
    if (values.get(visuals, "ShowClientHighlightBorder")) |v| try draft.setBool("thumbnail.showBorderWhenFocused", values.truthy(v));

    try draft.setNumber("thumbnail.inactiveBorderWidth", values.number(values.get(visuals, "InactiveClientBorderthickness")));
    try draft.setColor("thumbnail.inactiveBorderColor", values.rgbColor(values.stringAt(visuals, "InactiveClientBorderColor")));
    if (values.get(visuals, "ShowAllColoredBorders")) |v| try draft.setBool("thumbnail.showBorderWhenInactive", values.truthy(v));

    if (values.get(visuals, "ShowThumbnailTextOverlay")) |v| try draft.setBool("thumbnail.showText", values.truthy(v));
    try draft.setColor("thumbnail.characterNameText.color", values.rgbColor(values.stringAt(visuals, "ThumbnailTextColor")));
    const font = values.stringAt(visuals, "ThumbnailTextFont");
    try draft.setOverlayFont(if (values.hasText(font)) font else null, values.number(values.get(visuals, "ThumbnailTextSize")));
    const margins = values.objectAt(visuals, "ThumbnailTextMargins");
    try draft.setNumber("thumbnail.characterNameText.style.offsetX", values.number(values.get(margins, "x")));
    try draft.setNumber("thumbnail.characterNameText.style.offsetY", values.number(values.get(margins, "y")));

    if (values.number(values.get(visuals, "ThumbnailOpacity"))) |percent| try draft.setNumber("thumbnail.thumbnailOpacity", values.opacityFromPercent(percent));
    if (firstSetting(&.{ .{ visuals, "HideThumbnailsOnLostFocus" }, .{ source.visibility, "HideThumbnailsOnLostFocus" } })) |v| try draft.setBool("thumbnail.hideWhenNoEveFocus", values.truthy(v));

    const start = source.startLocation();
    try draft.setNumber("thumbnail.width", values.number(values.get(start, "width")));
    try draft.setNumber("thumbnail.height", values.number(values.get(start, "height")));

    try draft.setBool("thumbnail.systemNameText.shown", values.flag(firstSetting(&.{ .{ source.global, "ShowSystemName" }, .{ source.systems, "systemTrackingEnabled" } })));
    try draft.setBool("thumbnail.systemNameText.usesUniqueColors", values.flag(values.get(source.systems, "systemColorsEnabled")));
    try draft.setBool("thumbnail.sessionTimerText.shown", values.flag(values.get(source.global, "ShowSessionTimer")));
    try draft.setBool("thumbnail.activeThumbnailHidden", values.flag(firstSetting(&.{ .{ source.global, "HideActiveThumbnail" }, .{ source.visibility, "HideThumbForActiveWin" } })));

    // MultiPreview's own setting, a multiple rather than a percentage.
    try draft.setBool("interaction.hoverZoomEnabled", values.flag(values.get(source.global, "ResizeThumbnailsOnHover")));
    if (values.number(values.get(source.global, "HoverScale"))) |multiple| try draft.setNumber("interaction.hoverZoomPercent", @round(multiple * 100));
}

fn clientWindows(draft: *Draft, source: Source) !void {
    const windows = values.objectAt(source.profile, "Client Possitions") orelse return;
    var it = windows.object.iterator();
    while (it.next()) |entry| {
        const name = values.characterName(entry.key_ptr.*) orelse continue;
        // A maximized window was saved at its monitor's edges, and nothing here would maximize it again.
        if (values.truthy(values.get(entry.value_ptr.*, "IsMaximized"))) continue;
        const place = values.numbersAt(entry.value_ptr.*, 4, .{ "x", "y", "width", "height" }) orelse continue;
        try draft.putWindow(try draft.character(name), place);
    }
}

fn hiddenCharacters(draft: *Draft, source: Source) !void {
    const hidden = source.hidden orelse return;
    var it = hidden.object.iterator();
    while (it.next()) |entry| {
        const name = values.characterName(entry.key_ptr.*) orelse continue;
        if (values.truthy(entry.value_ptr.*)) try draft.put(try draft.character(name), "hideThumbnail", .{ .bool = true });
    }
}

fn characterPositions(draft: *Draft, source: Source) !void {
    const all = values.objectAt(source.profile, "Thumbnail Positions") orelse return;
    var skipped_count: usize = 0;
    var it = all.object.iterator();
    while (it.next()) |entry| {
        const name = values.characterName(entry.key_ptr.*) orelse {
            skipped_count += 1;
            continue;
        };
        const position = entry.value_ptr.*;
        const character = try draft.character(name);
        if (values.number(values.get(position, "x"))) |x| {
            if (values.number(values.get(position, "y"))) |y| try draft.putPosition(character, x, y);
        }
        if (values.number(values.get(position, "width"))) |width| try draft.put(character, "thumbnailSize.width", values.numberValue(width));
        if (values.number(values.get(position, "height"))) |height| try draft.put(character, "thumbnailSize.height", values.numberValue(height));
    }
    if (skipped_count > 0) try draft.noteCount("Skipped {n} example or non-character item(s) - not real characters.", "n", skipped_count);
}

fn colorsAndHotkeys(draft: *Draft, source: Source) !void {
    if (source.areColorsActive()) {
        const colors = source.customColors();
        const names = values.arrayAt(colors, "CharNames");
        const active = values.arrayAt(colors, "Bordercolor");
        const inactive = values.arrayAt(colors, "IABordercolor");
        const text = values.arrayAt(colors, "TextColor");
        for (names, 0..) |raw, i| {
            if (raw != .string) continue;
            const name = values.characterName(raw.string) orelse continue;
            const character = try draft.character(name);
            if (i < active.len and active[i] == .string) {
                if (values.rgbColor(active[i].string)) |c| try draft.put(character, "borderColors.activeBorderColor", try values.colorValue(draft.arena, c));
            }
            if (i < inactive.len and inactive[i] == .string) {
                if (values.rgbColor(inactive[i].string)) |c| try draft.put(character, "borderColors.inactiveBorderColor", try values.colorValue(draft.arena, c));
            }
            if (i < text.len and text[i] == .string) {
                if (source.textColor(text[i].string)) |c| try draft.put(character, "nameColor", try values.colorValue(draft.arena, c));
            }
        }
    }

    const entries = source.characterHotkeys();
    for (entries) |entry| {
        if (entry != .object) continue;
        var it = entry.object.iterator();
        while (it.next()) |hotkey| {
            const name = values.characterName(hotkey.key_ptr.*) orelse continue;
            const raw = if (hotkey.value_ptr.* == .string) hotkey.value_ptr.string else "";
            const character = try draft.character(name);
            if (values.ahkHotkey(raw)) |combo| {
                try draft.put(character, "hotkey", try values.keyValue(draft.arena, combo));
            } else {
                try draft.noteSkippedHotkey(name, raw);
            }
        }
    }
}

fn displayNames(draft: *Draft, source: Source) !void {
    var pairs = source.displayNames();
    while (pairs.next()) |pair| try draft.put(try draft.character(pair.character), "displayName", .{ .string = pair.shown });
}

fn hotkeyGroups(draft: *Draft, source: Source) !void {
    const groups = source.groups orelse return;
    var it = groups.object.iterator();
    while (it.next()) |entry| {
        const name = entry.key_ptr.*;
        const group_settings = entry.value_ptr.*;
        const group = try draft.item("hotkeyGroups", "name", name);
        var members: std.json.Array = .init(draft.arena);
        for (values.arrayAt(group_settings, "Characters")) |member| {
            if (member != .string) continue;
            const member_name = values.characterName(member.string) orelse continue;
            try members.append(.{ .string = member_name });
        }
        try draft.put(group, "characters", .{ .array = members });
        try groupKey(draft, group, "forwardKey", name, values.stringAt(group_settings, "ForwardsHotkey"), "Hotkey group \"{name}\": forward key \"{key}\" can't be converted.");
        try groupKey(draft, group, "backwardKey", name, values.stringAt(group_settings, "BackwardsHotkey"), "Hotkey group \"{name}\": backward key \"{key}\" can't be converted.");
    }
}

fn groupKey(draft: *Draft, group: *std.json.ObjectMap, field: []const u8, name: []const u8, raw: ?[]const u8, failed_note: []const u8) !void {
    if (!values.hasText(raw)) {
        try draft.put(group, field, .null);
        return;
    }
    if (values.ahkHotkey(raw)) |combo| {
        try draft.put(group, field, try values.keyValue(draft.arena, combo));
    } else {
        try draft.put(group, field, .null);
        try draft.note(failed_note, &.{ .{ .name = "name", .value = name }, .{ .name = "key", .value = raw.? } });
    }
}

fn autoMinimize(draft: *Draft, source: Source) !void {
    if (values.get(source.window_behavior, "MinimizeInactiveClients")) |v| try draft.setBool("autoMinimize.enabled", values.truthy(v));
    try draft.setNumber("autoMinimize.delayMs", values.number(firstSetting(&.{ .{ source.global, "Minimize_Delay" }, .{ source.window_behavior, "Minimize_Delay" } })));
    for (values.arrayAt(source.close_protection, "Dont_Minimize_Clients")) |raw| {
        if (raw != .string) continue;
        const name = values.characterName(raw.string) orelse continue;
        try draft.put(try draft.character(name), "excludeFromMinimize", .{ .bool = true });
    }
    for (values.arrayAt(source.close_protection, "DontCloseClients")) |raw| {
        if (raw != .string) continue;
        const name = values.characterName(raw.string) orelse continue;
        try draft.put(try draft.character(name), "excludeFromCloseAll", .{ .bool = true });
    }
    if (values.get(source.close_protection, "DontCloseOnLoginScreen")) |v| try draft.setBool("closeAll.excludeLoginScreenClients", values.truthy(v));
}

fn snapping(draft: *Draft, source: Source) !void {
    if (firstSetting(&.{ .{ source.global, "ThumbnailSnap" }, .{ source.layout, "ThumbnailSnap" } })) |v| try draft.setBool("snapping.enabled", values.truthy(v));
    try draft.setNumber("snapping.threshold", values.number(firstSetting(&.{ .{ source.global, "ThumbnailSnap_Distance" }, .{ source.layout, "ThumbnailSnap_Distance" } })));
    const raw = suspendHotkey(source);
    if (values.hasText(raw)) {
        if (values.ahkHotkey(raw)) |combo| {
            try draft.setKeys("hotkeys.hotkeySuspend", .one(combo));
        } else {
            try draft.note("Suspend-hotkeys key \"{key}\" can't be converted and was skipped.", &.{.{ .name = "key", .value = raw.? }});
        }
    }
}

fn globalHotkeys(draft: *Draft, source: Source) !void {
    try actionHotkey(draft, firstSetting(&.{ .{ source.global, "HideShowThumbnailsHotkey" }, .{ source.shortcuts, "HideThumbnailsHotkey" } }), "hotkeys.hotkeyToggleVisibility", "Toggle Thumbnail/Client List Visibility");
    try actionHotkey(draft, firstSetting(&.{ .{ source.global, "CloseAllClientsHotkey" }, .{ source.shortcuts, "Close_All_EVE_Win_Hotkey" } }), "hotkeys.hotkeyCloseAll", "Close All Clients");
    try actionHotkey(draft, values.get(source.shortcuts, "Close_Active_EVE_Win_Hotkey"), "hotkeys.hotkeyCloseActive", "Close Focused Client");
    try actionHotkey(draft, values.get(source.shortcuts, "Exit_Program_Hotkey"), "hotkeys.hotkeyExitApp", "Exit App");
    try actionHotkey(draft, values.get(source.global, "LockPositionsHotkey"), "hotkeys.hotkeyToggleDragging", "Toggle Thumbnail Dragging");
    try draft.setBool("hotkeys.allowHotkeyAutoRepeat", values.flag(values.get(source.global, "CycleWhileHeld")));
    if (values.flag(firstSetting(&.{ .{ source.global, "Global_Hotkeys" }, .{ source.shortcuts, "Global_Hotkeys" } }))) |works_everywhere| try draft.setBool("hotkeys.requireEveFocus", !works_everywhere);
    if (values.flag(firstSetting(&.{ .{ source.global, "LockPositions" }, .{ source.layout, "LockThumbnailPositions" } }))) |is_locked| try draft.setBool("interaction.enableDragging", !is_locked);
}

fn actionHotkey(draft: *Draft, raw: ?Value, path: []const u8, label: []const u8) !void {
    const value = raw orelse return;
    if (value != .string or !values.hasText(value.string)) return;
    var keys: BoundKeys = .{};
    keys.add(values.ahkHotkey(value.string));
    try draft.setAction(path, label, keys);
}

fn chatlog(draft: *Draft, source: Source) !void {
    const is_chatlog_enabled = values.flag(values.get(source.global, "EnableChatLogMonitoring"));
    const is_gamelog_enabled = values.flag(values.get(source.global, "EnableGameLogMonitoring"));
    if (is_chatlog_enabled != null or is_gamelog_enabled != null) {
        try draft.setBool("chatlog.enabled", (is_chatlog_enabled orelse false) or (is_gamelog_enabled orelse false));
    } else {
        try draft.setBool("chatlog.enabled", values.flag(values.get(source.logs, "gameLogsMonitoringEnabled")));
    }
    try setDirectory(draft, "chatlog.chatlogDir", values.stringAt(source.global, "ChatLogDirectory") orelse values.stringAt(source.logs, "chatLogsDirectory"));
    try setDirectory(draft, "chatlog.gamelogDir", values.stringAt(source.global, "GameLogDirectory") orelse values.stringAt(source.logs, "gameLogsDirectory"));
}

fn setDirectory(draft: *Draft, path: []const u8, raw: ?[]const u8) !void {
    if (!values.hasText(raw)) return;
    try draft.setString(path, std.mem.trim(u8, raw.?, " \t"));
}

fn notifications(draft: *Draft, source: Source) !void {
    const events = source.events orelse return;
    const behavior = source.alert_behavior;
    const is_flashing = values.flag(values.get(behavior, "flashBorderEnabled"));
    var it = events.object.iterator();
    while (it.next()) |entry| {
        const event = entry.value_ptr.*;
        if (!values.truthy(values.get(event, "enabled"))) continue;
        const target = eventType(entry.key_ptr.*) orelse {
            try draft.note("Event type \"{event}\" has no equivalent notification in EVE-Maj Preview and was not imported.", &.{.{ .name = "event", .value = entry.key_ptr.* }});
            continue;
        };
        const color = values.rgbColor(values.stringAt(event, "color"));
        const sound = values.stringAt(event, "sound");
        for (target.alerts) |alert| {
            const base = try draft.arena.print("notifications.typeConfigs.{s}", .{alert});
            try draft.setBool(try draft.arena.print("{s}.enabled", .{base}), true);
            try draft.setNumber(try draft.arena.print("{s}.durationMs", .{base}), values.number(values.get(behavior, "eventDisplayDuration")));
            try draft.setColor(try draft.arena.print("{s}.textColor", .{base}), color);
            try draft.setColor(try draft.arena.print("{s}.borderColor", .{base}), color);
            try draft.setBool(try draft.arena.print("{s}.showBorder", .{base}), is_flashing);
            try draft.setBool(try draft.arena.print("{s}.flashBorder", .{base}), is_flashing);
            try draft.setBool(try draft.arena.print("{s}.showText", .{base}), values.flag(values.get(behavior, "showEventText")));
            try draft.setBool(try draft.arena.print("{s}.suppressWhenFocused", .{base}), values.flag(values.get(behavior, "supressForFocused")));
            if (!values.hasText(sound)) continue;
            try draft.setBool(try draft.arena.print("{s}.soundEnabled", .{base}), true);
            try draft.setString(try draft.arena.print("{s}.soundPath", .{base}), sound);
            try draft.setNumber(try draft.arena.print("{s}.soundVolume", .{base}), values.number(values.get(event, "soundVolume")));
        }
    }
}

const testing = std.testing;

fn parseTestObject(arena: std.mem.Allocator, text: []const u8) !Value {
    return std.json.parseFromSliceLeaky(Value, arena, text, .{});
}

test "defaultProfile takes LastUsedProfile from global_Settings, or the top level in version 3" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const older = try parseTestObject(arena,
        \\{"global_Settings":{"LastUsedProfile":"Mining"},"_Profiles":{"Default":{},"Mining":{}}}
    );
    try testing.expectEqualStrings("Mining", defaultProfile(older).?);
    const version_3 = try parseTestObject(arena,
        \\{"LastUsedProfile":"PvP","_Profiles":{"Default":{},"PvP":{}}}
    );
    try testing.expectEqualStrings("PvP", defaultProfile(version_3).?);
}

test "defaultProfile falls back to the first profile when the last used one is gone" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const root = try parseTestObject(arena,
        \\{"LastUsedProfile":"Deleted","_Profiles":{"Default":{},"Mining":{}}}
    );
    try testing.expectEqualStrings("Default", defaultProfile(root).?);
    try testing.expect(defaultProfile(try parseTestObject(arena, "{\"_Profiles\":{}}")) == null);
    try testing.expect(defaultProfile(try parseTestObject(arena, "{}")) == null);
}

test "a part a profile inherits is read from Default, by the flags of each EVE-X version" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const by_part = try parseTestObject(arena,
        \\{"_Profiles":{"Default":{"Hotkey Groups":{"Shared":{}},"Custom Colors":{"cColorActive":0}},
        \\ "Mining":{"Hotkey Groups":{"Stale":{}},"Custom Colors":{"cColorActive":1},"SettingsSectionsVersion":2,
        \\  "SettingsInheritance":{"character-groups":1,"character-appearance":0,"Custom Colors":1}}}}
    );
    const mining: Source = .init(by_part, "Mining");
    try testing.expect(values.has(mining.groups, "Shared"));
    try testing.expect(mining.areColorsActive());
    try testing.expect(values.has(Source.init(by_part, "Default").groups, "Shared"));

    const by_group = try parseTestObject(arena,
        \\{"_Profiles":{"Default":{"Client Settings":{"Minimize_Delay":1},"Custom Colors":{"cColorActive":0},
        \\  "Other":{"Global_Groups":{"Client Settings":1,"Custom Colors":1}}},
        \\ "Mining":{"Client Settings":{"Minimize_Delay":2},"Custom Colors":{"cColorActive":1},"Other":{"Global_Groups":{"Custom Colors":1}}}}}
    );
    const older: Source = .init(by_group, "Mining");
    try testing.expectEqual(1, values.integerAt(older.window_behavior, "Minimize_Delay").?);
    try testing.expect(older.areColorsActive());
}

test "MultiPreview's text colour for a character nobody picked one for is left out, but EVE-X's isn't" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const multi_preview: Source = .init(try parseTestObject(arena, "{\"EveManager\":{},\"_Profiles\":{}}"), "Default");
    try testing.expectEqual(null, multi_preview.textColor("0xfac57a"));
    try testing.expectEqual(null, multi_preview.textColor("ffffff"));
    try testing.expectEqual(0xFFFFFFFF, multi_preview.textColor("#FFFFFF").?);
    const eve_x: Source = .init(try parseTestObject(arena, "{\"_Profiles\":{}}"), "Default");
    try testing.expectEqual(0xFFFAC57A, eve_x.textColor("0xfac57a").?);
}

test "countHotkeys and countCharacters skip placeholder names" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const root = try parseTestObject(arena,
        \\{"Hotkeys":[{"Pilot A":"F1"},{"Example Name1":"F2","Pilot B":"^F3"}],
        \\ "Positions":{"Pilot A":{},"EVE":{},"Cycle Group 1":{}}}
    );
    try testing.expectEqual(2, countHotkeys(values.arrayAt(root, "Hotkeys")));
    try testing.expectEqual(1, countCharacters(values.objectAt(root, "Positions")));
}

test "a hidden character is imported without a saved position, and one marked visible is left alone" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const root = try parseTestObject(arena,
        \\{"_Profiles":{"Default":{"Thumbnail Visibility":{"EVE - Pilot A":1,"Pilot B":0,"C:\\EVE\\exefile.exe":1}}}}
    );
    var draft: Draft = .init(arena);
    try build(&draft, root, "Default", &.{"characterPositions"});
    const characters = draft.root.get("characters").?.array.items;
    try testing.expectEqual(1, characters.len);
    try testing.expectEqualStrings("Pilot A", characters[0].object.get("name").?.string);
    try testing.expect(characters[0].object.get("hideThumbnail").?.bool);
}

test "a character's saved window is imported from the profile's own list, unless it was maximized" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const root = try parseTestObject(arena,
        \\{"_Profiles":{"Default":{"Client Possitions":{"EVE - Pilot A":{"x":-40,"y":50,"width":900,"height":600,"IsMaximized":0},
        \\ "EVE - Pilot B":{"x":-8,"y":-8,"width":1936,"height":1056,"IsMaximized":1},"EVE - Pilot C":{}}}}}
    );
    var draft: Draft = .init(arena);
    try build(&draft, root, "Default", &.{"characterPositions"});
    const characters = draft.root.get("characters").?.array.items;
    try testing.expectEqual(1, characters.len);
    try testing.expectEqual(-40, characters[0].object.get("windowPosition").?.object.get("x").?.integer);
    try testing.expectEqual(600, characters[0].object.get("windowSize").?.object.get("height").?.integer);
}

test "enabled events become alerts with EVE-X's colour, text, border and sound, and one without an equivalent is noted" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const root = try parseTestObject(arena,
        \\{"_Profiles":{"Default":{"Game Logs Monitoring":{"flashBorderEnabled":1,"showEventText":0,"eventDisplayDuration":2000,"monitoredEvents":{
        \\ "warpDisrupted":{"color":"ff0000","enabled":1,"sound":"C:\\Sounds\\warp.wav","soundVolume":80},
        \\ "decloaked":{"color":"123456","enabled":0},"engagedWithCapitalNPC":{"color":"ffd700","enabled":1}}}}}}
    );
    var draft: Draft = .init(arena);
    try build(&draft, root, "Default", &.{"notifications"});
    const alerts = draft.root.get("notifications").?.object.get("typeConfigs").?.object;
    try testing.expectEqual(2, alerts.count());
    const scrambled = alerts.get("WarpScrambled").?.object;
    try testing.expectEqualStrings("0xFFFF0000", scrambled.get("borderColor").?.string);
    try testing.expect(scrambled.get("flashBorder").?.bool);
    try testing.expect(!scrambled.get("showText").?.bool);
    try testing.expectEqualStrings("C:\\Sounds\\warp.wav", scrambled.get("soundPath").?.string);
    try testing.expectEqual(80, scrambled.get("soundVolume").?.integer);
    try testing.expectEqual(1, draft.notes.items.len);
}

test "locked positions and hotkeys limited to EVE are read from either tool's place for them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const multi_preview = "{\"EveManager\":{},\"global_Settings\":{\"LockPositions\":1,\"Global_Hotkeys\":0},\"_Profiles\":{\"Default\":{}}}";
    const eve_x = "{\"_Profiles\":{\"Default\":{\"Thumbnails Behavior\":{\"LockThumbnailPositions\":1},\"Hotkeys Settings\":{\"Global_Hotkeys\":0}}}}";
    for ([_][]const u8{ multi_preview, eve_x }) |text| {
        var draft: Draft = .init(arena);
        try build(&draft, try parseTestObject(arena, text), "Default", &.{"globalHotkeys"});
        try testing.expect(!draft.root.get("interaction").?.object.get("enableDragging").?.bool);
        try testing.expect(draft.root.get("hotkeys").?.object.get("requireEveFocus").?.bool);
    }
}

test "display names pair each character with the name on its line, skipping blanks and placeholders" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const custom_names = try parseTestObject(arena,
        \\{"Characters": "EVE - Alpha\r\nExample Name\nBravo\nCharlie", "Names": "Main\r\nIgnored\n \nScout"}
    );
    var pairs: NamePairs = .init(custom_names);
    const first = pairs.next().?;
    try testing.expectEqualStrings("Alpha", first.character);
    try testing.expectEqualStrings("Main", first.shown);
    const second = pairs.next().?;
    try testing.expectEqualStrings("Charlie", second.character);
    try testing.expectEqualStrings("Scout", second.shown);
    try testing.expect(pairs.next() == null);
    try testing.expectEqual(2, countDisplayNames(.init(custom_names)));
}

test "a hotkey group's members lose their window titles' prefix, and placeholders are left out" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const root = try parseTestObject(arena,
        \\{"_Profiles":{"Default":{"Hotkey Groups":{"Miners":{"Characters":["EVE - Alpha","Bravo","Example Name1"]}}}}}
    );
    var draft: Draft = .init(arena);
    try hotkeyGroups(&draft, .init(root, "Default"));
    const members = draft.root.get("hotkeyGroups").?.array.items[0].object.get("characters").?.array.items;
    try testing.expectEqual(2, members.len);
    try testing.expectEqualStrings("Alpha", members[0].string);
    try testing.expectEqualStrings("Bravo", members[1].string);
}

//! EVE-X Preview and its fork EVE-MultiPreview: a JSON file of named profiles under "_Profiles".
const std = @import("std");
const values = @import("values.zig");
const draft_mod = @import("draft.zig");

const Value = std.json.Value;
const Draft = draft_mod.Draft;
const Section = draft_mod.Section;

const DEFAULT_PROFILE = "Default";

/// MultiPreview's text colour for a character given only border colours; it draws none of these.
const UNCHOSEN_TEXT_COLORS = [_][]const u8{ "FFFFFF", "0xfac57a" };

/// A part of EVE-X's settings that a profile can take from Default instead of its own.
const Part = struct {
    /// In SettingsInheritance from its version 1.
    id: []const u8,
    /// The larger group it was in before that.
    group: []const u8,
};

/// Older versions keep app-wide settings apart, while version 3 puts nearly all of them in the profile, so both places are read.
const Source = struct {
    /// The profile itself, for the thumbnail positions it never shares.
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
    colors: ?Value,
    groups: ?Value,

    fn init(root: Value, profile_name: []const u8) Source {
        const own: Owner = .{ .profiles = values.objectAt(root, "_Profiles"), .name = profile_name };
        const thumbnails_behavior = "Thumbnails Behavior";
        const client_settings = "Client Settings";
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
            .logs = values.objectAt(own.settingsFor(.{ .id = "sources", .group = "Game Logs Monitoring" }), "Game Logs Monitoring"),
            .colors = values.objectAt(own.settingsFor(.{ .id = "character-appearance", .group = "Custom Colors" }), "Custom Colors"),
            .groups = values.objectAt(own.settingsFor(.{ .id = "character-groups", .group = "Character groups" }), "Hotkey Groups"),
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
    const position_count = countPositions(values.objectAt(source.profile, "Thumbnail Positions"));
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
    const has_global_hotkeys = firstSetting(&.{ .{ source.global, "HideShowThumbnailsHotkey" }, .{ source.shortcuts, "HideThumbnailsHotkey" }, .{ source.global, "CycleWhileHeld" }, .{ source.global, "LockPositions" }, .{ source.shortcuts, "Close_All_EVE_Win_Hotkey" } }) != null;
    const has_chatlog = firstSetting(&.{ .{ source.global, "EnableChatLogMonitoring" }, .{ source.global, "EnableGameLogMonitoring" }, .{ source.global, "ChatLogDirectory" }, .{ source.global, "GameLogDirectory" }, .{ source.logs, "gameLogsMonitoringEnabled" } }) != null;

    return draft.arena.dupe(Section, &.{
        .{ .id = "thumbnailAppearance", .title = "Thumbnail Appearance", .hint = .{ .key = "Border colors/thickness, text overlay, opacity" }, .is_available = has_appearance },
        .{ .id = "characterPositions", .title = "Character Positions & Sizes", .hint = try draft.countText("{n} character(s) with saved positions", position_count), .is_available = position_count > 0 },
        .{ .id = "characterColorsHotkeys", .title = "Character Colors & Hotkeys", .hint = try draft.colorsHint(color_count, hotkey_count), .is_available = color_count + hotkey_count > 0 },
        .{ .id = "displayNames", .title = "Display Names", .hint = try draft.countText("{n} character(s) with a display name", display_name_count), .is_available = display_name_count > 0 },
        .{ .id = "hotkeyGroups", .title = "Hotkey Groups", .hint = try draft.countText("{n} group(s)", group_count), .is_available = group_count > 0 },
        .{ .id = "autoMinimize", .title = "Auto-Minimize", .hint = .{ .key = "Minimize inactive clients + excluded characters" }, .is_available = has_auto_minimize },
        .{ .id = "snapping", .title = "Snapping & Suspend Hotkey", .hint = .{ .key = "Thumbnail snapping + global suspend-hotkeys key" }, .is_available = has_snapping },
        .{ .id = "globalHotkeys", .title = "Global Hotkeys & Behavior", .hint = .{ .key = "Toggle-visibility hotkey, hold-to-repeat cycling, lock positions" }, .is_available = has_global_hotkeys },
        .{ .id = "chatlog", .title = "Chatlog Monitoring", .hint = .{ .key = "Chatlog/gamelog folders" }, .is_available = has_chatlog },
    });
}

pub fn build(draft: *Draft, root: Value, profile_name: []const u8, chosen: []const []const u8) !void {
    const source: Source = .init(root, profile_name);
    if (draft_mod.isChosen(chosen, "thumbnailAppearance")) try appearance(draft, source);
    if (draft_mod.isChosen(chosen, "characterPositions")) try characterPositions(draft, source);
    if (draft_mod.isChosen(chosen, "characterColorsHotkeys")) try colorsAndHotkeys(draft, source);
    if (draft_mod.isChosen(chosen, "displayNames")) try displayNames(draft, source);
    if (draft_mod.isChosen(chosen, "hotkeyGroups")) try hotkeyGroups(draft, source);
    if (draft_mod.isChosen(chosen, "autoMinimize")) try autoMinimize(draft, source);
    if (draft_mod.isChosen(chosen, "snapping")) try snapping(draft, source);
    if (draft_mod.isChosen(chosen, "globalHotkeys")) try globalHotkeys(draft, source);
    if (draft_mod.isChosen(chosen, "chatlog")) try chatlog(draft, source);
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

fn countPositions(all: ?Value) usize {
    const positions = all orelse return 0;
    var position_count: usize = 0;
    for (positions.object.keys()) |key| {
        if (values.characterName(key) != null) position_count += 1;
    }
    return position_count;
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

    try draft.setBool("thumbnail.systemNameText.shown", values.flag(values.get(source.global, "ShowSystemName")));
    try draft.setBool("thumbnail.activeThumbnailHidden", values.flag(firstSetting(&.{ .{ source.global, "HideActiveThumbnail" }, .{ source.visibility, "HideThumbForActiveWin" } })));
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
    try actionHotkey(draft, values.get(source.shortcuts, "Close_All_EVE_Win_Hotkey"), "hotkeys.hotkeyCloseAll", "Close All Clients");
    try draft.setBool("hotkeys.allowHotkeyAutoRepeat", values.flag(values.get(source.global, "CycleWhileHeld")));
    if (values.flag(values.get(source.global, "LockPositions"))) |locked| try draft.setBool("interaction.enableDragging", !locked);
}

fn actionHotkey(draft: *Draft, raw: ?Value, path: []const u8, label: []const u8) !void {
    const value = raw orelse return;
    if (value != .string or !values.hasText(value.string)) return;
    if (values.ahkHotkey(value.string)) |combo| {
        try draft.setKeys(path, .one(combo));
    } else {
        try draft.note("{label} hotkey can't be represented as a keyboard hotkey (mouse button or unsupported) and was skipped.", &.{.{ .name = "label", .value = label, .should_translate = true }});
    }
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

test "countHotkeys and countPositions skip placeholder names" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const root = try parseTestObject(arena,
        \\{"Hotkeys":[{"Pilot A":"F1"},{"Example Name1":"F2","Pilot B":"^F3"}],
        \\ "Positions":{"Pilot A":{},"EVE":{},"Cycle Group 1":{}}}
    );
    try testing.expectEqual(2, countHotkeys(values.arrayAt(root, "Hotkeys")));
    try testing.expectEqual(1, countPositions(values.objectAt(root, "Positions")));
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

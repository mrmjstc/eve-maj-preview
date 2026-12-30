//! EVE-APM Preview's settings, a Qt QSettings INI file.
const std = @import("std");
const vk = @import("../../platform/virtual_keys.zig");
const values = @import("values.zig");
const draft_mod = @import("draft.zig");

const BoundKeys = draft_mod.BoundKeys;
const Draft = draft_mod.Draft;
const Section = draft_mod.Section;

/// Only the first SUPPORTED_BORDER_STYLE_COUNT of EVE-APM's border styles look alike here; the rest are glow and animated effects.
const BORDER_STYLES = [_][]const u8{ "Solid", "Dashed", "Dotted", "DashDot", "FadedEdges", "CornerAccents", "RoundedCorners", "Neon", "Shimmer", "ThickThin", "ElectricArc", "Rainbow", "BreathingGlow", "DoubleGlow", "Zigzag" };

/// "mining_started" has no notification type here and is reported as unsupported.
const EVENT_TYPES = [_]EventType{
    .{ .name = "fleet_invite", .alert = "FleetInvite", .default_color = 0xFF4A9EFF },
    .{ .name = "follow_warp", .alert = "FleetFollow", .default_color = 0xFFFFD700 },
    .{ .name = "regroup", .alert = "FleetRegroup", .default_color = 0xFFFF8C42 },
    .{ .name = "compression", .alert = "MiningCompression", .default_color = 0xFF7FFF00 },
    .{ .name = "decloak", .alert = "Decloak", .default_color = 0xFFFFFFFF },
    .{ .name = "mining_stopped", .alert = "MiningStopped", .default_color = 0xFFFF6B6B },
    .{ .name = "crystal_broke", .alert = "CrystalBroke", .default_color = 0xFF008080 },
    .{ .name = "convo_request", .alert = "ConversationInvite", .default_color = 0xFFFFAAFF },
};
const DEFAULT_EVENT_DURATION_MS = 5000;

const SKIPPED_NON_EVE_NOTE = "Skipped {n} non-EVE window item(s) (tracked via EVE-APM's non-EVE window overlay - not real characters).";
const SUPPORTED_BORDER_STYLE_COUNT = 4;
const ENCODED_UNIT_LENGTH = "%UXXXX".len;
/// How Qt's data stream starts an RGB colour: its type, then its colour model.
const COLOR_VARIANT_START = "\x00\x00\x00\x43\x01";
/// After the start come alpha, red, green, blue and padding, two bytes each.
const COLOR_VARIANT_SIZE = COLOR_VARIANT_START.len + 10;

const Keys = std.array_hash_map.String([]const u8);

/// The value borrows from the file; the name may too.
const CharacterEntry = struct { name: []const u8, value: []const u8 };

/// Windows other than EVE's that the file has settings for, each once however many sections have it.
const SkippedWindows = std.array_hash_map.String(void);

const Font = struct { family: ?[]const u8, size: ?f64 };

const Tuple = struct { is_enabled: bool, vk_code: ?i64, has_ctrl: bool, has_alt: bool, has_shift: bool };

const EventType = struct {
    name: []const u8,
    /// Its key in notifications.typeConfigs.
    alert: []const u8,
    /// Used for an event whose colour was never changed, which EVE-APM doesn't save.
    default_color: u32,
};

const Escape = struct { character: u16, length: usize };

const Group = struct {
    members: []const []const u8,
    forward: BoundKeys,
    backward: BoundKeys,
    /// Null in a file from before EVE-APM had the setting.
    includes_login_clients: ?bool,
    /// Null in a file from before EVE-APM had the setting.
    stops_at_ends: ?bool,

    /// True of the one group EVE-APM starts with.
    fn isEmpty(self: Group) bool {
        return self.members.len == 0 and self.forward.isEmpty() and self.backward.isEmpty();
    }
};

/// Keys are percent-encoded, points "@Point(x y)", fonts "Family,Size,..." and hotkeys lists of "enabled,vk,ctrl,alt,shift" tuples.
pub const Ini = struct {
    /// Names and values borrow from the parsed text; the maps live in the arena given to parse.
    sections: std.array_hash_map.String(Keys) = .empty,

    pub fn parse(arena: std.mem.Allocator, text: []const u8) !Ini {
        var ini: Ini = .{};
        // By name, since adding a section can move the others.
        var current: ?[]const u8 = null;
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \t\r");
            if (line.len == 0 or line[0] == ';' or line[0] == '#') continue;
            if (line[0] == '[' and line[line.len - 1] == ']') {
                const name = line[1 .. line.len - 1];
                const entry = try ini.sections.getOrPut(arena, name);
                if (!entry.found_existing) entry.value_ptr.* = .empty;
                current = name;
                continue;
            }
            const keys = ini.sections.getPtr(current orelse continue) orelse continue;
            const equals_index = std.mem.findScalar(u8, line, '=') orelse continue;
            try keys.put(arena, std.mem.trim(u8, line[0..equals_index], " \t"), std.mem.trim(u8, line[equals_index + 1 ..], " \t"));
        }
        return ini;
    }

    pub fn section(self: *const Ini, name: []const u8) ?*const Keys {
        return self.sections.getPtr(name);
    }

    pub fn get(self: *const Ini, section_name: []const u8, key: []const u8) ?[]const u8 {
        const keys = self.section(section_name) orelse return null;
        return keys.get(key);
    }

    fn count(self: *const Ini, section_name: []const u8) usize {
        const keys = self.section(section_name) orelse return 0;
        return keys.count();
    }
};

pub fn sections(draft: *Draft, ini: *const Ini) ![]const Section {
    const position_count = ini.count("thumbnailPositions");
    const has_positions = position_count + ini.count("thumbnailSizes") + ini.count("clientWindowRects") > 0 or !isInvalid(ini.get("thumbnail", "hiddenCharacters"));
    const color_count = ini.count("characterBorderColors") + ini.count("characterInactiveBorderColors");
    const hotkey_count = ini.count("characterHotkeys");
    const display_name_count = ini.count("thumbnailCustomNames");
    const group_count = try groupCount(draft, ini);
    const has_appearance = ini.section("ui") != null or ini.section("overlay") != null or ini.section("thumbnail") != null;
    const has_auto_minimize = ini.get("window", "minimizeInactiveClients") != null or ini.get("window", "minimizeDelay") != null or
        !isInvalid(ini.get("window", "neverMinimizeCharacters")) or !isInvalid(ini.get("window", "neverCloseCharacters"));
    const has_snapping = ini.get("position", "enableSnapping") != null or ini.get("position", "snapDistance") != null;
    const has_global_hotkeys = ini.section("closeAllHotkeys") != null or ini.section("minimizeAllHotkeys") != null or
        ini.section("toggleThumbnailsVisibilityHotkeys") != null or ini.section("hotkeys") != null or ini.section("hotkey") != null;
    const has_chatlog = ini.section("chatlog") != null or ini.section("gamelog") != null;
    const has_notifications = values.hasText(ini.get("combatMessages", "enabledEventTypes"));

    return draft.arena.dupe(Section, &.{
        .{ .id = "thumbnailAppearance", .title = "Thumbnail Appearance", .hint = .{ .key = "Border/text colors, opacity, font" }, .is_available = has_appearance },
        .{ .id = "characterPositions", .title = "Character Positions & Sizes", .hint = try draft.countText("{n} character(s) with saved positions", position_count), .is_available = has_positions },
        .{ .id = "characterColors", .title = "Character Colors & Hotkeys", .hint = try draft.colorsHint(color_count, hotkey_count), .is_available = color_count + hotkey_count > 0 },
        .{ .id = "displayNames", .title = "Display Names", .hint = try draft.countText("{n} character(s) with a display name", display_name_count), .is_available = display_name_count > 0 },
        .{ .id = "hotkeyGroups", .title = "Hotkey Groups", .hint = try draft.countText("{n} group(s)", group_count), .is_available = group_count > 0 },
        .{ .id = "globalHotkeys", .title = "Global Hotkeys & Behavior", .hint = .{ .key = "Close/minimize-all, toggle visibility, suspend, EVE-focus requirement" }, .is_available = has_global_hotkeys },
        .{ .id = "autoMinimize", .title = "Auto-Minimize", .hint = .{ .key = "Minimize inactive clients + excluded characters" }, .is_available = has_auto_minimize },
        .{ .id = "snapping", .title = "Snapping", .hint = .{ .key = "Thumbnail snapping" }, .is_available = has_snapping },
        .{ .id = "chatlog", .title = "Chatlog Monitoring", .hint = .{ .key = "Chatlog/gamelog folders" }, .is_available = has_chatlog },
        .{ .id = "notifications", .title = "Fleet/Event Notifications", .hint = .{ .key = "Fleet invite, decloak, mining, etc." }, .is_available = has_notifications },
    });
}

pub fn build(draft: *Draft, ini: *const Ini, chosen: []const []const u8) !void {
    if (draft_mod.isChosen(chosen, "thumbnailAppearance")) try appearance(draft, ini);
    if (draft_mod.isChosen(chosen, "characterPositions")) {
        try characterPositions(draft, ini);
        try characterList(draft, ini.get("thumbnail", "hiddenCharacters"), "hideThumbnail");
    }
    if (draft_mod.isChosen(chosen, "characterColors")) try colorsAndHotkeys(draft, ini);
    if (draft_mod.isChosen(chosen, "displayNames")) try displayNames(draft, ini);
    if (draft_mod.isChosen(chosen, "hotkeyGroups")) try hotkeyGroups(draft, ini);
    if (draft_mod.isChosen(chosen, "globalHotkeys")) try globalHotkeys(draft, ini);
    if (draft_mod.isChosen(chosen, "autoMinimize")) try autoMinimize(draft, ini);
    if (draft_mod.isChosen(chosen, "snapping")) try snapping(draft, ini);
    if (draft_mod.isChosen(chosen, "chatlog")) try chatlog(draft, ini);
    if (draft_mod.isChosen(chosen, "notifications")) try notifications(draft, ini);
    try orderCharacters(draft, ini);
}

/// QSettings' own percent-encoding: "%XX" is a Latin-1 byte and "%UXXXX" a UTF-16 unit, unlike URI encoding.
fn decodeKey(arena: std.mem.Allocator, key: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < key.len) {
        if (encodedUnit(key, i)) |unit| {
            i += ENCODED_UNIT_LENGTH;
            const next_unit = encodedUnit(key, i) orelse 0;
            if (std.unicode.utf16IsHighSurrogate(unit) and std.unicode.utf16IsLowSurrogate(next_unit)) {
                try appendCodepoint(arena, &out, try std.unicode.utf16DecodeSurrogatePair(&.{ unit, next_unit }));
                i += ENCODED_UNIT_LENGTH;
            } else {
                try appendCodepoint(arena, &out, unit);
            }
            continue;
        }
        if (key[i] == '%' and i + 3 <= key.len) {
            if (std.fmt.parseInt(u8, key[i + 1 .. i + 3], 16)) |byte| {
                try appendCodepoint(arena, &out, byte);
                i += 3;
                continue;
            } else |_| {}
        }
        try out.append(arena, key[i]);
        i += 1;
    }
    return out.items;
}

/// The UTF-16 unit of a "%UXXXX" at `index`; null when there's none.
fn encodedUnit(key: []const u8, index: usize) ?u16 {
    const rest = key[index..];
    if (rest.len < ENCODED_UNIT_LENGTH or !std.mem.startsWith(u8, rest, "%U")) return null;
    return std.fmt.parseInt(u16, rest["%U".len..ENCODED_UNIT_LENGTH], 16) catch null;
}

fn appendCodepoint(arena: std.mem.Allocator, out: *std.ArrayList(u8), codepoint: u21) !void {
    var buffer: [4]u8 = undefined;
    // A lone surrogate half can't be encoded; a replacement keeps the rest of the name.
    const encoded_length = std.unicode.utf8Encode(codepoint, &buffer) catch std.unicode.utf8Encode(0xFFFD, &buffer) catch unreachable;
    try out.appendSlice(arena, buffer[0..encoded_length]);
}

/// QSettings' backslash escape at `index`: "\xHHHH", an octal number or one of C's; null when there's none.
fn escapeAt(text: []const u8, index: usize) ?Escape {
    const rest = text[index..];
    if (rest.len < 2 or rest[0] != '\\') return null;
    const is_hex = rest[1] == 'x';
    const base: u8 = if (is_hex) 16 else 8;
    const digits_start: usize = if (is_hex) 2 else 1;
    const digits_end = std.mem.findNonePos(u8, rest, digits_start, if (is_hex) "0123456789abcdefABCDEF" else "01234567") orelse rest.len;
    if (std.fmt.parseInt(u16, rest[digits_start..digits_end], base)) |character| return .{ .character = character, .length = digits_end } else |_| {}
    const character: u16 = switch (rest[1]) {
        'a' => 0x07,
        'b' => 0x08,
        't' => '\t',
        'n' => '\n',
        'v' => 0x0B,
        'f' => 0x0C,
        'r' => '\r',
        '\\', '"', '\'', '?' => rest[1],
        else => return null,
    };
    return .{ .character = character, .length = 2 };
}

fn unescape(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        if (escapeAt(text, i)) |escape| {
            try appendCodepoint(arena, &out, escape.character);
            i += escape.length;
        } else {
            try out.append(arena, text[i]);
            i += 1;
        }
    }
    return out.items;
}

/// "#RRGGBB", or the "@Variant(...)" Qt writes for a colour saved as one rather than as its name.
fn qtColor(raw: ?[]const u8) ?u32 {
    const text = unquote(raw) orelse return null;
    const unwrapped = std.mem.cutPrefix(u8, text, "@Variant(") orelse return values.rgbColor(text);
    const fields = std.mem.cutSuffix(u8, unwrapped, ")") orelse return null;
    var buffer: [COLOR_VARIANT_SIZE]u8 = undefined;
    var bytes: std.ArrayList(u8) = .initBuffer(&buffer);
    var i: usize = 0;
    while (i < fields.len) {
        const escape: Escape = escapeAt(fields, i) orelse .{ .character = fields[i], .length = 1 };
        if (bytes.items.len == COLOR_VARIANT_SIZE) return null;
        bytes.appendAssumeCapacity(std.math.cast(u8, escape.character) orelse return null);
        i += escape.length;
    }
    if (bytes.items.len != COLOR_VARIANT_SIZE or !std.mem.startsWith(u8, bytes.items, COLOR_VARIANT_START)) return null;
    // Each channel's two bytes are the same.
    const channels = bytes.items[COLOR_VARIANT_START.len..];
    return std.mem.readInt(u32, &.{ 0xFF, channels[2], channels[4], channels[6] }, .big);
}

fn unquote(raw: ?[]const u8) ?[]const u8 {
    return unquoteText(raw orelse return null);
}

fn unquoteText(text: []const u8) []const u8 {
    const trimmed = std.mem.trim(u8, text, " \t");
    if (trimmed.len >= 2 and trimmed[0] == '"' and trimmed[trimmed.len - 1] == '"') return trimmed[1 .. trimmed.len - 1];
    return trimmed;
}

fn qtBool(raw: ?[]const u8) ?bool {
    const trimmed = std.mem.trim(u8, raw orelse return null, " \t");
    return std.ascii.eqlIgnoreCase(trimmed, "true");
}

/// QVariant's unset value.
fn isInvalid(raw: ?[]const u8) bool {
    const trimmed = std.mem.trim(u8, raw orelse return true, " \t");
    return trimmed.len == 0 or std.mem.eql(u8, trimmed, "@Invalid()");
}

/// The numbers of a "@Point(x y)", "@Size(w h)" or "@Rect(x y w h)"; `start` is the type looked for, as "@Point(".
fn qtNumbers(comptime count: usize, raw: []const u8, start: []const u8) ?[count]f64 {
    const start_index = std.mem.find(u8, raw, start) orelse return null;
    const end = std.mem.findScalarPos(u8, raw, start_index, ')') orelse return null;
    var parts = std.mem.tokenizeAny(u8, raw[start_index + start.len .. end], " \t");
    var numbers: [count]f64 = undefined;
    for (&numbers) |*slot| {
        const integer = std.fmt.parseInt(i32, parts.next() orelse return null, 10) catch return null;
        slot.* = @floatFromInt(integer);
    }
    return numbers;
}

/// "Family,Size,...": only the family and point size carry over.
fn qtFont(raw: ?[]const u8) ?Font {
    const text = unquote(raw) orelse return null;
    if (text.len == 0) return null;
    var parts = std.mem.splitScalar(u8, text, ',');
    const family = std.mem.trim(u8, parts.first(), " \t");
    const size = values.parseIntLoose(parts.next());
    return .{
        .family = if (family.len > 0) family else null,
        .size = if (size) |s| (if (s > 0) @floatFromInt(s) else null) else null,
    };
}

fn number(raw: ?[]const u8) ?f64 {
    const trimmed = std.mem.trim(u8, raw orelse return null, " \t");
    if (trimmed.len == 0) return null;
    return std.fmt.parseFloat(f64, trimmed) catch null;
}

fn intValue(raw: ?[]const u8) ?f64 {
    const integer = values.parseIntLoose(raw) orelse return null;
    return @floatFromInt(integer);
}

fn parseTuple(raw: ?[]const u8) ?Tuple {
    const text = unquote(raw) orelse return null;
    if (text.len == 0) return null;
    var fields: [5]?i64 = @splat(null);
    var parts = std.mem.splitScalar(u8, text, ',');
    var field_count: usize = 0;
    while (parts.next()) |part| : (field_count += 1) {
        if (field_count < fields.len) fields[field_count] = values.parseIntLoose(part);
    }
    if (field_count < 2) return null;
    return .{
        .is_enabled = isNonZero(fields[0]),
        .vk_code = fields[1],
        .has_ctrl = isNonZero(fields[2]),
        .has_alt = isNonZero(fields[3]),
        .has_shift = isNonZero(fields[4]),
    };
}

fn isNonZero(field: ?i64) bool {
    return (field orelse 0) != 0;
}

/// Whether something was bound at all, so a binding that can't be converted is reported rather than dropped.
fn isBound(raw: ?[]const u8) bool {
    const tuple = parseTuple(raw) orelse return false;
    return tuple.is_enabled and (tuple.vk_code orelse 0) > 0;
}

/// Null for an unbound tuple and for the left and right mouse buttons, which thumbnails use themselves.
fn tupleHotkey(raw: ?[]const u8) ?u32 {
    const tuple = parseTuple(raw) orelse return null;
    if (!tuple.is_enabled) return null;
    const virtual_key = tuple.vk_code orelse return null;
    if (virtual_key <= 0 or virtual_key > 0xFF or virtual_key == vk.VK_LBUTTON or virtual_key == vk.VK_RBUTTON) return null;
    var modifiers: u32 = 0;
    if (tuple.has_ctrl) modifiers |= vk.MOD_CONTROL;
    if (tuple.has_alt) modifiers |= vk.MOD_ALT;
    if (tuple.has_shift) modifiers |= vk.MOD_SHIFT;
    return vk.combineKey(@intCast(virtual_key), modifiers);
}

/// Every tuple that's bound to something, of those `separator` divides.
fn tupleKeys(raw: []const u8, separator: u8) BoundKeys {
    var keys: BoundKeys = .{};
    var tuples = std.mem.splitScalar(u8, unquoteText(raw), separator);
    while (tuples.next()) |tuple| {
        if (isBound(tuple)) keys.add(tupleHotkey(tuple));
    }
    return keys;
}

fn eventType(event: []const u8) ?EventType {
    for (EVENT_TYPES) |entry| {
        if (std.mem.eql(u8, entry.name, event)) return entry;
    }
    return null;
}

/// "<process>.exe::<title>" entries come from EVE-APM's overlay for non-EVE windows and aren't characters.
fn isNonEveWindow(name: []const u8) bool {
    const separator_index = std.mem.find(u8, name, "::") orelse return false;
    const dot_index = std.mem.findScalarLast(u8, name[0..separator_index], '.') orelse return false;
    return dot_index + 1 < separator_index;
}

fn groupCount(draft: *Draft, ini: *const Ini) !usize {
    const groups = ini.section("cycleGroups") orelse return 0;
    var group_count: usize = 0;
    for (groups.values()) |raw| {
        const group = try parseGroup(draft.arena, raw);
        if (!group.isEmpty()) group_count += 1;
    }
    return group_count;
}

/// A section's characters; its other windows go in `skipped`.
fn characterEntries(arena: std.mem.Allocator, ini: *const Ini, section_name: []const u8, skipped: *SkippedWindows) ![]const CharacterEntry {
    const keys = ini.section(section_name) orelse return &.{};
    var entries: std.ArrayList(CharacterEntry) = .empty;
    var it = keys.iterator();
    while (it.next()) |entry| {
        const decoded = try decodeKey(arena, entry.key_ptr.*);
        if (isNonEveWindow(decoded)) {
            try skipped.put(arena, decoded, {});
            continue;
        }
        const name = values.characterName(decoded) orelse continue;
        try entries.append(arena, .{ .name = name, .value = entry.value_ptr.* });
    }
    return entries.items;
}

fn noteSkipped(draft: *Draft, skipped: SkippedWindows) !void {
    if (skipped.count() > 0) try draft.noteCount(SKIPPED_NON_EVE_NOTE, "n", skipped.count());
}

/// "member,member|forward tuples|backward tuples|includes login screens|stops at the ends".
fn parseGroup(arena: std.mem.Allocator, raw: []const u8) !Group {
    var parts = std.mem.splitScalar(u8, unquoteText(raw), '|');
    var members: std.ArrayList([]const u8) = .empty;
    var names = std.mem.splitScalar(u8, parts.first(), ',');
    while (names.next()) |name| {
        const trimmed = std.mem.trim(u8, name, " \t");
        if (trimmed.len > 0) try members.append(arena, trimmed);
    }
    return .{
        .members = members.items,
        .forward = tupleKeys(parts.next() orelse "", ';'),
        .backward = tupleKeys(parts.next() orelse "", ';'),
        .includes_login_clients = groupFlag(parts.next()),
        .stops_at_ends = groupFlag(parts.next()),
    };
}

fn groupFlag(raw: ?[]const u8) ?bool {
    return (values.parseIntLoose(raw) orelse return null) != 0;
}

/// QSettings writes keys near-alphabetically, so only the cycle groups keep the order the user gave their characters.
fn orderCharacters(draft: *Draft, ini: *const Ini) !void {
    const characters = draft.root.getPtr("characters") orelse return;
    const groups = ini.section("cycleGroups") orelse return;
    var order: std.ArrayList([]const u8) = .empty;
    for (groups.values()) |raw| {
        const group = try parseGroup(draft.arena, raw);
        try order.appendSlice(draft.arena, group.members);
    }
    std.mem.sort(std.json.Value, characters.array.items, order.items, struct {
        fn lessThan(names: []const []const u8, first: std.json.Value, second: std.json.Value) bool {
            return groupRank(names, first) < groupRank(names, second);
        }
    }.lessThan);
}

/// Characters in no group rank last, keeping their file order since the sort is stable.
fn groupRank(order: []const []const u8, character: std.json.Value) usize {
    const name = character.object.get("name") orelse return order.len;
    if (name != .string) return order.len;
    for (order, 0..) |member, i| {
        if (std.ascii.eqlIgnoreCase(member, name.string)) return i;
    }
    return order.len;
}

fn borderStyle(draft: *Draft, path: []const u8, raw: ?[]const u8, label: []const u8) !void {
    const style_index = values.parseIntLoose(raw orelse return) orelse return;
    const name = if (style_index >= 0 and style_index < BORDER_STYLES.len) BORDER_STYLES[@intCast(style_index)] else try draft.arena.print("#{d}", .{style_index});
    if (style_index >= 0 and style_index < SUPPORTED_BORDER_STYLE_COUNT) return draft.setString(path, name);
    try draft.note("{label} border style \"{name}\" has no equivalent in EVE-Maj Preview and was not imported.", &.{
        .{ .name = "label", .value = label, .should_translate = true },
        .{ .name = "name", .value = name },
    });
}

fn appearance(draft: *Draft, ini: *const Ini) !void {
    try draft.setColor("thumbnail.borderColor", values.rgbColor(ini.get("ui", "highlightColor")));
    try draft.setNumber("thumbnail.borderWidth", number(ini.get("ui", "highlightBorderWidth")));
    try draft.setBool("thumbnail.showBorderWhenFocused", qtBool(ini.get("ui", "highlightActiveWindow")));
    try draft.setBool("thumbnail.hideWhenNoEveFocus", qtBool(ini.get("ui", "hideThumbnailsWhenEVENotFocused")));
    try draft.setBool("thumbnail.activeThumbnailHidden", qtBool(ini.get("ui", "hideActiveClientThumbnail")));
    try borderStyle(draft, "thumbnail.borderStyle", ini.get("ui", "activeBorderStyle"), "Active");

    try draft.setColor("thumbnail.inactiveBorderColor", values.rgbColor(ini.get("ui", "inactiveBorderColor")));
    try draft.setNumber("thumbnail.inactiveBorderWidth", number(ini.get("ui", "inactiveBorderWidth")));
    try draft.setBool("thumbnail.showBorderWhenInactive", qtBool(ini.get("ui", "showInactiveBorders")));
    try borderStyle(draft, "thumbnail.inactiveBorderStyle", ini.get("ui", "inactiveBorderStyle"), "Inactive");

    const is_name_shown = qtBool(ini.get("overlay", "showCharacterName"));
    const is_system_shown = qtBool(ini.get("overlay", "showSystemName"));
    try draft.setBool("thumbnail.characterNameText.shown", is_name_shown);
    try draft.setBool("thumbnail.systemNameText.shown", is_system_shown);
    if (is_name_shown != null or is_system_shown != null) try draft.setBool("thumbnail.showText", (is_name_shown orelse false) or (is_system_shown orelse false));

    try draft.setColor("thumbnail.characterNameText.color", values.rgbColor(ini.get("overlay", "characterNameColor")));
    try draft.setColor("thumbnail.systemNameText.color", values.rgbColor(ini.get("overlay", "systemNameColor")));
    try draft.setBool("thumbnail.systemNameText.usesUniqueColors", qtBool(ini.get("overlay", "uniqueSystemNameColors")));
    try systemColors(draft, ini);
    try draft.setString("thumbnail.characterNameText.style.position", values.anchorName(intValue(ini.get("overlay", "characterNamePosition"))));
    try draft.setString("thumbnail.systemNameText.style.position", values.anchorName(intValue(ini.get("overlay", "systemNamePosition"))));
    try draft.setNumber("thumbnail.characterNameText.style.offsetX", number(ini.get("overlay", "characterNameOffsetX")));
    try draft.setNumber("thumbnail.characterNameText.style.offsetY", number(ini.get("overlay", "characterNameOffsetY")));
    try draft.setNumber("thumbnail.systemNameText.style.offsetX", number(ini.get("overlay", "systemNameOffsetX")));
    try draft.setNumber("thumbnail.systemNameText.style.offsetY", number(ini.get("overlay", "systemNameOffsetY")));

    if (values.rgbColor(ini.get("overlay", "backgroundColor"))) |background| {
        const is_shown = qtBool(ini.get("overlay", "showBackground")) orelse true;
        const alpha: f64 = if (!is_shown) 0 else if (number(ini.get("overlay", "backgroundOpacity"))) |percent| values.opacityFromPercent(percent) else 255;
        // One shared background; here each overlay text has its own.
        const color = values.withAlpha(background, alpha);
        for ([_][]const u8{ "thumbnail.characterNameText.style.bgColor", "thumbnail.systemNameText.style.bgColor", "thumbnail.quickGroupBadgeText.style.bgColor", "thumbnail.alertText.style.bgColor" }) |path| {
            try draft.setColor(path, color);
        }
    }

    // Older versions have one overlay font; newer ones also a font each for the character and system name.
    if (qtFont(ini.get("overlay", "font"))) |font| try draft.setOverlayFont(font.family, font.size);
    if (qtFont(ini.get("overlay", "characterNameFont"))) |font| {
        try draft.setString("thumbnail.characterNameText.style.fontName", font.family);
        try draft.setNumber("thumbnail.characterNameText.style.fontSize", font.size);
    }
    if (qtFont(ini.get("overlay", "systemNameFont"))) |font| {
        try draft.setString("thumbnail.systemNameText.style.fontName", font.family);
        try draft.setNumber("thumbnail.systemNameText.style.fontSize", font.size);
    }

    try draft.setNumber("thumbnail.width", number(ini.get("thumbnail", "width")));
    try draft.setNumber("thumbnail.height", number(ini.get("thumbnail", "height")));
    if (number(ini.get("thumbnail", "opacity"))) |percent| try draft.setNumber("thumbnail.thumbnailOpacity", values.opacityFromPercent(percent));
}

fn systemColors(draft: *Draft, ini: *const Ini) !void {
    const entries = ini.section("systemNameColors") orelse return;
    var it = entries.iterator();
    while (it.next()) |entry| {
        const color = qtColor(entry.value_ptr.*) orelse continue;
        const fields = try draft.item("systemColors", "systemName", try decodeKey(draft.arena, entry.key_ptr.*));
        try draft.put(fields, "color", try values.colorValue(draft.arena, color));
    }
}

fn characterPositions(draft: *Draft, ini: *const Ini) !void {
    var skipped: SkippedWindows = .empty;
    for (try characterEntries(draft.arena, ini, "thumbnailPositions", &skipped)) |entry| {
        const point = qtNumbers(2, entry.value, "@Point(") orelse continue;
        try draft.putPosition(try draft.character(entry.name), point[0], point[1]);
    }
    for (try characterEntries(draft.arena, ini, "thumbnailSizes", &skipped)) |entry| {
        const size = qtNumbers(2, entry.value, "@Size(") orelse continue;
        try draft.putThumbnailSize(try draft.character(entry.name), size);
    }
    for (try characterEntries(draft.arena, ini, "clientWindowRects", &skipped)) |entry| {
        const place = qtNumbers(4, entry.value, "@Rect(") orelse continue;
        try draft.putWindow(try draft.character(entry.name), place);
    }
    try noteSkipped(draft, skipped);
}

fn colorsAndHotkeys(draft: *Draft, ini: *const Ini) !void {
    var skipped: SkippedWindows = .empty;
    const sections_and_fields = [_][2][]const u8{ .{ "characterBorderColors", "borderColors.activeBorderColor" }, .{ "characterInactiveBorderColors", "borderColors.inactiveBorderColor" } };
    for (sections_and_fields) |names| {
        for (try characterEntries(draft.arena, ini, names[0], &skipped)) |entry| {
            const color = qtColor(entry.value) orelse continue;
            try draft.put(try draft.character(entry.name), names[1], try values.colorValue(draft.arena, color));
        }
    }

    var has_converted = false;
    for (try characterEntries(draft.arena, ini, "characterHotkeys", &skipped)) |entry| {
        const keys = tupleKeys(entry.value, '|');
        if (keys.has_unsupported) try draft.note("Skipped hotkey for \"{name}\": it can't be represented as a keyboard hotkey (mouse button or unsupported).", &.{.{ .name = "name", .value = entry.name }});
        if (keys.has_too_many) try draft.noteTooManyKeys(.{ .name = "label", .value = entry.name });
        if (keys.list.isEmpty()) continue;
        try draft.put(try draft.character(entry.name), "hotkey", try values.keysValue(draft.arena, keys.list));
        has_converted = true;
    }
    if (has_converted) try draft.note("Character hotkeys were decoded from EVE-APM Preview's internal hotkey format - please confirm they're correct.", &.{});
    try noteSkipped(draft, skipped);
}

fn displayNames(draft: *Draft, ini: *const Ini) !void {
    var skipped: SkippedWindows = .empty;
    for (try characterEntries(draft.arena, ini, "thumbnailCustomNames", &skipped)) |entry| {
        const shown = std.mem.trim(u8, try unescape(draft.arena, unquoteText(entry.value)), " \t");
        if (shown.len > 0) try draft.put(try draft.character(entry.name), "displayName", .{ .string = shown });
    }
    try noteSkipped(draft, skipped);
}

fn hotkeyGroups(draft: *Draft, ini: *const Ini) !void {
    const entries = ini.section("cycleGroups") orelse return;
    var it = entries.iterator();
    while (it.next()) |entry| {
        const group = try parseGroup(draft.arena, entry.value_ptr.*);
        if (group.isEmpty()) continue;
        const name = try decodeKey(draft.arena, entry.key_ptr.*);

        var members: std.json.Array = .init(draft.arena);
        for (group.members) |member| try members.append(.{ .string = member });
        const fields = try draft.item("hotkeyGroups", "name", name);
        try draft.put(fields, "characters", .{ .array = members });
        try draft.put(fields, "forwardKey", try values.keysValue(draft.arena, group.forward.list));
        try draft.put(fields, "backwardKey", try values.keysValue(draft.arena, group.backward.list));
        if (group.includes_login_clients) |is_included| try draft.put(fields, "includeNotLoggedIn", .{ .bool = is_included });
        if (group.stops_at_ends) |does_stop| try draft.put(fields, "stopAtEnds", .{ .bool = does_stop });

        if (!group.forward.list.isEmpty() or !group.backward.list.isEmpty()) try draft.note("Hotkey group \"{name}\": forward/backward key(s) were decoded from EVE-APM Preview's internal hotkey format - please confirm they're correct.", &.{.{ .name = "name", .value = name }});
        if (group.forward.has_unsupported) try draft.note("Hotkey group \"{name}\": forward key can't be represented as a keyboard hotkey (mouse button or unsupported) and was skipped.", &.{.{ .name = "name", .value = name }});
        if (group.backward.has_unsupported) try draft.note("Hotkey group \"{name}\": backward key can't be represented as a keyboard hotkey (mouse button or unsupported) and was skipped.", &.{.{ .name = "name", .value = name }});
        if (group.forward.has_too_many or group.backward.has_too_many) try draft.noteTooManyKeys(.{ .name = "label", .value = name });
    }
}

/// EVE-APM can bind several keys to one action.
fn actionHotkey(draft: *Draft, ini: *const Ini, section_name: []const u8, key: []const u8, path: []const u8, label: []const u8) !void {
    try draft.setAction(path, label, tupleKeys(ini.get(section_name, key) orelse return, '|'));
}

fn globalHotkeys(draft: *Draft, ini: *const Ini) !void {
    try actionHotkey(draft, ini, "closeAllHotkeys", "closeAllClients", "hotkeys.hotkeyCloseAll", "Close All Clients");
    try actionHotkey(draft, ini, "minimizeAllHotkeys", "minimizeAllClients", "hotkeys.hotkeyMinimizeAll", "Minimize All Clients");
    try actionHotkey(draft, ini, "toggleThumbnailsVisibilityHotkeys", "toggleThumbnailsVisibility", "hotkeys.hotkeyToggleVisibility", "Toggle Thumbnail/Client List Visibility");
    try actionHotkey(draft, ini, "hotkeys", "suspendHotkey", "hotkeys.hotkeySuspend", "Toggle Suspend Hotkeys");
    try draft.setBool("hotkeys.requireEveFocus", qtBool(ini.get("hotkey", "onlyWhenEVEFocused")));
    try draft.setBool("hotkeys.resetGroupIndexOnNonGroupFocus", qtBool(ini.get("hotkey", "resetGroupIndexOnNonGroupFocus")));
}

fn characterList(draft: *Draft, raw: ?[]const u8, field: []const u8) !void {
    const text = raw orelse return;
    if (isInvalid(text)) return;
    var names = std.mem.splitScalar(u8, unquoteText(text), ',');
    while (names.next()) |raw_name| {
        const name = values.characterName(raw_name) orelse continue;
        try draft.put(try draft.character(name), field, .{ .bool = true });
    }
}

fn autoMinimize(draft: *Draft, ini: *const Ini) !void {
    try draft.setBool("autoMinimize.enabled", qtBool(ini.get("window", "minimizeInactiveClients")));
    try draft.setNumber("autoMinimize.delayMs", intValue(ini.get("window", "minimizeDelay")));
    try characterList(draft, ini.get("window", "neverMinimizeCharacters"), "excludeFromMinimize");
    try characterList(draft, ini.get("window", "neverCloseCharacters"), "excludeFromCloseAll");
}

fn snapping(draft: *Draft, ini: *const Ini) !void {
    try draft.setBool("snapping.enabled", qtBool(ini.get("position", "enableSnapping")));
    try draft.setNumber("snapping.threshold", intValue(ini.get("position", "snapDistance")));
    if (qtBool(ini.get("position", "lockPositions"))) |is_locked| try draft.setBool("interaction.enableDragging", !is_locked);
}

fn chatlog(draft: *Draft, ini: *const Ini) !void {
    const is_chatlog_enabled = qtBool(ini.get("chatlog", "enableMonitoring"));
    const is_gamelog_enabled = qtBool(ini.get("gamelog", "enableMonitoring"));
    if (is_chatlog_enabled != null or is_gamelog_enabled != null) try draft.setBool("chatlog.enabled", (is_chatlog_enabled orelse false) or (is_gamelog_enabled orelse false));
    try setDirectory(draft, "chatlog.chatlogDir", ini.get("chatlog", "directory"));
    try setDirectory(draft, "chatlog.gamelogDir", ini.get("gamelog", "directory"));
}

fn setDirectory(draft: *Draft, path: []const u8, raw: ?[]const u8) !void {
    const directory = unquote(raw) orelse return;
    if (directory.len > 0) try draft.setString(path, try unescape(draft.arena, directory));
}

fn notifications(draft: *Draft, ini: *const Ini) !void {
    try draft.setBool("notifications.enabled", qtBool(ini.get("combatMessages", "enabled")));
    const suppresses_all = qtBool(ini.get("combatMessages", "suppressWhenFocused"));

    var events = std.mem.splitScalar(u8, ini.get("combatMessages", "enabledEventTypes") orelse "", ',');
    while (events.next()) |raw| {
        const event = std.mem.trim(u8, raw, " \t");
        if (event.len == 0) continue;
        const target = eventType(event) orelse {
            try draft.note("Event type \"{event}\" has no equivalent notification in EVE-Maj Preview and was not imported.", &.{.{ .name = "event", .value = event }});
            continue;
        };
        const base = try draft.arena.print("notifications.typeConfigs.{s}.", .{target.alert});
        try draft.setBool(try concat(draft, base, "enabled"), true);
        // The file's plain "duration" and "color" are left alone, as no EVE-APM version reads them.
        try draft.setNumber(try concat(draft, base, "durationMs"), intValue(try eventSetting(draft, ini, "eventDurations", event)) orelse DEFAULT_EVENT_DURATION_MS);
        const color = qtColor(try eventSetting(draft, ini, "eventColors", event)) orelse target.default_color;
        try draft.setColor(try concat(draft, base, "textColor"), color);
        try draft.setColor(try concat(draft, base, "borderColor"), color);
        try draft.setBool(try concat(draft, base, "showBorder"), qtBool(try eventSetting(draft, ini, "borderHighlights", event)) orelse false);
        try draft.setBool(try concat(draft, base, "suppressWhenFocused"), qtBool(try eventSetting(draft, ini, "suppressFocused", event)) orelse suppresses_all);
    }
}

fn eventSetting(draft: *Draft, ini: *const Ini, setting: []const u8, event: []const u8) !?[]const u8 {
    return ini.get("combatMessages", try draft.arena.print("{s}\\{s}", .{ setting, event }));
}

fn concat(draft: *Draft, prefix: []const u8, suffix: []const u8) ![]const u8 {
    return std.mem.concat(draft.arena, u8, &.{ prefix, suffix });
}

const testing = std.testing;

test "Ini.parse keeps keys under their section and skips comments and keys before any section" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ini: Ini = try .parse(arena_state.allocator(), "orphan=1\r\n; comment\r\n[ui]\r\nhighlightColor = #FF0000\r\n# also a comment\r\n[window]\r\nminimizeDelay=100\r\n[ui]\r\nhighlightBorderWidth=3\r\n");
    try testing.expectEqual(2, ini.sections.count());
    try testing.expectEqualStrings("#FF0000", ini.get("ui", "highlightColor").?);
    try testing.expectEqualStrings("3", ini.get("ui", "highlightBorderWidth").?);
    try testing.expectEqualStrings("100", ini.get("window", "minimizeDelay").?);
    try testing.expect(ini.get("ui", "orphan") == null);
    try testing.expect(ini.get("missing", "key") == null);
}

test "Ini.parse of text with no sections has none" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ini: Ini = try .parse(arena_state.allocator(), "not an ini file\nkey=value\n");
    try testing.expectEqual(0, ini.sections.count());
}

test "decodeKey reads QSettings' %XX Latin-1 bytes and %UXXXX UTF-16 units" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("Some Pilot", try decodeKey(arena, "Some%20Pilot"));
    try testing.expectEqualStrings("Ren\u{e9}", try decodeKey(arena, "Ren%E9"));
    try testing.expectEqualStrings("\u{4e2d}", try decodeKey(arena, "%U4E2D"));
    try testing.expectEqualStrings("100%", try decodeKey(arena, "100%"));
    try testing.expectEqualStrings("%ZZ", try decodeKey(arena, "%ZZ"));
}

test "decodeKey joins a surrogate pair into one character" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try testing.expectEqualStrings("Miners \u{26cf}\u{1f600}!", try decodeKey(arena_state.allocator(), "Miners%20%U26CF%UD83D%UDE00!"));
}

test "decodeKey replaces a lone surrogate half" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("a\u{fffd}b", try decodeKey(arena, "a%UD800b"));
    try testing.expectEqualStrings("\u{fffd}\u{4e2d}", try decodeKey(arena, "%UD83D%U4E2D"));
    try testing.expectEqualStrings("\u{fffd}\u{fffd}", try decodeKey(arena, "%UDE00%UD83D"));
}

test "unescape undoes QSettings' backslash escapes and leaves an unknown one alone" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("C:\\EVE\\logs", try unescape(arena, "C:\\\\EVE\\\\logs"));
    try testing.expectEqualStrings("Ren\u{e9}\"", try unescape(arena, "Ren\\xe9\\\""));
    try testing.expectEqualStrings("C:\\EVE\\", try unescape(arena, "C:\\EVE\\"));
}

test "an escape's number ends at the first character that isn't one of its digits" {
    try testing.expectEqual(Escape{ .character = 0o101, .length = 4 }, escapeAt("\\1018", 0).?);
    try testing.expectEqual(Escape{ .character = 0xE9, .length = 4 }, escapeAt("\\xe9g", 0).?);
    try testing.expectEqual(Escape{ .character = 0xE9, .length = 4 }, escapeAt("\\xE9", 0).?);
    try testing.expect(escapeAt("\\x", 0) == null);
    try testing.expect(escapeAt("\\8", 0) == null);
}

test "qtColor reads a name and the binary form of a saved QColor" {
    try testing.expectEqual(0xFF654321, qtColor("#654321").?);
    try testing.expectEqual(0xFF654321, qtColor("@Variant(\\0\\0\\0\\x43\\x1\\xff\\xff\\x65\\x65\\x43\\x43!!\\0\\0)").?);
    try testing.expectEqual(0xFF00FF22, qtColor("\"@Variant(\\0\\0\\0\\x43\\x1\\xff\\xff\\0\\0\\xff\\xff\\\"\\\"\\0\\0)\"").?);
    try testing.expect(qtColor("@Variant(\\0\\0\\0\\x43\\x2\\xff\\xff\\0\\0\\0\\0\\0\\0\\0\\0)") == null);
    try testing.expect(qtColor("@Variant(\\0\\0)") == null);
    try testing.expect(qtColor("@Variant(\\0\\0\\0\\x43\\x1\\xff\\xff\\x65\\x65\\x43\\x43!!\\0\\0\\0)") == null);
    try testing.expect(qtColor("@Invalid()") == null);
}

test "an alert takes its own colour, duration and border, or EVE-APM's defaults, never the file's unused general ones" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const ini: Ini = try .parse(arena,
        \\[combatMessages]
        \\duration=4000
        \\color=#123456
        \\enabledEventTypes=fleet_invite, decloak
        \\eventDurations\decloak=3000
        \\eventColors\decloak=#654321
        \\borderHighlights\decloak=true
    );
    var draft: Draft = .init(arena);
    try notifications(&draft, &ini);
    const alerts = draft.root.get("notifications").?.object.get("typeConfigs").?.object;
    const decloak = alerts.get("Decloak").?.object;
    try testing.expectEqual(3000, decloak.get("durationMs").?.integer);
    try testing.expectEqualStrings("0xFF654321", decloak.get("borderColor").?.string);
    try testing.expect(decloak.get("showBorder").?.bool);
    const invite = alerts.get("FleetInvite").?.object;
    try testing.expectEqual(5000, invite.get("durationMs").?.integer);
    try testing.expectEqualStrings("0xFF4A9EFF", invite.get("textColor").?.string);
    try testing.expect(!invite.get("showBorder").?.bool);
}

test "qtNumbers reads the numbers of the asked type only, including negative ones" {
    try testing.expectEqual([2]f64{ -1920, 240 }, qtNumbers(2, "@Point(-1920 240)", "@Point(").?);
    try testing.expectEqual([4]f64{ 40, 50, 900, 600 }, qtNumbers(4, "@Rect(40 50 900 600)", "@Rect(").?);
    try testing.expect(qtNumbers(2, "@Point(10)", "@Point(") == null);
    try testing.expect(qtNumbers(2, "@Size(10 20)", "@Point(") == null);
}

test "qtFont keeps only the family and a positive point size" {
    const font = qtFont("\"Segoe UI,11,-1,5,700,0,0,0,0,0\"").?;
    try testing.expectEqualStrings("Segoe UI", font.family.?);
    try testing.expectEqual(11, font.size.?);
    const no_size = qtFont("Arial,-1").?;
    try testing.expectEqualStrings("Arial", no_size.family.?);
    try testing.expect(no_size.size == null);
    try testing.expect(qtFont("\"\"") == null);
}

test "tupleHotkey combines the virtual key with its modifier flags" {
    try testing.expectEqual(vk.combineKey(vk.VK_F1, vk.MOD_CONTROL | vk.MOD_SHIFT), tupleHotkey("1,112,1,0,1").?);
    try testing.expectEqual(vk.combineKey('A', 0), tupleHotkey("\"1,65\"").?);
}

test "tupleHotkey rejects disabled tuples and the left and right mouse buttons" {
    try testing.expect(tupleHotkey("0,112,0,0,0") == null);
    try testing.expect(tupleHotkey("1,1,0,0,0") == null);
    try testing.expect(tupleHotkey("1,2,0,0,0") == null);
    try testing.expect(tupleHotkey("1,0,0,0,0") == null);
    try testing.expect(tupleHotkey("1,256,0,0,0") == null);
    try testing.expect(tupleHotkey("1") == null);
}

test "isBound reports a mouse-button binding that tupleHotkey can't convert" {
    try testing.expect(isBound("1,1,0,0,0"));
    try testing.expect(!isBound("0,112,0,0,0"));
    try testing.expect(!isBound("1,0,0,0,0"));
    try testing.expect(!isBound(null));
}

test "an action bound to more keys than fit keeps the first ones and says so" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const ini: Ini = try .parse(arena, "[hotkeys]\nsuspendHotkey=\"1,112,0,0,0|1,113,0,0,0|1,114,0,0,0|1,115,0,0,0\"\n");
    var draft: Draft = .init(arena);
    try actionHotkey(&draft, &ini, "hotkeys", "suspendHotkey", "hotkeys.hotkeySuspend", "Toggle Suspend Hotkeys");
    try testing.expectEqual(3, draft.root.get("hotkeys").?.object.get("hotkeySuspend").?.array.items.len);
    try testing.expectEqual(1, draft.notes.items.len);
}

test "parseGroup splits members from the forward and backward tuples" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const group = try parseGroup(arena_state.allocator(), "\"Pilot One, Pilot Two,|1,112,0,0,0;0,0,0,0,0;1,112,1,0,0|1,113,0,0,0|1|0\"");
    try testing.expectEqual(2, group.members.len);
    try testing.expectEqualStrings("Pilot One", group.members[0]);
    try testing.expectEqualStrings("Pilot Two", group.members[1]);
    try testing.expectEqualSlices(u32, &.{ vk.VK_F1, vk.combineKey(vk.VK_F1, vk.MOD_CONTROL) }, group.forward.list.slice());
    try testing.expectEqualSlices(u32, &.{vk.VK_F1 + 1}, group.backward.list.slice());
    try testing.expectEqual(true, group.includes_login_clients);
    try testing.expectEqual(false, group.stops_at_ends);
}

test "parseGroup of an empty group has no members or keys" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const group = try parseGroup(arena_state.allocator(), "");
    try testing.expectEqual(0, group.members.len);
    try testing.expect(group.isEmpty());
    try testing.expectEqual(null, group.stops_at_ends);
}

test "hidden characters are imported with no saved position" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const ini: Ini = try .parse(arena, "[thumbnail]\nhiddenCharacters=Pilot One, Pilot Two\n");
    var draft: Draft = .init(arena);
    try build(&draft, &ini, &.{"characterPositions"});
    const characters = draft.root.get("characters").?.array.items;
    try testing.expectEqual(2, characters.len);
    try testing.expectEqualStrings("Pilot Two", characters[1].object.get("name").?.string);
    try testing.expect(characters[1].object.get("hideThumbnail").?.bool);
}

test "a character's window, thumbnail size, name, inactive border and every hotkey are imported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const ini: Ini = try .parse(arena,
        \\[thumbnailSizes]
        \\Pilot%20One=@Size(400 225)
        \\notepad.exe%3A%3ANotes=@Size(1 1)
        \\[clientWindowRects]
        \\Pilot%20One=@Rect(-40 50 900 600)
        \\notepad.exe%3A%3ANotes=@Rect(1 1 1 1)
        \\[thumbnailCustomNames]
        \\Pilot%20One="Ren\xe9, main"
        \\[characterInactiveBorderColors]
        \\Pilot%20One=#111111
        \\[characterHotkeys]
        \\Pilot%20One="1,116,1,0,0|1,117,0,0,0"
    );
    var draft: Draft = .init(arena);
    try build(&draft, &ini, &.{ "characterPositions", "characterColors", "displayNames" });
    const characters = draft.root.get("characters").?.array.items;
    try testing.expectEqual(1, characters.len);
    const pilot = characters[0].object;
    try testing.expectEqual(400, pilot.get("thumbnailSize").?.object.get("width").?.integer);
    try testing.expectEqual(-40, pilot.get("windowPosition").?.object.get("x").?.integer);
    try testing.expectEqualStrings("Ren\u{e9}, main", pilot.get("displayName").?.string);
    try testing.expectEqualStrings("0xFF111111", pilot.get("borderColors").?.object.get("inactiveBorderColor").?.string);
    try testing.expectEqual(2, pilot.get("hotkey").?.array.items.len);
    try testing.expectEqualStrings("1", draft.notes.items[0].parameters[0].value);
}

test "isNonEveWindow matches '<process>.exe::<title>' only" {
    try testing.expect(isNonEveWindow("notepad.exe::Untitled - Notepad"));
    try testing.expect(!isNonEveWindow("Some Pilot"));
    try testing.expect(!isNonEveWindow("Some::Pilot"));
    try testing.expect(!isNonEveWindow("trailing.::title"));
}

test "isInvalid treats empty and @Invalid() as unset" {
    try testing.expect(isInvalid(null));
    try testing.expect(isInvalid(" "));
    try testing.expect(isInvalid("@Invalid()"));
    try testing.expect(!isInvalid("Pilot One"));
}

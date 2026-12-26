//! EVE-O Preview's settings, one flat JSON object written by a WinForms app.
const std = @import("std");
const vk = @import("../../platform/virtual_keys.zig");
const values = @import("values.zig");
const draft_mod = @import("draft.zig");
const key_list = @import("../key_list.zig");

const Value = std.json.Value;
const Draft = draft_mod.Draft;
const KeyList = key_list.KeyList;
const Section = draft_mod.Section;

const SKIPPED_PLACEHOLDER_NOTE = "Skipped {n} placeholder item(s) from EVE-O Preview's default config - not real characters.";
/// EVE-O Preview's fixed number of cycle groups.
const CYCLE_GROUP_COUNT = 5;

/// .NET's named colours, the CSS3/X11 set.
const NAMED_COLORS = [_]struct { []const u8, u24 }{
    .{ "aliceblue", 0xF0F8FF },       .{ "antiquewhite", 0xFAEBD7 },      .{ "aqua", 0x00FFFF },                 .{ "aquamarine", 0x7FFFD4 },
    .{ "azure", 0xF0FFFF },           .{ "beige", 0xF5F5DC },             .{ "bisque", 0xFFE4C4 },               .{ "black", 0x000000 },
    .{ "blanchedalmond", 0xFFEBCD },  .{ "blue", 0x0000FF },              .{ "blueviolet", 0x8A2BE2 },           .{ "brown", 0xA52A2A },
    .{ "burlywood", 0xDEB887 },       .{ "cadetblue", 0x5F9EA0 },         .{ "chartreuse", 0x7FFF00 },           .{ "chocolate", 0xD2691E },
    .{ "coral", 0xFF7F50 },           .{ "cornflowerblue", 0x6495ED },    .{ "cornsilk", 0xFFF8DC },             .{ "crimson", 0xDC143C },
    .{ "cyan", 0x00FFFF },            .{ "darkblue", 0x00008B },          .{ "darkcyan", 0x008B8B },             .{ "darkgoldenrod", 0xB8860B },
    .{ "darkgray", 0xA9A9A9 },        .{ "darkgreen", 0x006400 },         .{ "darkgrey", 0xA9A9A9 },             .{ "darkkhaki", 0xBDB76B },
    .{ "darkmagenta", 0x8B008B },     .{ "darkolivegreen", 0x556B2F },    .{ "darkorange", 0xFF8C00 },           .{ "darkorchid", 0x9932CC },
    .{ "darkred", 0x8B0000 },         .{ "darksalmon", 0xE9967A },        .{ "darkseagreen", 0x8FBC8F },         .{ "darkslateblue", 0x483D8B },
    .{ "darkslategray", 0x2F4F4F },   .{ "darkslategrey", 0x2F4F4F },     .{ "darkturquoise", 0x00CED1 },        .{ "darkviolet", 0x9400D3 },
    .{ "deeppink", 0xFF1493 },        .{ "deepskyblue", 0x00BFFF },       .{ "dimgray", 0x696969 },              .{ "dimgrey", 0x696969 },
    .{ "dodgerblue", 0x1E90FF },      .{ "firebrick", 0xB22222 },         .{ "floralwhite", 0xFFFAF0 },          .{ "forestgreen", 0x228B22 },
    .{ "fuchsia", 0xFF00FF },         .{ "gainsboro", 0xDCDCDC },         .{ "ghostwhite", 0xF8F8FF },           .{ "gold", 0xFFD700 },
    .{ "goldenrod", 0xDAA520 },       .{ "gray", 0x808080 },              .{ "grey", 0x808080 },                 .{ "green", 0x008000 },
    .{ "greenyellow", 0xADFF2F },     .{ "honeydew", 0xF0FFF0 },          .{ "hotpink", 0xFF69B4 },              .{ "indianred", 0xCD5C5C },
    .{ "indigo", 0x4B0082 },          .{ "ivory", 0xFFFFF0 },             .{ "khaki", 0xF0E68C },                .{ "lavender", 0xE6E6FA },
    .{ "lavenderblush", 0xFFF0F5 },   .{ "lawngreen", 0x7CFC00 },         .{ "lemonchiffon", 0xFFFACD },         .{ "lightblue", 0xADD8E6 },
    .{ "lightcoral", 0xF08080 },      .{ "lightcyan", 0xE0FFFF },         .{ "lightgoldenrodyellow", 0xFAFAD2 }, .{ "lightgray", 0xD3D3D3 },
    .{ "lightgreen", 0x90EE90 },      .{ "lightgrey", 0xD3D3D3 },         .{ "lightpink", 0xFFB6C1 },            .{ "lightsalmon", 0xFFA07A },
    .{ "lightseagreen", 0x20B2AA },   .{ "lightskyblue", 0x87CEFA },      .{ "lightslategray", 0x778899 },       .{ "lightslategrey", 0x778899 },
    .{ "lightsteelblue", 0xB0C4DE },  .{ "lightyellow", 0xFFFFE0 },       .{ "lime", 0x00FF00 },                 .{ "limegreen", 0x32CD32 },
    .{ "linen", 0xFAF0E6 },           .{ "magenta", 0xFF00FF },           .{ "maroon", 0x800000 },               .{ "mediumaquamarine", 0x66CDAA },
    .{ "mediumblue", 0x0000CD },      .{ "mediumorchid", 0xBA55D3 },      .{ "mediumpurple", 0x9370DB },         .{ "mediumseagreen", 0x3CB371 },
    .{ "mediumslateblue", 0x7B68EE }, .{ "mediumspringgreen", 0x00FA9A }, .{ "mediumturquoise", 0x48D1CC },      .{ "mediumvioletred", 0xC71585 },
    .{ "midnightblue", 0x191970 },    .{ "mintcream", 0xF5FFFA },         .{ "mistyrose", 0xFFE4E1 },            .{ "moccasin", 0xFFE4B5 },
    .{ "navajowhite", 0xFFDEAD },     .{ "navy", 0x000080 },              .{ "oldlace", 0xFDF5E6 },              .{ "olive", 0x808000 },
    .{ "olivedrab", 0x6B8E23 },       .{ "orange", 0xFFA500 },            .{ "orangered", 0xFF4500 },            .{ "orchid", 0xDA70D6 },
    .{ "palegoldenrod", 0xEEE8AA },   .{ "palegreen", 0x98FB98 },         .{ "paleturquoise", 0xAFEEEE },        .{ "palevioletred", 0xDB7093 },
    .{ "papayawhip", 0xFFEFD5 },      .{ "peachpuff", 0xFFDAB9 },         .{ "peru", 0xCD853F },                 .{ "pink", 0xFFC0CB },
    .{ "plum", 0xDDA0DD },            .{ "powderblue", 0xB0E0E6 },        .{ "purple", 0x800080 },               .{ "rebeccapurple", 0x663399 },
    .{ "red", 0xFF0000 },             .{ "rosybrown", 0xBC8F8F },         .{ "royalblue", 0x4169E1 },            .{ "saddlebrown", 0x8B4513 },
    .{ "salmon", 0xFA8072 },          .{ "sandybrown", 0xF4A460 },        .{ "seagreen", 0x2E8B57 },             .{ "seashell", 0xFFF5EE },
    .{ "sienna", 0xA0522D },          .{ "silver", 0xC0C0C0 },            .{ "skyblue", 0x87CEEB },              .{ "slateblue", 0x6A5ACD },
    .{ "slategray", 0x708090 },       .{ "slategrey", 0x708090 },         .{ "snow", 0xFFFAFA },                 .{ "springgreen", 0x00FF7F },
    .{ "steelblue", 0x4682B4 },       .{ "tan", 0xD2B48C },               .{ "teal", 0x008080 },                 .{ "thistle", 0xD8BFD8 },
    .{ "tomato", 0xFF6347 },          .{ "turquoise", 0x40E0D0 },         .{ "violet", 0xEE82EE },               .{ "wheat", 0xF5DEB3 },
    .{ "white", 0xFFFFFF },           .{ "whitesmoke", 0xF5F5F5 },        .{ "yellow", 0xFFFF00 },               .{ "yellowgreen", 0x9ACD32 },
};

/// Key names of WinForms that virtual_keys spells otherwise; a few keys have two.
const WINFORMS_KEYS = [_]struct { []const u8, u32 }{
    .{ "Add", vk.VK_ADD },            .{ "Subtract", vk.VK_SUBTRACT },               .{ "Multiply", vk.VK_MULTIPLY },
    .{ "Divide", vk.VK_DIVIDE },      .{ "Decimal", vk.VK_DECIMAL },                 .{ "Oemplus", vk.VK_OEM_PLUS },
    .{ "OemMinus", vk.VK_OEM_MINUS }, .{ "Oemcomma", vk.VK_OEM_COMMA },              .{ "OemPeriod", vk.VK_OEM_PERIOD },
    .{ "Oem1", vk.VK_OEM_1 },         .{ "OemSemicolon", vk.VK_OEM_1 },              .{ "Oem2", vk.VK_OEM_2 },
    .{ "OemQuestion", vk.VK_OEM_2 },  .{ "Oem3", vk.VK_OEM_3 },                      .{ "Oemtilde", vk.VK_OEM_3 },
    .{ "Oem4", vk.VK_OEM_4 },         .{ "OemOpenBrackets", vk.VK_OEM_4 },           .{ "Oem5", vk.VK_OEM_5 },
    .{ "OemPipe", vk.VK_OEM_5 },      .{ "Oem6", vk.VK_OEM_6 },                      .{ "OemCloseBrackets", vk.VK_OEM_6 },
    .{ "Oem7", vk.VK_OEM_7 },         .{ "OemQuotes", vk.VK_OEM_7 },                 .{ "Oem8", vk.VK_OEM_8 },
    .{ "Oem102", vk.VK_OEM_102 },     .{ "OemBackslash", vk.VK_OEM_102 },            .{ "Prior", vk.VK_PRIOR },
    .{ "Next", vk.VK_NEXT },          .{ "Return", vk.VK_RETURN },                   .{ "Back", vk.VK_BACK },
    .{ "Capital", vk.VK_CAPITAL },    .{ "Scroll", vk.VK_SCROLL },                   .{ "Snapshot", vk.VK_SNAPSHOT },
    .{ "Apps", vk.VK_APPS },          .{ "Menu", vk.VK_MENU },                       .{ "ControlKey", vk.VK_CONTROL },
    .{ "ShiftKey", vk.VK_SHIFT },     .{ "MediaNextTrack", vk.VK_MEDIA_NEXT_TRACK }, .{ "MediaPreviousTrack", vk.VK_MEDIA_PREV_TRACK },
};

/// It has no wrapper key, so it's recognised by a few fields it always writes.
pub fn isFile(root: Value) bool {
    if (values.get(root, "CycleGroup1ForwardHotkeys")) |v| {
        if (v == .array) return true;
    }
    return values.objectAt(root, "FlatLayout") != null or values.objectAt(root, "DisableThumbnail") != null;
}

pub fn sections(draft: *Draft, root: Value) ![]const Section {
    var positioned: std.array_hash_map.String(void) = .empty;
    var position_count: usize = 0;
    for ([_][]const u8{ "FlatLayout", "PerClientThumbnailSize", "DisableThumbnail" }) |map| {
        position_count += try countCharacters(draft.arena, values.objectAt(root, map), &positioned);
    }
    var colored: std.array_hash_map.String(void) = .empty;
    const color_count = try countCharacters(draft.arena, values.objectAt(root, "PerClientActiveClientHighlightColor"), &colored);
    var hotkeyed: std.array_hash_map.String(void) = .empty;
    const hotkey_count = try countCharacters(draft.arena, values.objectAt(root, "ClientHotkey"), &hotkeyed);
    var group_count: usize = 0;
    for (1..CYCLE_GROUP_COUNT + 1) |group_number| {
        if ((try cycleGroupMembers(draft.arena, root, group_number)).len > 0) group_count += 1;
    }
    const has_appearance = values.has(root, "ThumbnailsOpacity") or values.has(root, "ActiveClientHighlightColor") or
        values.has(root, "OverlayLabelColor") or values.has(root, "ThumbnailSize");

    return draft.arena.dupe(Section, &.{
        .{ .id = "thumbnailAppearance", .title = "Thumbnail Appearance", .hint = .{ .key = "Border color/thickness, text overlay, opacity, hover zoom" }, .is_available = has_appearance },
        .{ .id = "characterPositions", .title = "Character Positions & Sizes", .hint = try draft.countText("{n} character(s) with saved positions", position_count), .is_available = position_count > 0 },
        .{ .id = "characterColors", .title = "Character Colors & Hotkeys", .hint = try draft.colorsHint(color_count, hotkey_count), .is_available = color_count + hotkey_count > 0 },
        .{ .id = "hotkeyGroups", .title = "Hotkey Groups", .hint = try draft.countText("{n} group(s)", group_count), .is_available = group_count > 0 },
        .{ .id = "autoMinimize", .title = "Auto-Minimize", .hint = .{ .key = "Minimize inactive clients" }, .is_available = values.has(root, "MinimizeInactiveClients") },
        .{ .id = "snapping", .title = "Snapping", .hint = .{ .key = "Thumbnail snapping" }, .is_available = values.has(root, "EnableThumbnailSnap") },
    });
}

/// `cycle_group_name` is the translated "Cycle Group {n}", since EVE-O Preview's groups have no names.
pub fn build(draft: *Draft, root: Value, chosen: []const []const u8, cycle_group_name: []const u8) !void {
    if (draft_mod.isChosen(chosen, "thumbnailAppearance")) try appearance(draft, root);
    if (draft_mod.isChosen(chosen, "characterPositions")) try characterPositions(draft, root);
    if (draft_mod.isChosen(chosen, "characterColors")) try colorsAndHotkeys(draft, root);
    if (draft_mod.isChosen(chosen, "hotkeyGroups")) try hotkeyGroups(draft, root, cycle_group_name);
    if (draft_mod.isChosen(chosen, "autoMinimize")) {
        if (values.get(root, "MinimizeInactiveClients")) |v| try draft.setBool("autoMinimize.enabled", values.truthy(v));
    }
    if (draft_mod.isChosen(chosen, "snapping")) {
        if (values.get(root, "EnableThumbnailSnap")) |v| try draft.setBool("snapping.enabled", values.truthy(v));
    }
}

/// "#RRGGBB", "#AARRGGBB", a .NET colour name or its numbers; alpha is dropped, as borders and text here are opaque.
fn color(text: []const u8) ?u32 {
    const trimmed = std.mem.trim(u8, text, " \t");
    if (std.mem.startsWith(u8, trimmed, "#")) {
        if (trimmed.len == 9) {
            const argb = std.fmt.parseInt(u32, trimmed[1..], 16) catch return null;
            return 0xFF000000 | (argb & 0x00FFFFFF);
        }
        return values.rgbColor(trimmed);
    }
    for (NAMED_COLORS) |entry| {
        if (std.ascii.eqlIgnoreCase(trimmed, entry[0])) return 0xFF000000 | @as(u32, entry[1]);
    }
    return numericColor(trimmed);
}

/// "R, G, B", or "A, R, G, B" when translucent: how .NET writes a colour picked by its value, even one that has a name.
fn numericColor(text: []const u8) ?u32 {
    var buffer: [4]u8 = undefined;
    var channels: std.ArrayList(u8) = .initBuffer(&buffer);
    var it = std.mem.splitScalar(u8, text, ',');
    while (it.next()) |part| {
        const channel = std.fmt.parseInt(u8, std.mem.trim(u8, part, " \t"), 10) catch return null;
        channels.appendBounded(channel) catch return null;
    }
    if (channels.items.len < 3) return null;
    const rgb = std.mem.readInt(u24, channels.items[channels.items.len - 3 ..][0..3], .big);
    return 0xFF000000 | @as(u32, rgb);
}

/// WinForms writes a Size or Point as "W, H" / "X, Y".
fn pair(value: ?Value) ?[2]f64 {
    const unwrapped = value orelse return null;
    if (unwrapped != .string) return null;
    var parts = std.mem.tokenizeAny(u8, unwrapped.string, ", \t");
    const first = values.parseIntLoose(parts.next()) orelse return null;
    const second = values.parseIntLoose(parts.next()) orelse return null;
    return .{ @floatFromInt(first), @floatFromInt(second) };
}

/// WinForms names the digit row "D0".."D9" in older files.
fn baseKey(token: []const u8) ?u32 {
    const trimmed = std.mem.trim(u8, token, " \t");
    if (trimmed.len == 2 and std.ascii.toUpper(trimmed[0]) == 'D' and std.ascii.isDigit(trimmed[1])) return trimmed[1];
    for (WINFORMS_KEYS) |key| {
        if (std.ascii.eqlIgnoreCase(trimmed, key[0])) return key[1];
    }
    return values.legacyBaseKey(trimmed);
}

/// "Ctrl+Alt+F14", or "Control+Alt+F14" in older files.
fn hotkey(raw: []const u8) ?u32 {
    const key_start = if (std.mem.findScalarLast(u8, raw, '+')) |plus_index| plus_index + 1 else 0;
    var modifiers: u32 = 0;
    var words = std.mem.tokenizeScalar(u8, raw[0..key_start], '+');
    while (words.next()) |word| modifiers |= values.modifierWord(std.mem.trim(u8, word, " \t")) orelse return null;
    return vk.combineKey(baseKey(raw[key_start..]) orelse return null, modifiers);
}

fn boundKeys(arena: std.mem.Allocator, list: []const Value) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (list) |v| {
        if (v == .string and std.mem.trim(u8, v.string, " \t").len > 0) try out.append(arena, v.string);
    }
    return out.items;
}

/// Every key that converts and fits, noting each one left out; EVE-O Preview can bind any number.
fn groupKeys(draft: *Draft, bound: []const []const u8, group_name: []const u8, failed_note: []const u8) !KeyList {
    var keys: KeyList = .empty;
    for (bound) |raw| {
        const combo = hotkey(raw) orelse {
            try draft.note(failed_note, &.{ .{ .name = "name", .value = group_name }, .{ .name = "key", .value = raw } });
            continue;
        };
        if (!keys.append(combo)) {
            try draft.note("Hotkey group \"{name}\": key \"{key}\" was skipped, as a hotkey can have {n} keys at most.", &.{ .{ .name = "name", .value = group_name }, .{ .name = "key", .value = raw }, .{ .name = "n", .value = try draft.format(key_list.MAX_KEYS) } });
        }
    }
    return keys;
}

/// In the order EVE-O Preview cycles them, its ClientsOrder index.
fn cycleGroupMembers(arena: std.mem.Allocator, root: Value, group_number: usize) ![]const []const u8 {
    const key = try arena.print("CycleGroup{d}ClientsOrder", .{group_number});
    const order = values.objectAt(root, key) orelse return &.{};
    const Member = struct { name: []const u8, order: f64 };
    var members: std.ArrayList(Member) = .empty;
    var it = order.object.iterator();
    while (it.next()) |entry| {
        const name = values.characterName(entry.key_ptr.*) orelse continue;
        try members.append(arena, .{ .name = name, .order = values.number(entry.value_ptr.*) orelse 0 });
    }
    std.mem.sort(Member, members.items, {}, struct {
        fn lessThan(_: void, first: Member, second: Member) bool {
            return first.order < second.order;
        }
    }.lessThan);
    const names = try arena.alloc([]const u8, members.items.len);
    for (members.items, names) |member, *name| name.* = member.name;
    return names;
}

fn countCharacters(arena: std.mem.Allocator, map: ?Value, seen: *std.array_hash_map.String(void)) !usize {
    const object = map orelse return 0;
    var new_count: usize = 0;
    for (object.object.keys()) |key| {
        const name = values.characterName(key) orelse continue;
        if (!(try seen.getOrPut(arena, name)).found_existing) new_count += 1;
    }
    return new_count;
}

fn appearance(draft: *Draft, root: Value) !void {
    if (values.jsonNumber(values.get(root, "ThumbnailsOpacity"))) |fraction| {
        try draft.setNumber("thumbnail.thumbnailOpacity", std.math.clamp(@round(fraction * 255), 0, 255));
    }
    if (values.get(root, "EnableActiveClientHighlight")) |v| try draft.setBool("thumbnail.showBorderWhenFocused", values.truthy(v));
    if (values.stringAt(root, "ActiveClientHighlightColor")) |raw| {
        if (color(raw)) |parsed| {
            try draft.setColor("thumbnail.borderColor", parsed);
        } else {
            try draft.note("Active client highlight color \"{color}\" wasn't recognized and was skipped.", &.{.{ .name = "color", .value = raw }});
        }
    }
    try draft.setNumber("thumbnail.borderWidth", values.jsonNumber(values.get(root, "ActiveClientHighlightThickness")));

    // One "frames on every thumbnail" toggle rather than separate active and inactive borders.
    if (values.get(root, "ShowThumbnailFrames")) |v| try draft.setBool("thumbnail.showBorderWhenInactive", values.truthy(v));
    if (values.get(root, "ShowThumbnailOverlays")) |v| try draft.setBool("thumbnail.showText", values.truthy(v));

    if (values.stringAt(root, "OverlayLabelColor")) |raw| {
        if (color(raw)) |parsed| {
            try draft.setColor("thumbnail.characterNameText.color", parsed);
        } else {
            try draft.note("Overlay label color \"{color}\" wasn't recognized and was skipped.", &.{.{ .name = "color", .value = raw }});
        }
    }
    try draft.setOverlayFont(null, values.jsonNumber(values.get(root, "OverlayLabelSize")));
    try draft.setString("thumbnail.characterNameText.style.position", values.anchorName(values.jsonNumber(values.get(root, "OverlayLabelAnchor"))));

    if (values.get(root, "HideThumbnailsOnLostFocus")) |v| try draft.setBool("thumbnail.hideWhenNoEveFocus", values.truthy(v));
    if (values.get(root, "HideActiveClientThumbnail")) |v| try draft.setBool("thumbnail.activeThumbnailHidden", values.truthy(v));

    if (values.get(root, "EnableThumbnailZoom")) |v| try draft.setBool("interaction.hoverZoomEnabled", values.truthy(v));
    // EVE-O stores a multiple, not a percentage.
    if (values.jsonNumber(values.get(root, "ThumbnailZoomFactor"))) |factor| try draft.setNumber("interaction.hoverZoomPercent", factor * 100);
    try draft.setString("interaction.hoverZoomAnchor", values.anchorName(values.jsonNumber(values.get(root, "ThumbnailZoomAnchor"))));

    if (pair(values.get(root, "ThumbnailSize"))) |size| {
        try draft.setNumber("thumbnail.width", size[0]);
        try draft.setNumber("thumbnail.height", size[1]);
    }
}

fn characterPositions(draft: *Draft, root: Value) !void {
    var skipped_names: std.array_hash_map.String(void) = .empty;

    if (values.objectAt(root, "FlatLayout")) |layout| {
        var it = layout.object.iterator();
        while (it.next()) |entry| {
            const name = values.characterName(entry.key_ptr.*) orelse {
                try skipped_names.put(draft.arena, entry.key_ptr.*, {});
                continue;
            };
            const point = pair(entry.value_ptr.*) orelse continue;
            try draft.putPosition(try draft.character(name), point[0], point[1]);
        }
    }
    if (values.objectAt(root, "PerClientThumbnailSize")) |sizes| {
        var it = sizes.object.iterator();
        while (it.next()) |entry| {
            const name = values.characterName(entry.key_ptr.*) orelse {
                try skipped_names.put(draft.arena, entry.key_ptr.*, {});
                continue;
            };
            const size = pair(entry.value_ptr.*) orelse continue;
            const character = try draft.character(name);
            try draft.put(character, "thumbnailSize.width", values.numberValue(size[0]));
            try draft.put(character, "thumbnailSize.height", values.numberValue(size[1]));
        }
    }
    if (values.objectAt(root, "DisableThumbnail")) |disabled| {
        var it = disabled.object.iterator();
        while (it.next()) |entry| {
            const name = values.characterName(entry.key_ptr.*) orelse {
                try skipped_names.put(draft.arena, entry.key_ptr.*, {});
                continue;
            };
            if (!values.truthy(entry.value_ptr.*)) continue;
            try draft.put(try draft.character(name), "hideThumbnail", .{ .bool = true });
        }
    }
    if (skipped_names.count() > 0) try draft.noteCount(SKIPPED_PLACEHOLDER_NOTE, "n", skipped_names.count());
}

fn colorsAndHotkeys(draft: *Draft, root: Value) !void {
    var skipped_names: std.array_hash_map.String(void) = .empty;
    if (values.objectAt(root, "PerClientActiveClientHighlightColor")) |colors| {
        var it = colors.object.iterator();
        while (it.next()) |entry| {
            const name = values.characterName(entry.key_ptr.*) orelse {
                try skipped_names.put(draft.arena, entry.key_ptr.*, {});
                continue;
            };
            if (entry.value_ptr.* != .string or !values.hasText(entry.value_ptr.string)) continue;
            const raw = entry.value_ptr.string;
            const border_color = color(raw) orelse {
                try draft.note("Highlight color \"{color}\" for \"{name}\" wasn't recognized and was skipped.", &.{ .{ .name = "color", .value = raw }, .{ .name = "name", .value = name } });
                continue;
            };
            try draft.put(try draft.character(name), "borderColors.activeBorderColor", try values.colorValue(draft.arena, border_color));
        }
    }

    if (values.objectAt(root, "ClientHotkey")) |hotkeys| {
        var it = hotkeys.object.iterator();
        while (it.next()) |entry| {
            const name = values.characterName(entry.key_ptr.*) orelse {
                try skipped_names.put(draft.arena, entry.key_ptr.*, {});
                continue;
            };
            if (entry.value_ptr.* != .string or !values.hasText(entry.value_ptr.string)) continue;
            const combo = hotkey(entry.value_ptr.string) orelse {
                try draft.noteSkippedHotkey(name, entry.value_ptr.string);
                continue;
            };
            try draft.put(try draft.character(name), "hotkey", try values.keyValue(draft.arena, combo));
        }
    }

    if (skipped_names.count() > 0) try draft.noteCount(SKIPPED_PLACEHOLDER_NOTE, "n", skipped_names.count());
}

fn hotkeyGroups(draft: *Draft, root: Value, cycle_group_name: []const u8) !void {
    for (1..CYCLE_GROUP_COUNT + 1) |group_number| {
        const members = try cycleGroupMembers(draft.arena, root, group_number);
        if (members.len == 0) continue;
        const forward_bound = try boundKeys(draft.arena, values.arrayAt(root, try draft.arena.print("CycleGroup{d}ForwardHotkeys", .{group_number})));
        const backward_bound = try boundKeys(draft.arena, values.arrayAt(root, try draft.arena.print("CycleGroup{d}BackwardHotkeys", .{group_number})));
        const name = try std.mem.replaceOwned(u8, draft.arena, cycle_group_name, "{n}", try draft.format(group_number));
        const forward = try groupKeys(draft, forward_bound, name, "Hotkey group \"{name}\": forward key \"{key}\" can't be converted.");
        const backward = try groupKeys(draft, backward_bound, name, "Hotkey group \"{name}\": backward key \"{key}\" can't be converted.");

        var list: std.json.Array = .init(draft.arena);
        for (members) |member| try list.append(.{ .string = member });
        const group = try draft.item("hotkeyGroups", "name", name);
        try draft.put(group, "characters", .{ .array = list });
        try draft.put(group, "forwardKey", try values.keysValue(draft.arena, forward));
        try draft.put(group, "backwardKey", try values.keysValue(draft.arena, backward));
    }
}

const testing = std.testing;

fn parseTestObject(arena: std.mem.Allocator, text: []const u8) !Value {
    return std.json.parseFromSliceLeaky(Value, arena, text, .{});
}

test "color reads #RRGGBB, drops #AARRGGBB's alpha and knows .NET names in any case" {
    try testing.expectEqual(0xFF1A2B3C, color("#1A2B3C").?);
    try testing.expectEqual(0xFF1A2B3C, color("#801A2B3C").?);
    try testing.expectEqual(0xFF6495ED, color(" CornflowerBlue ").?);
    try testing.expectEqual(0xFF000000, color("black").?);
    try testing.expect(color("#80GGGGGG") == null);
    try testing.expect(color("NotAColor") == null);
}

test "color reads .NET's comma-separated numbers, dropping a leading alpha" {
    try testing.expectEqual(0xFFEB1717, color("235, 23, 23").?);
    try testing.expectEqual(0xFFEB1717, color("128, 235, 23, 23").?);
    try testing.expectEqual(0xFFFF0000, color(" 255,0,0 ").?);
    try testing.expect(color("235, 23") == null);
    try testing.expect(color("1, 2, 3, 4, 5") == null);
    try testing.expect(color("256, 0, 0") == null);
    try testing.expect(color("235, , 23") == null);
    try testing.expect(color("") == null);
}

test "a character's custom highlight colour is imported, and one that can't be read is noted" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var draft: Draft = .init(arena);
    try colorsAndHotkeys(&draft, try parseTestObject(arena,
        \\{"PerClientActiveClientHighlightColor":{"EVE - Pilot A":"18, 171, 52","EVE - Pilot B":"18, 171"}}
    ));
    const characters = draft.root.get("characters").?.array.items;
    try testing.expectEqual(1, characters.len);
    try testing.expectEqualStrings("Pilot A", characters[0].object.get("name").?.string);
    try testing.expectEqualStrings("0xFF12AB34", characters[0].object.get("borderColors").?.object.get("activeBorderColor").?.string);
    try testing.expectEqual(1, draft.notes.items.len);
    try testing.expectEqualStrings("Pilot B", draft.notes.items[0].parameters[1].value);
}

test "appearance reads hover zoom from the key EVE-O Preview saves it under" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var draft: Draft = .init(arena);
    try appearance(&draft, try parseTestObject(arena, "{\"EnableThumbnailZoom\":true}"));
    try testing.expect(draft.root.get("interaction").?.object.get("hoverZoomEnabled").?.bool);
}

test "pair reads WinForms' \"W, H\" strings" {
    const size = pair(.{ .string = "384, 216" }).?;
    try testing.expectEqual(384, size[0]);
    try testing.expectEqual(216, size[1]);
    const point = pair(.{ .string = "-1920,40" }).?;
    try testing.expectEqual(-1920, point[0]);
    try testing.expectEqual(40, point[1]);
    try testing.expect(pair(.{ .string = "384" }) == null);
    try testing.expect(pair(.{ .integer = 384 }) == null);
    try testing.expect(pair(null) == null);
}

test "hotkey reads the Ctrl and key names WinForms writes" {
    try testing.expectEqual(vk.combineKey(vk.VK_F1 + 4, vk.MOD_CONTROL), hotkey("Ctrl+F5").?);
    try testing.expectEqual(vk.combineKey(vk.VK_ADD, vk.MOD_ALT), hotkey("Alt+Add").?);
    try testing.expectEqual(vk.combineKey(vk.VK_NEXT, vk.MOD_CONTROL | vk.MOD_SHIFT), hotkey("Ctrl+Shift+PgDn").?);
    try testing.expectEqual(vk.combineKey('5', vk.MOD_SHIFT), hotkey("Shift+5").?);
    try testing.expectEqual(vk.VK_OEM_3, hotkey("Oemtilde").?);
    try testing.expectEqual(vk.VK_XBUTTON1, hotkey("XButton1").?);
    try testing.expectEqual(vk.VK_BACK, hotkey("Back").?);
}

test "hotkey reads WinForms' modifier names, digit row and Win keys" {
    try testing.expectEqual(vk.combineKey(vk.VK_F1 + 13, vk.MOD_CONTROL | vk.MOD_ALT), hotkey("Control+Alt+F14").?);
    try testing.expectEqual(vk.combineKey('5', vk.MOD_SHIFT), hotkey("Shift + D5").?);
    try testing.expectEqual(vk.combineKey(vk.VK_LWIN, 0), hotkey("RWin").?);
    try testing.expectEqual(vk.combineKey('A', 0), hotkey("A").?);
}

test "hotkey rejects unknown modifiers, a missing key and an empty binding" {
    try testing.expect(hotkey("Hyper+A") == null);
    try testing.expect(hotkey("Control+") == null);
    try testing.expect(hotkey("") == null);
    try testing.expect(hotkey("+") == null);
}

test "groupKeys notes each key past the most a hotkey can have" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var draft: Draft = .init(arena_state.allocator());
    const keys = try groupKeys(&draft, &.{ "F1", "F2", "F3", "F4", "F1" }, "Miners", "");
    try testing.expectEqualSlices(u32, &.{ vk.VK_F1, vk.VK_F1 + 1, vk.VK_F1 + 2 }, keys.slice());
    try testing.expectEqual(1, draft.notes.items.len);
    try testing.expectEqualStrings("F4", draft.notes.items[0].parameters[1].value);
}

test "cycleGroupMembers sorts by ClientsOrder and drops placeholders" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const root = try parseTestObject(arena,
        \\{"CycleGroup2ClientsOrder":{"EVE - Pilot B":2,"Example Name1":0,"EVE - Pilot A":1}}
    );
    const members = try cycleGroupMembers(arena, root, 2);
    try testing.expectEqual(2, members.len);
    try testing.expectEqualStrings("Pilot A", members[0]);
    try testing.expectEqualStrings("Pilot B", members[1]);
    try testing.expectEqual(0, (try cycleGroupMembers(arena, root, 1)).len);
}

test "isFile recognises EVE-O Preview by fields it always writes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expect(isFile(try parseTestObject(arena, "{\"CycleGroup1ForwardHotkeys\":[]}")));
    try testing.expect(isFile(try parseTestObject(arena, "{\"FlatLayout\":{}}")));
    try testing.expect(!isFile(try parseTestObject(arena, "{\"CycleGroup1ForwardHotkeys\":\"F1\"}")));
    try testing.expect(!isFile(try parseTestObject(arena, "{\"_Profiles\":{}}")));
}

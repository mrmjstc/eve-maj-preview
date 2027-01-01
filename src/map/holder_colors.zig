//! The colour each sovereignty holder is shown in: an NPC faction's from a fixed table, an alliance's picked near its logo's; no I/O.
const std = @import("std");
const color_mod = @import("../util/color.zig");
const map_colors = @import("../config/map_colors.zig");
const wire = @import("../config/wire.zig");
const log = @import("../log.zig");

const MapColors = map_colors.MapColors;
const Oklab = color_mod.Oklab;
const slog = log.Scoped("map");

/// The most alliances whose logo colours are kept, against about 70 holding space today.
pub const MAX_ALLIANCES = 200;
/// A cache file with another version is ignored, so a change to how colours are picked takes effect.
const CACHE_VERSION = 2;
/// Kept for a logo with no colour to pick, so it isn't fetched again.
pub const NO_COLOR: u32 = 0;
/// Where NPC faction IDs start; alliance IDs are never in their range.
const FIRST_FACTION_ID = 500_000;
const LAST_FACTION_ID = 500_999;
/// A pixel more see-through than this is the logo's background.
const MIN_ALPHA = 128;
/// Below this a pixel is grey, black or white, which says nothing of the logo's colour.
const MIN_CHROMA: f32 = 0.05;
/// Darker than this, a pixel's hue can't be told.
const MIN_LIGHTNESS: f32 = 0.25;
/// With less of a logo coloured than this, it has no colour to pick.
const MIN_COLORED_PERCENT = 3;
const HUE_BINS = 36;
/// Of a logo's hues, how many an alliance's colour may be picked near.
const MAX_HUES = 3;
/// A hue with less of the logo's colour than this is a detail, unless it's the strongest.
const MIN_HUE_SHARE: f32 = 0.12;
/// Logos are drawn darker and duller than reads well in a dot on the dark map.
const LIGHTNESS_GAIN: f32 = 0.08;
const CHROMA_GAIN: f32 = 1.15;
const PICKED_HUE_STEPS = 48;
/// A darker colour is hard to see on the map, and a lighter one looks white.
const PICKED_LIGHTNESS = [_]f32{ 0.58, 0.66, 0.74, 0.82, 0.90 };
/// A duller colour looks grey.
const PICKED_CHROMA = [_]f32{ 0.07, 0.11, 0.15, 0.19, 0.23, 0.27 };
/// Colours this far apart in OKLab are easily told apart, so more room than this counts for nothing.
const ENOUGH_ROOM: f32 = 0.11;
/// How much a colour's distance from its logo's weighs against the room around it.
const LOGO_PULL: f32 = 0.75;
/// What lightness counts for in that distance, so that a red logo's colour turns dark before it turns orange.
const LIGHTNESS_PULL: f32 = 0.5;
/// Added to that distance for a hue the logo has little of, by how much less than its strongest.
const LESSER_HUE_COST: f32 = 0.1;
/// Against an alliance's 1: factions mostly hold space of their own, so a colour may come nearer theirs.
const FACTION_LEEWAY: f32 = 1.5;
const DEFAULT_MAP_COLORS: MapColors = .{};
/// What systems without a holder's colour are shown in, until the user changes them.
const MAP_GREYS = [_]u32{ DEFAULT_MAP_COLORS.quiet_color, DEFAULT_MAP_COLORS.other_holder_color };

const FactionColor = struct { id: u32, color: u32 };

/// The cache file's JSON.
const CacheFile = struct {
    version: u32 = 0,
    alliances: []const CachedAlliance = &.{},
};

const CachedAlliance = struct {
    id: u32,
    /// Null for a logo with no colour to pick.
    color: ?wire.Argb = null,
};

/// The factions holding systems, in the colours they're known by.
const FACTION_COLORS = [_]FactionColor{
    .{ .id = 500001, .color = 0xFF5B9BD5 }, // Caldari State
    .{ .id = 500002, .color = 0xFFC8643C }, // Minmatar Republic
    .{ .id = 500003, .color = 0xFFE3B341 }, // Amarr Empire
    .{ .id = 500004, .color = 0xFF4FC08D }, // Gallente Federation
    .{ .id = 500005, .color = 0xFFA98BE8 }, // Jove Empire
    .{ .id = 500006, .color = 0xFF6CC3F0 }, // CONCORD Assembly
    .{ .id = 500007, .color = 0xFFC9A46A }, // Ammatar Mandate
    .{ .id = 500008, .color = 0xFFC48AD8 }, // Khanid Kingdom
    .{ .id = 500010, .color = 0xFFE6CF4A }, // Guristas Pirates
    .{ .id = 500011, .color = 0xFFE5534B }, // Angel Cartel
    .{ .id = 500012, .color = 0xFFD4334F }, // Blood Raider Covenant
    .{ .id = 500013, .color = 0xFFF08CC0 }, // EverMore
    .{ .id = 500014, .color = 0xFFF2C14E }, // ORE
    .{ .id = 500015, .color = 0xFFE08F45 }, // Thukker Tribe
    .{ .id = 500016, .color = 0xFFE0E0E0 }, // Servant Sisters of EVE
    .{ .id = 500017, .color = 0xFF7FD6D6 }, // The Society of Conscious Thought
    .{ .id = 500018, .color = 0xFF8E9BB0 }, // Mordu's Legion Command
    .{ .id = 500019, .color = 0xFF3FC8B4 }, // Sansha's Nation
    .{ .id = 500020, .color = 0xFF9CCB3B }, // Serpentis
    .{ .id = 500026, .color = 0xFFB8323C }, // Triglavian Collective
    .{ .id = 500027, .color = 0xFF4A86E8 }, // EDENCOM
    .{ .id = 500029, .color = 0xFFD9824A }, // Deathless Circle
};

/// One of a logo's hues.
pub const LogoHue = struct {
    /// Averaged over the pixels that have it.
    lab: Oklab,
    /// Of all the logo's colour, 0 to 1.
    share: f32,
};

/// The strongest first; none for a logo with no colour to pick.
pub const LogoHues = struct {
    hues: [MAX_HUES]LogoHue = undefined,
    count: usize = 0,

    pub fn slice(self: *const LogoHues) []const LogoHue {
        return self.hues[0..self.count];
    }
};

/// The coloured pixels of one stretch of the hue circle, each weighted by its chroma.
const HueBin = struct {
    weight: f32 = 0,
    sum_l: f32 = 0,
    sum_a: f32 = 0,
    sum_b: f32 = 0,
};

const TakenColor = struct {
    lab: Oklab,
    /// What the distance to it is multiplied by: above 1, a new colour may come nearer.
    leeway: f32,
};

/// Picks alliances' colours one after another, each near its logo's but apart from those already on the map.
pub const Picker = struct {
    taken: [MAP_GREYS.len + FACTION_COLORS.len + MAX_ALLIANCES]TakenColor = undefined,
    taken_count: usize = 0,

    /// Keeps clear of the colours `holder_ids` are shown in already; an alliance `colors` doesn't list has none yet.
    pub fn init(holder_ids: []const u32, colors: *const LogoColors) Picker {
        var picker: Picker = .{};
        for (MAP_GREYS) |grey| picker.take(grey, 1);
        for (holder_ids) |id| {
            if (factionColor(id)) |faction_color| {
                picker.take(faction_color, FACTION_LEEWAY);
                continue;
            }
            const logo_color = colors.get(id) orelse continue;
            if (logo_color != NO_COLOR) picker.take(logo_color, 1);
        }
        return picker;
    }

    /// `hues` is empty for an alliance with no logo, which takes whichever colour is most apart.
    pub fn pick(self: *Picker, hues: []const LogoHue) u32 {
        var best_rgb: u32 = 0;
        var best_score = -std.math.inf(f32);
        for (0..PICKED_HUE_STEPS) |hue_step| {
            const hue_degrees = @as(f32, @floatFromInt(hue_step)) * 360 / PICKED_HUE_STEPS;
            for (PICKED_LIGHTNESS) |lightness| {
                for (PICKED_CHROMA) |chroma| {
                    const rgb = color_mod.oklchToRgb(lightness, chroma, hue_degrees) orelse continue;
                    const lab = color_mod.rgbToOklab(rgb);
                    const score = self.roomAround(lab) - LOGO_PULL * distanceFromLogo(lab, hues);
                    if (score <= best_score) continue;
                    best_score = score;
                    best_rgb = rgb;
                }
            }
        }
        const picked = color_mod.withAlpha(best_rgb, 0xFF);
        self.take(picked, 1);
        return picked;
    }

    fn take(self: *Picker, shade: u32, leeway: f32) void {
        if (self.taken_count == self.taken.len) return;
        self.taken[self.taken_count] = .{ .lab = color_mod.rgbToOklab(shade), .leeway = leeway };
        self.taken_count += 1;
    }

    /// The distance to the nearest taken colour, at most ENOUGH_ROOM.
    fn roomAround(self: *const Picker, lab: Oklab) f32 {
        var room = ENOUGH_ROOM;
        for (self.taken[0..self.taken_count]) |taken| room = @min(room, color_mod.oklabDistance(lab, taken.lab) * taken.leeway);
        return room;
    }
};

/// Alliances' colours, in the order their logos were looked at; NO_COLOR for a logo that had none.
pub const LogoColors = struct {
    ids: [MAX_ALLIANCES]u32 = undefined,
    colors: [MAX_ALLIANCES]u32 = undefined,
    count: usize = 0,

    /// Null while its logo hasn't been looked at.
    pub fn get(self: *const LogoColors, id: u32) ?u32 {
        const index = std.mem.findScalar(u32, self.ids[0..self.count], id) orelse return null;
        return self.colors[index];
    }

    /// Left out once the list is full; keepOnly makes room.
    pub fn put(self: *LogoColors, id: u32, logo_color: u32) void {
        if (std.mem.findScalar(u32, self.ids[0..self.count], id)) |index| {
            self.colors[index] = logo_color;
            return;
        }
        if (self.count == MAX_ALLIANCES) return;
        self.ids[self.count] = id;
        self.colors[self.count] = logo_color;
        self.count += 1;
    }

    /// How many of `holder_ids` are alliances whose logos haven't been looked at.
    pub fn missingCount(self: *const LogoColors, holder_ids: []const u32) usize {
        var missing_count: usize = 0;
        for (holder_ids) |id| {
            if (!isFaction(id) and self.get(id) == null) missing_count += 1;
        }
        return missing_count;
    }

    /// Drops every alliance not in `holder_ids`.
    pub fn keepOnly(self: *LogoColors, holder_ids: []const u32) void {
        const old = self.*;
        self.count = 0;
        for (old.ids[0..old.count], old.colors[0..old.count]) |id, logo_color| {
            if (std.mem.findScalar(u32, holder_ids, id) != null) self.put(id, logo_color);
        }
    }

    /// From what toJson wrote; JSON that doesn't parse, or another version, gives an empty list.
    pub fn parse(allocator: std.mem.Allocator, json_text: []const u8) LogoColors {
        var colors: LogoColors = .{};
        const parsed = wire.parse(CacheFile, allocator, json_text) catch |err| {
            slog.warn("Failed to parse the alliance logo colours, fetching them again: {}", .{err});
            return colors;
        };
        defer parsed.deinit();
        if (parsed.value.version != CACHE_VERSION) return colors;
        for (parsed.value.alliances) |alliance| colors.put(alliance.id, if (alliance.color) |shade| shade.value else NO_COLOR);
        return colors;
    }

    /// Caller frees.
    pub fn toJson(self: *const LogoColors, allocator: std.mem.Allocator) ![]u8 {
        const alliances = try allocator.alloc(CachedAlliance, self.count);
        defer allocator.free(alliances);
        for (alliances, self.ids[0..self.count], self.colors[0..self.count]) |*alliance, id, logo_color| {
            alliance.* = .{ .id = id, .color = if (logo_color == NO_COLOR) null else .{ .value = logo_color } };
        }
        return std.json.Stringify.valueAlloc(allocator, CacheFile{ .version = CACHE_VERSION, .alliances = alliances }, .{ .whitespace = .indent_2 });
    }
};

pub fn isFaction(id: u32) bool {
    return id >= FIRST_FACTION_ID and id <= LAST_FACTION_ID;
}

/// Null for an alliance, or a faction the table doesn't know.
pub fn factionColor(id: u32) ?u32 {
    for (FACTION_COLORS) |faction| {
        if (faction.id == id) return faction.color;
    }
    return null;
}

/// The hues most of a logo's coloured RGBA `pixels` share; none when too little of it has colour.
pub fn logoHues(pixels: []const u8) LogoHues {
    var bins: [HUE_BINS]HueBin = @splat(.{});
    var total_weight: f32 = 0;
    var opaque_count: usize = 0;
    var colored_count: usize = 0;
    var index: usize = 0;
    while (index + 4 <= pixels.len) : (index += 4) {
        if (pixels[index + 3] < MIN_ALPHA) continue;
        opaque_count += 1;
        const rgb = (@as(u32, pixels[index]) << 16) | (@as(u32, pixels[index + 1]) << 8) | pixels[index + 2];
        const lab = color_mod.rgbToOklab(rgb);
        const chroma = chromaOf(lab);
        if (chroma < MIN_CHROMA or lab.l < MIN_LIGHTNESS) continue;
        colored_count += 1;
        // Weighted by chroma, so a logo's vivid parts outweigh its washed-out ones.
        const bin = &bins[hueBin(lab)];
        bin.weight += chroma;
        bin.sum_l += lab.l * chroma;
        bin.sum_a += lab.a * chroma;
        bin.sum_b += lab.b * chroma;
        total_weight += chroma;
    }
    var logo: LogoHues = .{};
    if (colored_count == 0 or colored_count * 100 < opaque_count * MIN_COLORED_PERCENT) return logo;

    while (logo.count < MAX_HUES) {
        // A hue on a bin's edge splits between two, so each bin is judged with its neighbours.
        var best_bin: usize = 0;
        var best: HueBin = .{};
        for (0..HUE_BINS) |bin| {
            const sum = neighbourhoodSum(&bins, bin);
            if (sum.weight <= best.weight) continue;
            best = sum;
            best_bin = bin;
        }
        const share = best.weight / total_weight;
        if (best.weight == 0 or (logo.count > 0 and share < MIN_HUE_SHARE)) break;
        logo.hues[logo.count] = .{ .lab = .{ .l = best.sum_l / best.weight, .a = best.sum_a / best.weight, .b = best.sum_b / best.weight }, .share = share };
        logo.count += 1;
        for (neighbourhood(best_bin)) |bin| bins[bin] = .{};
    }
    return logo;
}

/// To the nearest of `hues` as they'd be shown, the lesser ones counting as farther; 0 without any.
fn distanceFromLogo(lab: Oklab, hues: []const LogoHue) f32 {
    if (hues.len == 0) return 0;
    var nearest = std.math.inf(f32);
    for (hues) |hue| {
        const wanted = shownHue(hue.lab);
        const delta_l = (lab.l - wanted.l) * LIGHTNESS_PULL;
        const delta_a = lab.a - wanted.a;
        const delta_b = lab.b - wanted.b;
        const distance = @sqrt(delta_l * delta_l + delta_a * delta_a + delta_b * delta_b);
        nearest = @min(nearest, distance + LESSER_HUE_COST * (1 - hue.share / hues[0].share));
    }
    return nearest;
}

/// A logo's hue, brought within what reads on the dark map.
fn shownHue(lab: Oklab) Oklab {
    const chroma = chromaOf(lab);
    const scale = std.math.clamp(chroma * CHROMA_GAIN, 0.09, 0.24) / chroma;
    return .{ .l = std.math.clamp(lab.l + LIGHTNESS_GAIN, 0.60, 0.88), .a = lab.a * scale, .b = lab.b * scale };
}

fn chromaOf(lab: Oklab) f32 {
    return @sqrt(lab.a * lab.a + lab.b * lab.b);
}

fn hueBin(lab: Oklab) usize {
    const turns = std.math.atan2(lab.b, lab.a) / (2 * std.math.pi);
    const wrapped = turns - @floor(turns);
    return @min(HUE_BINS - 1, @as(usize, @intFromFloat(wrapped * HUE_BINS)));
}

/// `bin` and the bins either side of it, wrapping round the hue circle.
fn neighbourhood(bin: usize) [3]usize {
    return .{ (bin + HUE_BINS - 1) % HUE_BINS, bin, (bin + 1) % HUE_BINS };
}

fn neighbourhoodSum(bins: *const [HUE_BINS]HueBin, bin: usize) HueBin {
    var sum: HueBin = .{};
    for (neighbourhood(bin)) |index| {
        sum.weight += bins[index].weight;
        sum.sum_l += bins[index].sum_l;
        sum.sum_a += bins[index].sum_a;
        sum.sum_b += bins[index].sum_b;
    }
    return sum;
}

const testing = std.testing;

/// The test logos are 8×8.
const TEST_PIXEL_COUNT = 8 * 8;

/// A test logo, its pixels `first_count` of `first` and the rest `rest`.
fn testLogo(first: [4]u8, first_count: usize, rest: [4]u8) [TEST_PIXEL_COUNT * 4]u8 {
    var pixels: [TEST_PIXEL_COUNT * 4]u8 = undefined;
    for (0..TEST_PIXEL_COUNT) |pixel| @memcpy(pixels[pixel * 4 ..][0..4], if (pixel < first_count) &first else &rest);
    return pixels;
}

fn hueOf(lab: Oklab) f32 {
    return std.math.atan2(lab.b, lab.a) * 180 / std.math.pi;
}

fn distanceBetween(first: u32, second: u32) f32 {
    return color_mod.oklabDistance(color_mod.rgbToOklab(first), color_mod.rgbToOklab(second));
}

test "a yellow emblem on black has one hue, yellow" {
    const pixels = testLogo(.{ 255, 210, 0, 255 }, 24, .{ 0, 0, 0, 255 });
    const logo = logoHues(&pixels);
    try testing.expectEqual(1, logo.count);
    try testing.expectApproxEqAbs(1, logo.hues[0].share, 0.001);
    const hue = hueOf(logo.hues[0].lab);
    try testing.expect(hue > 70 and hue < 110);
}

test "the hue covering most of a logo comes before a smaller one" {
    const pixels = testLogo(.{ 40, 90, 230, 255 }, 40, .{ 220, 30, 30, 255 });
    const logo = logoHues(&pixels);
    try testing.expectEqual(2, logo.count);
    try testing.expect(logo.hues[0].lab.b < 0);
    try testing.expect(logo.hues[1].lab.a > 0 and logo.hues[1].lab.b > 0);
    try testing.expect(logo.hues[0].share > logo.hues[1].share);
}

test "a grey or see-through logo has no colour to pick" {
    const grey = testLogo(.{ 128, 128, 128, 255 }, 32, .{ 255, 255, 255, 255 });
    try testing.expectEqual(0, logoHues(&grey).count);
    const clear = testLogo(.{ 255, 0, 0, 0 }, TEST_PIXEL_COUNT, .{ 255, 0, 0, 0 });
    try testing.expectEqual(0, logoHues(&clear).count);
}

test "with no other alliance on the map, a logo's colour keeps its hue" {
    const pixels = testLogo(.{ 200, 30, 30, 255 }, TEST_PIXEL_COUNT, .{ 0, 0, 0, 255 });
    const logo = logoHues(&pixels);
    var picker: Picker = .init(&.{}, &.{});
    const picked = color_mod.rgbToOklab(picker.pick(logo.slice()));
    try testing.expectApproxEqAbs(hueOf(logo.hues[0].lab), hueOf(picked), 10);
}

test "alliances with the same logo, or none, get colours that can be told apart" {
    const pixels = testLogo(.{ 200, 30, 30, 255 }, TEST_PIXEL_COUNT, .{ 0, 0, 0, 255 });
    const logo = logoHues(&pixels);
    var picker: Picker = .init(&.{}, &.{});
    var picked: [12]u32 = undefined;
    for (&picked, 0..) |*shade, index| shade.* = picker.pick(if (index < 4) logo.slice() else &.{});
    for (picked, 0..) |shade, index| {
        for (picked[0..index]) |other| try testing.expect(distanceBetween(shade, other) > 0.06);
        for (MAP_GREYS) |grey| try testing.expect(distanceBetween(shade, grey) > 0.06);
    }
}

test "a new alliance keeps clear of the colours holders already have, a faction's included" {
    const pixels = testLogo(.{ 212, 51, 79, 255 }, TEST_PIXEL_COUNT, .{ 0, 0, 0, 255 });
    const logo = logoHues(&pixels);
    var alone: Picker = .init(&.{}, &.{});
    const wanted = alone.pick(logo.slice());
    var colors: LogoColors = .{};
    colors.put(99000001, wanted);
    var beside_alliance: Picker = .init(&.{99000001}, &colors);
    try testing.expect(distanceBetween(wanted, beside_alliance.pick(logo.slice())) > 0.06);
    // An alliance that holds nothing any more leaves its colour free.
    var beside_nobody: Picker = .init(&.{}, &colors);
    try testing.expectEqual(wanted, beside_nobody.pick(logo.slice()));
    // Blood Raider Covenant, in the logo's own red.
    var beside_faction: Picker = .init(&.{500012}, &.{});
    try testing.expect(distanceBetween(factionColor(500012).?, beside_faction.pick(logo.slice())) > 0.05);
}

test "factions have fixed colours, and alliances' IDs are never factions'" {
    try testing.expect(factionColor(500010) != null);
    try testing.expect(factionColor(500999) == null);
    try testing.expect(isFaction(500003));
    // Goonswarm Federation, and one of the older nine-digit alliance IDs.
    try testing.expect(!isFaction(1354830081));
    try testing.expect(!isFaction(498125261));
}

test "logo colours read back as written, a missing colour included" {
    var colors: LogoColors = .{};
    colors.put(1354830081, 0xFFE8C547);
    colors.put(99003581, NO_COLOR);
    const json_text = try colors.toJson(testing.allocator);
    defer testing.allocator.free(json_text);
    const read: LogoColors = .parse(testing.allocator, json_text);
    try testing.expectEqual(2, read.count);
    try testing.expectEqual(0xFFE8C547, read.get(1354830081));
    try testing.expectEqual(NO_COLOR, read.get(99003581));
    try testing.expectEqual(null, read.get(498125261));
}

test "a cache from another version, or that doesn't parse, is ignored" {
    try testing.expectEqual(0, LogoColors.parse(testing.allocator, "{\"version\":1,\"alliances\":[{\"id\":99,\"color\":\"0xFFFF0000\"}]}").count);
    try testing.expectEqual(0, LogoColors.parse(testing.allocator, "{not json").count);
    const read: LogoColors = .parse(testing.allocator, "{\"version\":2,\"alliances\":[{\"id\":99,\"color\":\"0xFF00FF00\"}]}");
    try testing.expectEqual(0xFF00FF00, read.get(99));
}

test "a full list takes no more until alliances no longer holding space are dropped" {
    var colors: LogoColors = .{};
    for (0..MAX_ALLIANCES) |index| colors.put(@intCast(index + 1), 0xFF123456);
    colors.put(MAX_ALLIANCES + 1, 0xFF654321);
    try testing.expectEqual(MAX_ALLIANCES, colors.count);
    try testing.expectEqual(null, colors.get(MAX_ALLIANCES + 1));
    colors.keepOnly(&.{ 3, 500001, MAX_ALLIANCES + 1 });
    try testing.expectEqual(1, colors.count);
    try testing.expectEqual(0xFF123456, colors.get(3));
    colors.put(MAX_ALLIANCES + 1, 0xFF654321);
    try testing.expectEqual(0xFF654321, colors.get(MAX_ALLIANCES + 1));
}

test "only alliances not yet looked at are missing" {
    var colors: LogoColors = .{};
    colors.put(99000001, 0xFF123456);
    colors.put(99000002, NO_COLOR);
    try testing.expectEqual(1, colors.missingCount(&.{ 500001, 99000001, 99000002, 99000003 }));
}

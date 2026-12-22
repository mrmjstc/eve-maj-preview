//! Parsers for the gamelog's combat, mining and bounty lines; no I/O.
const std = @import("std");
const log_strings = @import("../chatlog/log_strings.zig");
const log_template = @import("../chatlog/log_template.zig");

/// Room for one gamelog line's text once its HTML is stripped.
pub const MAX_STRIPPED_LENGTH = 512;

/// Separates a combat line's target, weapon and hit quality.
const DASH = " - ";

const THOUSANDS_SEPARATORS = [_][]const u8{ ",", ".", " ", "\u{00A0}", "\u{202F}" };
/// Starts an amount of damage taken.
const INCOMING_DAMAGE_COLOR = "<color=0xffcc0000>";
/// Starts an amount of damage dealt.
const OUTGOING_DAMAGE_COLOR = "<color=0xff00ffff>";
/// Only neuts and nosferatus used on you; energy you gain or take from others is 0xff7fffff.
const LOST_ENERGY_COLOR = "<color=0xffe57f7f>";
/// Starts the other side's name in a combat line.
const NAME_COLOR = "<color=0xffffffff>";
/// Starts the plain words around that name.
const FAINT_COLOR = "<color=0x77ffffff>";

const ENTITIES = [_]Entity{
    .{ .name = "&lt;", .char = '<' },
    .{ .name = "&gt;", .char = '>' },
    .{ .name = "&amp;", .char = '&' },
    .{ .name = "&quot;", .char = '"' },
    .{ .name = "&#39;", .char = '\'' },
    .{ .name = "&apos;", .char = '\'' },
};

const Entity = struct { name: []const u8, char: u8 };

/// A miss is a zero-amount hit: an incoming one for Taking Damage, an outgoing one for Stopped Shooting.
pub const CombatHit = struct {
    amount: u32,
    is_incoming: bool,
    /// Borrows from the line.
    weapon: []const u8,
};

/// What the colour of a combat line's amount says it is, which reads the same in every client language.
pub const AmountColor = enum { incoming_damage, outgoing_damage, lost_energy, other, none };

/// Holds the name by value, since parseMiningLine's buffer is stack-local.
pub const ParsedMiningEvent = struct {
    amount: u32,
    /// A critical success's extra, logged with a normal yield rather than by a laser of its own.
    is_critical: bool = false,
    name_buffer: [64]u8 = undefined,
    name_length: u8 = 0,

    pub fn name(self: *const ParsedMiningEvent) []const u8 {
        return self.name_buffer[0..self.name_length];
    }
};

/// `color` is the line's `amountColor`, read when its words aren't English.
pub fn parseCombatLine(stripped_line: []const u8, color: AmountColor) ?CombatHit {
    if (color == .lost_energy) return null;
    const combat_prefix = "(combat)";
    const combat_index = std.mem.find(u8, stripped_line, combat_prefix) orelse return null;
    const stripped = std.mem.trimStart(u8, stripped_line[combat_index + combat_prefix.len ..], " \t");

    // Remote repairs and capacitor transfers aren't damage.
    if (std.mem.find(u8, stripped, "boosts your") != null or
        std.mem.find(u8, stripped, "shields your") != null or
        std.mem.find(u8, stripped, "repairs your") != null or
        std.mem.find(u8, stripped, "transfers") != null)
    {
        return null;
    }

    if (std.mem.find(u8, stripped, " misses you completely")) |miss_index| {
        const weapon_dash = std.mem.findPos(u8, stripped, miss_index, DASH) orelse return .{ .amount = 0, .is_incoming = true, .weapon = "" };
        return .{ .amount = 0, .is_incoming = true, .weapon = std.mem.trim(u8, stripped[weapon_dash + DASH.len ..], " \t") };
    }

    if (std.mem.startsWith(u8, stripped, "Your ") and std.mem.find(u8, stripped, " misses ") != null and std.mem.find(u8, stripped, " completely") != null) {
        return .{ .amount = 0, .is_incoming = false, .weapon = trailingWeapon(stripped) };
    }

    const leading = parseLeadingAmount(stripped) orelse return localizedMiss(stripped);

    const rest = stripped[leading.end..];
    const is_incoming = if (std.mem.find(u8, rest, " from ") != null)
        true
    else if (std.mem.find(u8, rest, " to ") != null)
        false
    else switch (color) {
        .incoming_damage => true,
        .outgoing_damage => false,
        // Some languages start a miss with the weapon, whose name can start with a number ("720mm Howitzer Artillery II").
        .lost_energy, .other, .none => return localizedMiss(stripped),
    };

    // The weapon is the segment before the hit quality, found from the end since target names can contain " - " too.
    var weapon: []const u8 = "";
    if (std.mem.findLast(u8, rest, DASH)) |quality_dash| {
        const before_quality = rest[0..quality_dash];
        if (std.mem.findLast(u8, before_quality, DASH)) |weapon_dash| {
            weapon = std.mem.trim(u8, before_quality[weapon_dash + DASH.len ..], " \t");
        }
    }

    return .{ .amount = leading.amount, .is_incoming = is_incoming, .weapon = weapon };
}

/// Read from the unstripped line.
pub fn amountColor(line: []const u8) AmountColor {
    const combat_prefix = "(combat)";
    const combat_index = std.mem.find(u8, line, combat_prefix) orelse return .none;
    const payload = std.mem.trimStart(u8, line[combat_index + combat_prefix.len ..], " \t");
    if (std.mem.startsWith(u8, payload, INCOMING_DAMAGE_COLOR)) return .incoming_damage;
    if (std.mem.startsWith(u8, payload, OUTGOING_DAMAGE_COLOR)) return .outgoing_damage;
    if (std.mem.startsWith(u8, payload, LOST_ENERGY_COLOR)) return .lost_energy;
    if (std.mem.startsWith(u8, payload, "<color=")) return .other;
    return .none;
}

/// Who damage or lost energy came from, as the game words it, from the unstripped line; points into `out_buffer`.
pub fn attackerName(line: []const u8, out_buffer: []u8) ?[]const u8 {
    const name_start = (std.mem.find(u8, line, NAME_COLOR) orelse return null) + NAME_COLOR.len;
    const name_end = std.mem.findPos(u8, line, name_start, FAINT_COLOR) orelse return null;
    // The game puts a dash after a player who took energy, besides the one before the module.
    const name = std.mem.trim(u8, stripHtml(line[name_start..name_end], out_buffer), " -");
    return if (name.len == 0) null else name;
}

/// The player who dealt an incoming hit, from the unstripped line, or null for an NPC; points into `out_buffer`.
pub fn playerAttacker(line: []const u8, out_buffer: []u8) ?[]const u8 {
    const attacker = attackerName(line, out_buffer) orelse return null;
    // Only players have a "[TICKER](Ship)" after their name, though an NPC's name can start with a bracket.
    if (!std.mem.endsWith(u8, attacker, ")")) return null;
    const ticker_end = std.mem.findLast(u8, attacker, "](") orelse return null;
    const ticker_start = std.mem.findScalarLast(u8, attacker[0..ticker_end], '[') orelse return null;
    const name = std.mem.trim(u8, attacker[0..ticker_start], " ");
    return if (name.len == 0) null else name;
}

/// Empty entries are skipped, so stray commas don't match everything.
pub fn isWeaponExcluded(weapon: []const u8, excluded_csv: []const u8) bool {
    if (weapon.len == 0 or excluded_csv.len == 0) return false;
    var it = std.mem.splitScalar(u8, excluded_csv, ',');
    while (it.next()) |raw_entry| {
        const entry = std.mem.trim(u8, raw_entry, " \t");
        if (entry.len == 0) continue;
        if (std.ascii.findIgnoreCase(weapon, entry) != null) return true;
    }
    return false;
}

/// The first number, with thousands separators ("246,153 ISK", "246 153 ISK"), since some languages put words before it.
pub fn parseBountyLine(line: []const u8) ?f32 {
    const bounty_prefix = "(bounty)";
    const bounty_index = std.mem.find(u8, line, bounty_prefix) orelse return null;
    const payload = std.mem.trimStart(u8, line[bounty_index + bounty_prefix.len ..], " \t");

    var stripped_buffer: [MAX_STRIPPED_LENGTH]u8 = undefined;
    const stripped = stripHtml(payload, &stripped_buffer);

    // u64, as a single payout can pass u32's 4.3 billion.
    var amount: u64 = 0;
    var has_digit = false;
    var index: usize = 0;
    while (index < stripped.len) {
        const byte = stripped[index];
        if (std.ascii.isDigit(byte)) {
            amount = appendDigit(u64, amount, byte) orelse return null;
            has_digit = true;
            index += 1;
        } else if (has_digit) {
            const separator_length = thousandsSeparatorLength(stripped[index..]);
            if (separator_length == 0) break;
            index += separator_length;
        } else {
            index += 1;
        }
    }
    if (!has_digit or amount == 0) return null;
    return @floatFromInt(amount);
}

/// Null for residue lines, which the player doesn't gain.
pub fn parseMiningLine(line: []const u8) ?ParsedMiningEvent {
    const mining_prefix = "(mining)";
    const mining_index = std.mem.find(u8, line, mining_prefix) orelse return null;
    const payload = std.mem.trimStart(u8, line[mining_index + mining_prefix.len ..], " \t");

    var stripped_buffer: [MAX_STRIPPED_LENGTH]u8 = undefined;
    const stripped = stripHtml(payload, &stripped_buffer);

    if (std.mem.find(u8, stripped, "depleted from asteroid as residue") != null) return null;

    // "You mined" starts both normal and critical yields.
    const mined_keyword = "You mined";
    const mined_index = std.mem.find(u8, stripped, mined_keyword) orelse return localizedMiningEvent(stripped);
    var cursor = std.mem.trimStart(u8, stripped[mined_index + mined_keyword.len ..], " \t");

    // A critical yield says "an additional".
    const additional_keyword = "an additional ";
    const is_critical = std.mem.startsWith(u8, cursor, additional_keyword);
    if (is_critical) cursor = cursor[additional_keyword.len..];

    const leading = parseLeadingAmount(cursor) orelse return null;

    const units_of_keyword = "units of ";
    const rest = cursor[leading.end..];
    const units_index = std.mem.find(u8, rest, units_of_keyword) orelse return null;
    const name_start = rest[units_index + units_of_keyword.len ..];
    const name_end = std.mem.findScalar(u8, name_start, '.') orelse name_start.len;
    return miningEvent(leading.amount, is_critical, std.mem.trim(u8, name_start[0..name_end], " \t"));
}

/// Drops tags, decodes entities and turns a translated name into its English hint, in one pass; truncated to `out_buffer`'s length.
pub fn stripHtml(html: []const u8, out_buffer: []u8) []const u8 {
    var out_length: usize = 0;
    var is_in_tag = false;
    var index: usize = 0;
    while (index < html.len and out_length < out_buffer.len) : (index += 1) {
        const byte = html[index];
        switch (byte) {
            '<' => if (localizedHint(html[index..])) |localized| {
                const length = @min(localized.hint.len, out_buffer.len - out_length);
                @memcpy(out_buffer[out_length..][0..length], localized.hint[0..length]);
                out_length += length;
                index += localized.length - 1;
            } else {
                is_in_tag = true;
            },
            '>' => is_in_tag = false,
            else => if (!is_in_tag) {
                out_buffer[out_length] = byte;
                if (byte == '&') {
                    if (decodeEntity(html[index..])) |entity| {
                        out_buffer[out_length] = entity.char;
                        index += entity.length - 1;
                    }
                }
                out_length += 1;
            },
        }
    }
    return out_buffer[0..out_length];
}

/// A miss in another client language, either way.
fn localizedMiss(stripped: []const u8) ?CombatHit {
    // Outgoing first, as a target's name can make one read like a miss against you.
    if (log_template.matchAny(&log_strings.OUTGOING_MISSES, stripped)) |miss| {
        return .{ .amount = 0, .is_incoming = false, .weapon = miss.source orelse trailingWeapon(stripped) };
    }
    const miss = log_template.matchAny(&log_strings.COMBAT_MISSES, stripped) orelse return null;
    return .{ .amount = 0, .is_incoming = true, .weapon = miss.target orelse trailingWeapon(stripped) };
}

/// The weapon a miss line ends with, or empty.
fn trailingWeapon(stripped: []const u8) []const u8 {
    const dash = std.mem.findLast(u8, stripped, DASH) orelse return "";
    return std.mem.trim(u8, stripped[dash + DASH.len ..], " \t");
}

/// A mining line in another client language, whose ore is in English when the line marks its translation.
fn localizedMiningEvent(stripped: []const u8) ?ParsedMiningEvent {
    if (log_template.matchAny(&log_strings.MINING_RESIDUES, stripped) != null) return null;
    const is_critical, const captures = if (log_template.matchAny(&log_strings.MINING_CRITICALS, stripped)) |critical|
        .{ true, critical }
    else
        .{ false, log_template.matchAny(&log_strings.MINING_YIELDS, stripped) orelse return null };
    const amount = groupedAmount(captures.amount orelse return null) orelse return null;
    return miningEvent(amount, is_critical, captures.source orelse return null);
}

fn miningEvent(amount: u32, is_critical: bool, ore_name: []const u8) ?ParsedMiningEvent {
    if (ore_name.len == 0) return null;
    var result: ParsedMiningEvent = .{ .amount = amount, .is_critical = is_critical };
    if (ore_name.len > result.name_buffer.len) return null;
    @memcpy(result.name_buffer[0..ore_name.len], ore_name);
    result.name_length = @intCast(ore_name.len);
    return result;
}

/// The digits of an amount `log_template` matched, skipping its separators; null for zero or one too large for u32.
fn groupedAmount(text: []const u8) ?u32 {
    var amount: u32 = 0;
    for (text) |byte| {
        if (std.ascii.isDigit(byte)) amount = appendDigit(u32, amount, byte) orelse return null;
    }
    return if (amount == 0) null else amount;
}

/// The whole number after leading spaces and tabs, and where its digits end; null for none, zero or one too large for u32.
fn parseLeadingAmount(text: []const u8) ?struct { amount: u32, end: usize } {
    var amount: u32 = 0;
    var digits_end: usize = 0;
    for (text, 0..) |c, i| {
        if (std.ascii.isDigit(c)) {
            amount = appendDigit(u32, amount, c) orelse return null;
            digits_end = i + 1;
        } else if (digits_end != 0) {
            break;
        } else if (c != ' ' and c != '\t') {
            return null;
        }
    }
    if (digits_end == 0 or amount == 0) return null;
    return .{ .amount = amount, .end = digits_end };
}

/// Zero unless exactly three digits follow, so a decimal point or the next word isn't skipped.
fn thousandsSeparatorLength(text: []const u8) usize {
    for (THOUSANDS_SEPARATORS) |separator| {
        if (!std.mem.startsWith(u8, text, separator)) continue;
        const group = text[separator.len..];
        if (group.len < 3) return 0;
        for (group[0..3]) |byte| {
            if (!std.ascii.isDigit(byte)) return 0;
        }
        if (group.len > 3 and std.ascii.isDigit(group[3])) return 0;
        return separator.len;
    }
    return 0;
}

/// The hint of a localized name at the start of `text`, and how far its translation runs: to its `*` mark, or to the next tag.
fn localizedHint(text: []const u8) ?struct { hint: []const u8, length: usize } {
    if (!std.mem.startsWith(u8, text, log_template.HINT_OPEN)) return null;
    const hint_end = std.mem.findScalarPos(u8, text, log_template.HINT_OPEN.len, '"') orelse return null;
    const tag_end = std.mem.findScalarPos(u8, text, hint_end, '>') orelse return null;
    const translation_start = tag_end + 1;
    const translation_end = std.mem.findAnyPos(u8, text, translation_start, "*<") orelse text.len;
    const consumed = if (translation_end < text.len and text[translation_end] == '*') translation_end + 1 else translation_end;
    return .{ .hint = text[log_template.HINT_OPEN.len..hint_end], .length = consumed };
}

fn decodeEntity(text: []const u8) ?struct { char: u8, length: usize } {
    for (ENTITIES) |entity| {
        if (std.mem.startsWith(u8, text, entity.name)) return .{ .char = entity.char, .length = entity.name.len };
    }
    return null;
}

/// Null when another digit would overflow, so an absurdly long number is skipped rather than wrapping.
fn appendDigit(comptime T: type, amount: T, digit_char: u8) ?T {
    const shifted = std.math.mul(T, amount, 10) catch return null;
    return std.math.add(T, shifted, digit_char - '0') catch null;
}

const testing = std.testing;

/// Strips `line` and parses it as the interpreter does.
fn parsedCombat(line: []const u8, buffer: []u8) ?CombatHit {
    return parseCombatLine(stripHtml(line, buffer), amountColor(line));
}

test "parseCombatLine reads incoming and outgoing damage and the weapon" {
    const incoming = parseCombatLine("[ 2026.09.17 19:28:06 ] (combat) 484 from Gist Seraphim - Heavy Missile - Hits", .none).?;
    try testing.expectEqual(484, incoming.amount);
    try testing.expect(incoming.is_incoming);
    try testing.expectEqualStrings("Heavy Missile", incoming.weapon);

    const outgoing = parseCombatLine("[ 2026.09.17 19:28:07 ] (combat) 312 to Gist Seraphim - Hammerhead II - Smashes", .none).?;
    try testing.expectEqual(312, outgoing.amount);
    try testing.expect(!outgoing.is_incoming);
    try testing.expectEqualStrings("Hammerhead II", outgoing.weapon);
}

test "parseCombatLine counts a miss against you as incoming with no damage" {
    const miss = parseCombatLine("[ 2026.09.17 19:28:06 ] (combat) Gist Seraphim misses you completely - Heavy Missile", .none).?;
    try testing.expectEqual(0, miss.amount);
    try testing.expect(miss.is_incoming);
    try testing.expectEqualStrings("Heavy Missile", miss.weapon);

    const npc_miss = parseCombatLine("[ 2026.09.17 19:28:06 ] (combat) CONCORD Police Captain - CONCORD Police Captain misses you completely", .none).?;
    try testing.expect(npc_miss.is_incoming);
    try testing.expectEqualStrings("", npc_miss.weapon);
}

test "parseCombatLine counts your own miss as outgoing with no damage, even on a target whose name starts with you" {
    const grouped = parseCombatLine("[ 2026.09.17 19:28:06 ] (combat) Your group of 650mm Artillery Cannon II misses youngling completely - 650mm Artillery Cannon II", .none).?;
    try testing.expectEqual(0, grouped.amount);
    try testing.expect(!grouped.is_incoming);
    try testing.expectEqualStrings("650mm Artillery Cannon II", grouped.weapon);

    const drone = parseCombatLine("[ 2026.09.17 19:28:06 ] (combat) Your Berserker II misses Gist Seraphim completely - Berserker II", .none).?;
    try testing.expect(!drone.is_incoming);
}

test "parseCombatLine ignores repairs, transfers and malformed lines" {
    try testing.expect(parseCombatLine("[ 2026.09.17 19:28:06 ] (combat) 350 energy transfers to Some Pilot - Large Remote Capacitor Transmitter", .none) == null);
    try testing.expect(parseCombatLine("[ 2026.09.17 19:28:06 ] (combat) 200 remote armor repairs your ship - Some Pilot", .none) == null);
    try testing.expect(parseCombatLine("[ 2026.09.17 19:28:06 ] (combat) 100 hit points of something", .none) == null);
    try testing.expect(parseCombatLine("[ 2026.09.17 19:28:06 ] (combat) 0 from Gist Seraphim - Heavy Missile - Hits", .none) == null);
    try testing.expect(parseCombatLine("[ 2026.09.17 19:28:06 ] (notify) 484 from Gist Seraphim - Heavy Missile - Hits", .none) == null);
}

test "parseCombatLine skips an amount too large for u32 instead of wrapping" {
    try testing.expect(parseCombatLine("[ 2026.09.17 19:28:06 ] (combat) 99999999999 from Gist Seraphim - Heavy Missile - Hits", .none) == null);
}

test "parseBountyLine reads comma-separated ISK, including payouts past u32" {
    try testing.expectEqual(120272, parseBountyLine("[ 2026.09.17 19:28:07 ] (bounty) <b>120,272 ISK</b> added to next bounty payout").?);
    try testing.expectEqual(5_000_000_000, parseBountyLine("[ 2026.09.17 19:28:07 ] (bounty) <b>5,000,000,000 ISK</b> added to next bounty payout").?);
    try testing.expect(parseBountyLine("[ 2026.09.17 19:28:07 ] (bounty) <b>0 ISK</b> added to next bounty payout") == null);
    try testing.expect(parseBountyLine("[ 2026.09.17 19:28:07 ] (bounty) Bounty payout pending") == null);
}

test "parseBountyLine reads space, no-break and narrow no-break space separators" {
    try testing.expectEqual(258_300, parseBountyLine("[ 2026.10.05 16:00:00 ] (bounty) <b>258 300 ISK</b> added to next bounty payout").?);
    try testing.expectEqual(3_000_000, parseBountyLine("[ 2026.10.05 16:00:00 ] (bounty) <b>3\u{00A0}000\u{00A0}000 ISK</b> added to next bounty payout").?);
    try testing.expectEqual(1_200_000, parseBountyLine("[ 2026.10.05 16:00:00 ] (bounty) <b>1\u{202F}200\u{202F}000 ISK</b> added to next bounty payout").?);
    try testing.expectEqual(1_000, parseBountyLine("[ 2026.10.05 16:00:00 ] (bounty) <b> 1,000 ISK</b> added to next bounty payout").?);
}

test "parseMiningLine reads normal and critical yields but not residue" {
    const normal = parseMiningLine("[ 2026.08.09 23:45:29 ] (mining) <color=0x77ffffff>You mined <b>1</b> units of Dark Glitter").?;
    try testing.expectEqual(1, normal.amount);
    try testing.expectEqualStrings("Dark Glitter", normal.name());
    try testing.expect(!normal.is_critical);

    const critical = parseMiningLine("[ 2026.08.09 23:45:30 ] (mining) You mined an additional <b>52</b> units of Veldspar.").?;
    try testing.expectEqual(52, critical.amount);
    try testing.expectEqualStrings("Veldspar", critical.name());
    try testing.expect(critical.is_critical);

    try testing.expect(parseMiningLine("[ 2026.08.09 23:45:31 ] (mining) 12 units of Veldspar depleted from asteroid as residue") == null);
    try testing.expect(parseMiningLine("[ 2026.08.09 23:45:31 ] (mining) You mined <b>5</b> units of ") == null);
}

test "stripHtml decodes an alliance ticker's entities without taking it for a tag" {
    var buffer: [128]u8 = undefined;
    try testing.expectEqualStrings("Skiff <IR-W>[B0RT] Killer Madullier ", stripHtml("<b>Skiff &lt;IR-W&gt;[B0RT] Killer Madullier </b>", &buffer));
    try testing.expectEqualStrings("A & B \"q\" 'x' &unknown; &", stripHtml("A &amp; B &quot;q&quot; &#39;x&#39; &unknown; &", &buffer));
}

test "stripHtml drops tags and truncates to the buffer" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("You mined 1 units", stripHtml("<color=0x77ffffff>You mined <b>1</b> units", &buffer));
    var small: [3]u8 = undefined;
    try testing.expectEqualStrings("abc", stripHtml("<b>abcdef</b>", &small));
}

test "isWeaponExcluded matches case-insensitive substrings and skips blank entries" {
    try testing.expect(isWeaponExcluded("Hammerhead II", "drone, hammerhead"));
    try testing.expect(isWeaponExcluded("Heavy Missile", " , missile "));
    try testing.expect(!isWeaponExcluded("Heavy Missile", ",,"));
    try testing.expect(!isWeaponExcluded("", "missile"));
    try testing.expect(!isWeaponExcluded("Heavy Missile", "Heavy Missile Launcher"));
}

test "parseCombatLine reads another language's damage by its colour and the weapon's English name" {
    var buffer: [MAX_STRIPPED_LENGTH]u8 = undefined;
    const outgoing = parsedCombat("[ 2026.07.13 02:06:45 ] (combat) <color=0xff00ffff><b>2</b> <color=0x77ffffff><font size=10>对</font> <b><color=0xffffffff>示例角色B[示例军团](<localized hint=\"Devoter\">奉献级*)</b><font size=10><color=0x77ffffff> - <localized hint=\"Civilian Gatling Railgun\">民用加特林磁轨炮*</localized> - 命中", &buffer).?;
    try testing.expectEqual(2, outgoing.amount);
    try testing.expect(!outgoing.is_incoming);
    try testing.expectEqualStrings("Civilian Gatling Railgun", outgoing.weapon);

    const incoming = parsedCombat("[ 2026.07.13 02:06:46 ] (combat) <color=0xffcc0000><b>484</b> <color=0x77ffffff><font size=10>von</font> <b><color=0xffffffff>Gist Seraphim</b><font size=10><color=0x77ffffff> - <localized hint=\"Heavy Missile\">Schwerer Lenkflugkörper*</localized> - Treffer", &buffer).?;
    try testing.expectEqual(484, incoming.amount);
    try testing.expect(incoming.is_incoming);
    try testing.expectEqualStrings("Heavy Missile", incoming.weapon);
}

test "playerAttacker names a player by the ticker and ship after the name, in any language" {
    const cases = [_]struct { line: []const u8, name: ?[]const u8 }{
        .{ .line = "[ 2026.09.17 19:28:06 ] (combat) <color=0xffcc0000><b>484</b> <color=0x77ffffff><font size=10>from</font> <b><color=0xffffffff>Some Pilot[TICKR](Rifter)</b><font size=10><color=0x77ffffff> - 200mm AutoCannon II - Hits", .name = "Some Pilot" },
        .{ .line = "[ 2026.09.17 19:28:06 ] (combat) <color=0xffcc0000><b>484</b> <color=0x77ffffff><font size=10>from</font> <b><color=0xffffffff>Some Pilot[.T.K.](Rifter)</b><font size=10><color=0x77ffffff> - 200mm AutoCannon II - Hits", .name = "Some Pilot" },
        .{ .line = "[ 2026.07.13 02:06:45 ] (combat) <color=0xffcc0000><b>2</b> <color=0x77ffffff><font size=10>来自</font> <b><color=0xffffffff>示例角色B[示例军团](<localized hint=\"Devoter\">奉献级*)</b><font size=10><color=0x77ffffff> - <localized hint=\"Civilian Gatling Railgun\">民用加特林磁轨炮*</localized> - 命中", .name = "示例角色B" },
        .{ .line = "[ 2026.09.17 19:28:06 ] (combat) <color=0xffcc0000><b>484</b> <color=0x77ffffff><font size=10>from</font> <b><color=0xffffffff>Gist Seraphim</b><font size=10><color=0x77ffffff> - Penetrates", .name = null },
        .{ .line = "[ 2026.09.17 19:28:06 ] (combat) <color=0xffcc0000><b>484</b> <color=0x77ffffff><font size=10>from</font> <b><color=0xffffffff>[AIR] Some Rat</b><font size=10><color=0x77ffffff> - Heavy Missile - Hits", .name = null },
        .{ .line = "[ 2026.09.17 19:28:06 ] (combat) Some Pilot misses you completely - 200mm AutoCannon II", .name = null },
    };
    for (cases) |case| {
        var buffer: [MAX_STRIPPED_LENGTH]u8 = undefined;
        const name = playerAttacker(case.line, &buffer);
        if (case.name) |expected| {
            try testing.expectEqualStrings(expected, name orelse return error.TestExpectedPlayer);
        } else {
            try testing.expectEqual(null, name);
        }
    }
}

test "energy taken from you names who took it and isn't damage, and energy you gain isn't lost" {
    const losses = [_]struct { line: []const u8, attacker: []const u8 }{
        .{ .line = "[ 2026.09.17 19:28:06 ] (combat) <color=0xffe57f7f><b>120 GJ</b><color=0x77ffffff><font size=10> energy neutralized </font><b><color=0xffffffff>Some Rat</b><color=0x77ffffff><font size=10> - Infesting Corruptor</font>", .attacker = "Some Rat" },
        .{ .line = "[ 2026.09.17 19:28:06 ] (combat) <color=0xffe57f7f><b>120 GJ</b><color=0x77ffffff><font size=10> energy neutralized </font><b><color=0xffffffff><font size=12><color=0xFFFFB300> <u><b>Rifter</b></u></color></font><font size=12><color=0xFFFFFF66> [<b>ALLY</b>]</color></font> [<b>.T.K.</b>] [Some Pilot]<color=0xFFFFFFFF><b> -</b><color=0x77ffffff><font size=10> - Small Energy Neutralizer II</font>", .attacker = "Rifter [ALLY] [.T.K.] [Some Pilot]" },
        .{ .line = "[ 2026.09.17 19:28:06 ] (combat) <color=0xffe57f7f><b>-0 GJ</b><color=0x77ffffff><font size=10> energy drained to </font><b><color=0xffffffff><font size=12><color=0xFFFFB300> <u><b>Rifter</b></u></color></font> [<b>TICKR</b>] [Some Pilot]<color=0xFFFFFFFF><b> -</b><color=0x77ffffff><font size=10> - Small Energy Nosferatu II</font>", .attacker = "Rifter [TICKR] [Some Pilot]" },
        .{ .line = "[ 2026.09.17 19:28:06 ] (combat) <color=0xffe57f7f><b>120 ГДж</b><color=0x77ffffff><font size=10> энергии нейтрализовано </font><b><color=0xffffffff>Some Rat</b><color=0x77ffffff><font size=10> - Infesting Corruptor</font>", .attacker = "Some Rat" },
    };
    var buffer: [MAX_STRIPPED_LENGTH]u8 = undefined;
    for (losses) |loss| {
        try testing.expectEqual(AmountColor.lost_energy, amountColor(loss.line));
        try testing.expectEqual(null, parsedCombat(loss.line, &buffer));
        try testing.expectEqualStrings(loss.attacker, attackerName(loss.line, &buffer) orelse return error.TestExpectedAttacker);
    }
    const gained = "[ 2026.09.17 19:28:06 ] (combat) <color=0xff7fffff><b>+12 GJ</b><color=0x77ffffff><font size=10> energy drained from </font><b><color=0xffffffff>Some Rat</b><color=0x77ffffff><font size=10> - Small Energy Nosferatu II</font>";
    try testing.expectEqual(AmountColor.other, amountColor(gained));
    try testing.expectEqual(null, parsedCombat(gained, &buffer));
}

test "parseCombatLine skips another language's repairs by their colour" {
    var buffer: [MAX_STRIPPED_LENGTH]u8 = undefined;
    try testing.expect(parsedCombat("[ 2026.07.13 02:06:45 ] (combat) <color=0xffccff66><b>350</b><color=0x77ffffff><font size=10> Panzerung ferngesteuert repariert von </font><b><color=0xffffffff>Some Pilot</b> - Large Remote Armor Repairer II", &buffer) == null);
    try testing.expectEqual(AmountColor.none, amountColor("[ 2026.07.13 02:06:45 ] (combat) 484 from Gist Seraphim - Heavy Missile - Hits"));
}

test "parseCombatLine reads a miss in another language" {
    const miss = parseCombatLine("[ 2026.09.17 19:28:06 ] (combat) Gist Seraphim verfehlt Sie völlig - Heavy Missile", .other).?;
    try testing.expectEqual(0, miss.amount);
    try testing.expect(miss.is_incoming);
    try testing.expectEqualStrings("Heavy Missile", miss.weapon);

    const named = parseCombatLine("[ 2026.09.17 19:28:06 ] (combat) Gist Seraphim的Heavy Missile完全没有击中你", .other).?;
    try testing.expectEqualStrings("Heavy Missile", named.weapon);
}

test "parseCombatLine reads your own miss in every other client language" {
    const misses = [_][]const u8{
        "Ihre 720mm Howitzer Artillery II-Gruppe hat Gist Seraphim völlig verfehlt",
        "Ihr 720mm Howitzer Artillery II hat Gist Seraphim völlig verfehlt",
        "Tu 720mm Howitzer Artillery II no acierta en Gist Seraphim por mucho.",
        "Votre groupe de 720mm Howitzer Artillery II a complètement manqué Gist Seraphim",
        "あなたの720mm Howitzer Artillery IIの攻撃はGist Seraphimを完全に外した",
        "720mm Howitzer Artillery II이(가) Gist Seraphim을(를) 완전히 빗나감",
        "720mm Howitzer Artillery II 그룹이 Gist Seraphim을(를) 완전히 빗나감",
        "Ваше орудие 720mm Howitzer Artillery II промахнулось мимо Gist Seraphim",
        "你的720mm Howitzer Artillery II完全没有打中你好",
        "你的一组720mm Howitzer Artillery II完全没有打中Gist Seraphim",
    };
    for (misses) |text| {
        var line_buffer: [256]u8 = undefined;
        const line = try std.mem.print(&line_buffer, "[ 2026.09.17 19:28:06 ] (combat) {s}", .{text});
        const miss = parseCombatLine(line, .none) orelse return error.TestExpectedMiss;
        try testing.expectEqual(0, miss.amount);
        try testing.expect(!miss.is_incoming);
        try testing.expectEqualStrings("720mm Howitzer Artillery II", miss.weapon);
    }
}

test "parseCombatLine reads a miss against you that starts with a weapon's number" {
    const miss = parseCombatLine("[ 2026.09.17 19:28:06 ] (combat) 720mm Howitzer Artillery II von Some Pilot hat Sie völlig verfehlt", .none).?;
    try testing.expectEqual(0, miss.amount);
    try testing.expect(miss.is_incoming);
    try testing.expectEqualStrings("720mm Howitzer Artillery II", miss.weapon);
}

test "parseBountyLine reads ISK after words and with full-stop separators" {
    try testing.expectEqual(1_000_000, parseBountyLine("[ 2026.09.17 19:28:07 ] (bounty) Se ha añadido <b>1.000.000 ISK</b> a la siguiente recompensa.").?);
    try testing.expectEqual(246_153, parseBountyLine("[ 2026.09.17 19:28:07 ] (bounty) <b>246.153 ISK</b> zur nächsten Kopfgeldzahlung hinzugefügt").?);
    try testing.expectEqual(1_000, parseBountyLine("[ 2026.09.17 19:28:07 ] (bounty) 현상금 <b>1,000 ISK</b> 지급").?);
    try testing.expectEqual(153, parseBountyLine("[ 2026.09.17 19:28:07 ] (bounty) <b>153.50 ISK</b> added to next bounty payout").?);
}

test "parseMiningLine reads another language's yields with the ore in English" {
    const chinese = parseMiningLine("[ 2026.08.09 23:45:29 ] (mining) <color=0x77ffffff>你挖掘到<font size=12><color=0xffffffff>52<color=0x77ffffff><font size=10>单位的<color=0xffffffff><font size=12><localized hint=\"Veldspar\">凡晶石*</localized>").?;
    try testing.expectEqual(52, chinese.amount);
    try testing.expectEqualStrings("Veldspar", chinese.name());
    try testing.expect(!chinese.is_critical);

    const korean = parseMiningLine("[ 2026.08.09 23:45:29 ] (mining) <localized hint=\"Dark Glitter\">다크 글리터*</localized> 1,052유닛 채굴").?;
    try testing.expectEqual(1052, korean.amount);
    try testing.expectEqualStrings("Dark Glitter", korean.name());

    const critical = parseMiningLine("[ 2026.08.09 23:45:30 ] (mining) Kritischer Bergbauerfolg! Sie haben zusätzliche <b>12</b> Einheiten von <localized hint=\"Veldspar\">Veldspar*</localized> abgebaut").?;
    try testing.expectEqual(12, critical.amount);
    try testing.expect(critical.is_critical);

    try testing.expect(parseMiningLine("[ 2026.08.09 23:45:31 ] (mining) 额外<b>3</b>单位从小行星耗竭，成为残渣") == null);
}

test "stripHtml turns a translated name into its English hint" {
    var buffer: [128]u8 = undefined;
    try testing.expectEqualStrings("of Veldspar.", stripHtml("of <localized hint=\"Veldspar\">凡晶石*</localized>.", &buffer));
    try testing.expectEqualStrings("Devoter) x", stripHtml("<localized hint=\"Devoter\">奉献级*)</b> x", &buffer));
    try testing.expectEqualStrings("Jita", stripHtml("<localized hint=\"Jita\">吉他</localized>", &buffer));
    try testing.expectEqualStrings("Ve", stripHtml("<localized hint=\"Veldspar\">凡晶石*", buffer[0..2]));
}

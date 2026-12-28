//! Reads docs/CHANGELOG.md's sections, and picks the ones a version brings since the one last seen; no I/O.
const std = @import("std");
const release = @import("release.zig");

const HEADING = "## [";
/// The section build-release.ps1 renames to the version at release time; dev builds ship with it.
const UNRELEASED = "Unreleased";

/// A `## [name] - date` heading and what follows it, up to the next.
pub const Section = struct {
    /// A version, or "Unreleased"; borrows from the changelog.
    name: []const u8,
    /// Borrows from the changelog; empty when the heading has none.
    date: []const u8,
    /// Its ### headings and bullets; borrows from the changelog.
    body: []const u8,

    pub fn isUnreleased(self: Section) bool {
        return std.mem.eql(u8, self.name, UNRELEASED);
    }
};

/// What the version that last showed What's New had shown.
pub const Seen = struct {
    /// Null when it didn't record one.
    version: ?std.SemanticVersion = null,
    /// Fingerprints of its Unreleased lines; borrowed.
    lines: []const u32 = &.{},

    /// Whether a dev build's new Unreleased lines can be told apart: from the recorded lines, or because a release was seen last, which has none.
    fn knowsUnreleased(self: Seen) bool {
        const version = self.version orelse return false;
        return self.lines.len > 0 or version.pre == null;
    }
};

/// Newest first, as the changelog lists them.
pub const Sections = struct {
    /// Borrows from the changelog.
    rest: []const u8,

    pub fn init(changelog: []const u8) Sections {
        return .{ .rest = changelog };
    }

    pub fn next(self: *Sections) ?Section {
        while (true) {
            const start = headingStart(self.rest, 0) orelse {
                self.rest = "";
                return null;
            };
            const heading_end = std.mem.findScalarPos(u8, self.rest, start, '\n') orelse self.rest.len;
            const heading = std.mem.trim(u8, self.rest[start + HEADING.len .. heading_end], " \t\r");
            const end = headingStart(self.rest, heading_end) orelse self.rest.len;
            const body = self.rest[heading_end..end];
            self.rest = self.rest[end..];
            const close = std.mem.findScalar(u8, heading, ']') orelse continue;
            return .{
                .name = heading[0..close],
                .date = std.mem.trim(u8, heading[close + 1 ..], " -\t"),
                .body = std.mem.trim(u8, body, " \t\r\n"),
            };
        }
    }
};

/// With nothing seen, only a release's own section is new; a heading that's neither a version nor Unreleased never is.
pub fn isNew(section: Section, current: std.SemanticVersion, seen: Seen) bool {
    if (seen.version) |version| {
        if (release.orderVersions(version, current) != .lt) return false;
    }
    // A dev build's changes sit under Unreleased; a release's were promoted into its own section.
    if (section.isUnreleased()) return current.pre != null and seen.knowsUnreleased();
    const version = release.parseTagVersion(section.name) catch return false;
    if (release.orderVersions(version, current) == .gt) return false;
    const seen_version = seen.version orelse return version.order(current) == .eq;
    return release.orderVersions(version, seen_version) == .gt;
}

/// `body` less `seen_lines` and any heading left with nothing under it, in `arena`; empty when nothing's left.
pub fn unseenBody(arena: std.mem.Allocator, body: []const u8, seen_lines: []const u32) ![]const u8 {
    var unseen: std.ArrayList(u8) = .empty;
    var heading: ?[]const u8 = null;
    var lines = std.mem.splitScalar(u8, body, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0) continue;
        if (line[0] == '#') {
            heading = line;
            continue;
        }
        if (std.mem.findScalar(u32, seen_lines, fingerprint(line)) != null) continue;
        if (heading) |pending| try appendLine(arena, &unseen, pending);
        heading = null;
        try appendLine(arena, &unseen, line);
    }
    return unseen.items;
}

/// Seen.lines for a build made from `changelog`, in `arena`; empty when it has no Unreleased section.
pub fn unreleasedFingerprints(arena: std.mem.Allocator, changelog: []const u8) ![]const u32 {
    var sections: Sections = .init(changelog);
    const unreleased = while (sections.next()) |section| {
        if (section.isUnreleased()) break section;
    } else return &.{};
    var fingerprints: std.ArrayList(u32) = .empty;
    var lines = std.mem.splitScalar(u8, unreleased.body, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        try fingerprints.append(arena, fingerprint(line));
    }
    return fingerprints.items;
}

/// A reworded line counts as a new one.
fn fingerprint(line: []const u8) u32 {
    return std.hash.Crc32.hash(line);
}

fn appendLine(arena: std.mem.Allocator, text: *std.ArrayList(u8), line: []const u8) !void {
    if (text.items.len > 0) try text.append(arena, '\n');
    try text.appendSlice(arena, line);
}

/// Where the first `## [` line at or after `from` begins; `from` must be a line's start or end.
fn headingStart(text: []const u8, from: usize) ?usize {
    var position = from;
    while (position < text.len) {
        const line_end = std.mem.findScalarPos(u8, text, position, '\n') orelse text.len;
        if (std.mem.startsWith(u8, text[position..line_end], HEADING)) return position;
        position = line_end + 1;
    }
    return null;
}

const testing = std.testing;

const TEST_CHANGELOG =
    \\# Changelog
    \\
    \\## [Unreleased]
    \\
    \\### Added
    \\- Auto-Update
    \\
    \\## [1.0.10] - 2026-11-02
    \\
    \\### Fixed
    \\- A crash
    \\
    \\## [1.0.9] - 2026-10-29
    \\
    \\### Changed
    \\- Redesign
    \\
;

/// `seen_lines`: the Unreleased fingerprints the last seen version recorded.
fn expectNew(expected: []const u8, current: []const u8, last_seen: ?[]const u8, seen_lines: []const u32) !void {
    const seen: Seen = .{
        .version = if (last_seen) |text| try release.parseTagVersion(text) else null,
        .lines = seen_lines,
    };
    var names: std.Io.Writer.Allocating = .init(testing.allocator);
    defer names.deinit();
    var sections: Sections = .init(TEST_CHANGELOG);
    while (sections.next()) |section| {
        if (isNew(section, try release.parseTagVersion(current), seen)) try names.writer.print("{s};", .{section.name});
    }
    try testing.expectEqualStrings(expected, names.written());
}

test "Sections reads each heading's name, date and body" {
    var sections: Sections = .init(TEST_CHANGELOG);
    const unreleased = sections.next().?;
    try testing.expectEqualStrings("Unreleased", unreleased.name);
    try testing.expectEqualStrings("", unreleased.date);
    try testing.expectEqualStrings("### Added\n- Auto-Update", unreleased.body);
    const latest = sections.next().?;
    try testing.expectEqualStrings("1.0.10", latest.name);
    try testing.expectEqualStrings("2026-11-02", latest.date);
    try testing.expectEqualStrings("### Fixed\n- A crash", latest.body);
    try testing.expectEqualStrings("1.0.9", sections.next().?.name);
    try testing.expectEqual(null, sections.next());
}

test "a release skipped past shows with the one installed" {
    try expectNew("1.0.10;1.0.9;", "1.0.10", "1.0.7", &.{});
}

test "a dev build shows Unreleased, not the release it's numbered from" {
    try expectNew("Unreleased;", "1.0.10-dev.2", "1.0.10", &.{});
    try expectNew("Unreleased;", "1.0.10-dev.2", "1.0.10-dev.1", &.{fingerprint("- Auto-Update")});
}

test "a dev build after one that recorded no Unreleased lines can't tell what's new, so shows nothing" {
    try expectNew("", "1.0.10-dev.2", "1.0.10-dev.1", &.{});
    try expectNew("", "1.0.10-dev.1", null, &.{});
}

test "a release after the dev builds before it shows its own section, not Unreleased" {
    try expectNew("1.0.10;", "1.0.10", "1.0.9-dev.3", &.{});
}

test "with nothing seen before, only a release's own section shows" {
    try expectNew("1.0.10;", "1.0.10", null, &.{});
}

test "the version already seen, or a newer one, shows nothing" {
    try expectNew("", "1.0.10", "1.0.10", &.{});
    try expectNew("", "1.0.9", "1.0.10", &.{});
}

test "unseenBody drops seen lines and a heading left empty" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const body = "### Added\n- Old\n- New\n\n### Fixed\n- Old fix";
    const seen = [_]u32{ fingerprint("- Old"), fingerprint("- Old fix") };
    try testing.expectEqualStrings("### Added\n- New", try unseenBody(arena.allocator(), body, &seen));
    try testing.expectEqualStrings("", try unseenBody(arena.allocator(), "### Fixed\n- Old fix", &seen));
}

test "unreleasedFingerprints takes Unreleased's lines, not its headings" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualSlices(u32, &.{fingerprint("- Auto-Update")}, try unreleasedFingerprints(arena.allocator(), TEST_CHANGELOG));
    try testing.expectEqualSlices(u32, &.{}, try unreleasedFingerprints(arena.allocator(), "## [1.0.9] - 2026-10-29\n\n- Redesign"));
}

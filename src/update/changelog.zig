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

/// With no `last_seen`, only current's own section is new; a heading that isn't a version never is.
pub fn isNew(section: Section, current: std.SemanticVersion, last_seen: ?std.SemanticVersion) bool {
    if (last_seen) |seen| {
        if (release.orderVersions(seen, current) != .lt) return false;
    }
    // A dev build's changes sit under Unreleased; a release's were promoted into its own section.
    if (section.isUnreleased()) return current.pre != null;
    const version = release.parseTagVersion(section.name) catch return false;
    if (release.orderVersions(version, current) == .gt) return false;
    const seen = last_seen orelse return version.order(current) == .eq;
    return release.orderVersions(version, seen) == .gt;
}

/// Where the first `## [` line at or after `from`, a line's start, begins.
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

fn newNames(current: []const u8, last_seen: ?[]const u8) ![]const u8 {
    const current_version = try release.parseTagVersion(current);
    const seen_version = if (last_seen) |seen| try release.parseTagVersion(seen) else null;
    var names: std.Io.Writer.Allocating = .init(testing.allocator);
    errdefer names.deinit();
    var sections: Sections = .init(TEST_CHANGELOG);
    while (sections.next()) |section| {
        if (isNew(section, current_version, seen_version)) try names.writer.print("{s};", .{section.name});
    }
    return names.toOwnedSlice();
}

fn expectNew(expected: []const u8, current: []const u8, last_seen: ?[]const u8) !void {
    const names = try newNames(current, last_seen);
    defer testing.allocator.free(names);
    try testing.expectEqualStrings(expected, names);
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
    try testing.expectEqual(@as(?Section, null), sections.next());
}

test "a release skipped past shows with the one installed" {
    try expectNew("1.0.10;1.0.9;", "1.0.10", "1.0.7");
}

test "a dev build shows Unreleased, not the release it's numbered from" {
    try expectNew("Unreleased;", "1.0.10-dev.2", "1.0.10");
    try expectNew("Unreleased;", "1.0.10-dev.2", "1.0.10-dev.1");
}

test "a release after the dev builds before it shows its own section, not Unreleased" {
    try expectNew("1.0.10;", "1.0.10", "1.0.9-dev.3");
}

test "with nothing seen before, only the running version's section shows" {
    try expectNew("1.0.10;", "1.0.10", null);
    try expectNew("Unreleased;", "1.0.10-dev.1", null);
}

test "the version already seen, or a newer one, shows nothing" {
    try expectNew("", "1.0.10", "1.0.10");
    try expectNew("", "1.0.9", "1.0.10");
}

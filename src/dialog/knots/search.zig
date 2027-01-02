//! The settings search: an index of each page's section text, built by drawing every page once out of sight, and which sections match; main thread only.
const std = @import("std");
const tab = @import("tab.zig");
const utf8 = @import("../../util/utf8.zig");
const log = @import("../../log.zig");

const Page = tab.Page;
const slog = log.Scoped("dialog_knots");

/// A longer query matches by its start.
const QUERY_MATCH_MAX = 256;

/// One section's searchable text: its heading, hint, labels and hints, lowercased.
const Entry = struct {
    page: Page,
    id: u64,
    /// The widgets.openColumns column it's in, or 0.
    column: u64,
    /// Owned; freed in clearIndex.
    text: std.ArrayList(u8) = .empty,
};

pub const Direction = enum { forward, backward };

/// A matching section and the page it's on.
pub const Match = struct { page: Page, id: u64 };

pub const Search = struct {
    allocator: std.mem.Allocator,
    /// The search box's text; owned, freed in deinit.
    query_text: std.ArrayList(u8) = .empty,
    /// Owned; freed in clearIndex.
    entries: std.ArrayList(Entry) = .empty,
    is_indexed: bool = false,
    /// The page being drawn for the index, while it's being built.
    capture_page: ?Page = null,
    /// The widgets.openColumns column being drawn for the index, or 0 outside one.
    capture_column: u64 = 0,
    /// The entry captureText adds to.
    capture_index: usize = 0,

    pub fn init(allocator: std.mem.Allocator) Search {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Search) void {
        self.clearIndex();
        self.query_text.deinit(self.allocator);
    }

    /// The trimmed query, empty while there's no search.
    pub fn query(self: *const Search) []const u8 {
        return std.mem.trim(u8, self.query_text.items, " ");
    }

    pub fn isActive(self: *const Search) bool {
        return self.query().len > 0;
    }

    /// Each search starts from a fresh index, so names and sections added since show up.
    pub fn beginFrame(self: *Search) void {
        if (!self.isActive() and self.is_indexed) self.clearIndex();
    }

    pub fn needsIndex(self: *const Search) bool {
        return self.isActive() and !self.is_indexed;
    }

    /// Every page is being drawn for the index, so a page showing one of several parts draws them all.
    pub fn isCapturing(self: *const Search) bool {
        return self.capture_page != null;
    }

    pub fn beginCapture(self: *Search, page: Page) void {
        self.capture_page = page;
        self.capture_column = 0;
    }

    /// Sections captured next are in column `id`.
    pub fn captureColumn(self: *Search, id: u64) void {
        self.capture_column = id;
    }

    pub fn endIndex(self: *Search) void {
        self.capture_page = null;
        self.is_indexed = true;
    }

    /// From widgets.captureSection while the index is built: what's captured next belongs to this section.
    pub fn captureSection(self: *Search, id: u64) void {
        const page = self.capture_page orelse return;
        self.entries.append(self.allocator, .{ .page = page, .id = id, .column = self.capture_column }) catch |err| {
            slog.warn("Failed to index a section for search: {}", .{err});
            return;
        };
        self.capture_index = self.entries.items.len - 1;
    }

    /// What's captured next belongs to section `id` of this page again, rather than the one captured last.
    pub fn resumeSection(self: *Search, id: u64) void {
        const page = self.capture_page orelse return;
        for (self.entries.items, 0..) |*entry, index| {
            if (entry.page == page and entry.id == id) self.capture_index = index;
        }
    }

    /// Adds to the section captureSection or resumeSection named last; does nothing unless the index is being built.
    pub fn captureText(self: *Search, text: []const u8) void {
        if (self.capture_page == null or self.entries.items.len == 0) return;
        const entry = &self.entries.items[self.capture_index];
        entry.text.ensureUnusedCapacity(self.allocator, text.len + 1) catch |err| {
            slog.warn("Failed to index a section for search: {}", .{err});
            return;
        };
        _ = utf8.foldCase(text, entry.text.addManyAsSliceAssumeCapacity(text.len));
        entry.text.appendAssumeCapacity('\n');
    }

    /// Shown while there's no search, or it matches; a section the index never saw stays shown.
    pub fn sectionMatches(self: *const Search, id: u64) bool {
        if (!self.isActive() or !self.is_indexed) return true;
        for (self.entries.items) |*entry| {
            if (entry.id == id) return self.matches(entry);
        }
        return true;
    }

    pub fn pageHasMatches(self: *const Search, page: Page) bool {
        if (!self.isActive() or !self.is_indexed) return true;
        for (self.entries.items) |*entry| {
            if (entry.page == page and self.matches(entry)) return true;
        }
        return false;
    }

    /// Whether column `id`, as captureColumn named it, has anything to show.
    pub fn columnHasMatches(self: *const Search, id: u64) bool {
        if (!self.isActive() or !self.is_indexed) return true;
        for (self.entries.items) |*entry| {
            if (entry.column == id and self.matches(entry)) return true;
        }
        return false;
    }

    /// The first page, in sidebar order, with a matching section.
    pub fn firstMatchingPage(self: *const Search) ?Page {
        var first: ?Page = null;
        for (self.entries.items) |*entry| {
            if (!self.matches(entry)) continue;
            if (first == null or @backingInt(entry.page) < @backingInt(first.?)) first = entry.page;
        }
        return first;
    }

    pub fn matchCount(self: *const Search) usize {
        var count: usize = 0;
        for (self.entries.items) |*entry| {
            if (self.matches(entry)) count += 1;
        }
        return count;
    }

    /// Section `preferred` while it matches on `page`, else the first match there.
    pub fn matchOn(self: *const Search, page: Page, preferred: ?u64) ?Match {
        return self.matchAt(self.matchIndexOn(page, preferred) orelse return null);
    }

    /// The match next to section `from`, wrapping at the ends; `page`'s first match when `from` isn't one of its matches.
    pub fn step(self: *const Search, page: Page, from: ?u64, direction: Direction) ?Match {
        const start = self.matchIndexOn(page, from) orelse return null;
        if (self.entries.items[start].id != from) return self.matchAt(start);
        const count = self.entries.items.len;
        var index = start;
        while (true) {
            index = switch (direction) {
                .forward => (index + 1) % count,
                .backward => (index + count - 1) % count,
            };
            // Back at `start` when nothing else matches.
            if (self.matches(&self.entries.items[index])) return self.matchAt(index);
        }
    }

    /// The next frame rebuilds the index if there's still a search.
    pub fn clearIndex(self: *Search) void {
        for (self.entries.items) |*entry| entry.text.deinit(self.allocator);
        self.entries.clearAndFree(self.allocator);
        self.is_indexed = false;
    }

    fn matchAt(self: *const Search, index: usize) Match {
        const entry = &self.entries.items[index];
        return .{ .page = entry.page, .id = entry.id };
    }

    fn matchIndexOn(self: *const Search, page: Page, preferred: ?u64) ?usize {
        var first: ?usize = null;
        for (self.entries.items, 0..) |*entry, index| {
            if (entry.page != page or !self.matches(entry)) continue;
            if (entry.id == preferred) return index;
            if (first == null) first = index;
        }
        return first;
    }

    fn matches(self: *const Search, entry: *const Entry) bool {
        var buffer: [QUERY_MATCH_MAX]u8 = undefined;
        return std.mem.find(u8, entry.text.items, utf8.foldCase(self.query(), &buffer)) != null;
    }
};

const testing = std.testing;

/// Two sections on General's App page, then one on Placement and one on Mouse; all but the App page's second mention opacity.
fn indexed(query_text: []const u8) !Search {
    var search: Search = .init(testing.allocator);
    errdefer search.deinit();
    try search.query_text.appendSlice(testing.allocator, query_text);
    search.beginCapture(.app);
    search.captureSection(1);
    search.captureText("Opacity");
    search.captureSection(2);
    search.captureText("Language");
    search.beginCapture(.placement);
    search.captureSection(3);
    search.captureText("Text Opacity");
    search.beginCapture(.mouse);
    search.captureSection(4);
    search.captureText("Hover Opacity");
    search.endIndex();
    return search;
}

test "stepping goes through the matches of every page and wraps at both ends" {
    var search = try indexed("opacity");
    defer search.deinit();
    try testing.expectEqual(Match{ .page = .placement, .id = 3 }, search.step(.app, 1, .forward));
    try testing.expectEqual(Match{ .page = .app, .id = 1 }, search.step(.mouse, 4, .forward));
    try testing.expectEqual(Match{ .page = .mouse, .id = 4 }, search.step(.app, 1, .backward));
}

test "stepping starts at the open page's first match, also from a section on another page" {
    var search = try indexed("opacity");
    defer search.deinit();
    try testing.expectEqual(Match{ .page = .placement, .id = 3 }, search.step(.placement, null, .forward));
    try testing.expectEqual(Match{ .page = .placement, .id = 3 }, search.step(.placement, 1, .backward));
}

test "stepping from the only match stays on it" {
    var search = try indexed("language");
    defer search.deinit();
    try testing.expectEqual(Match{ .page = .app, .id = 2 }, search.step(.app, 2, .forward));
    try testing.expectEqual(Match{ .page = .app, .id = 2 }, search.step(.app, 2, .backward));
}

test "a page without a match has nothing to step from" {
    var search = try indexed("language");
    defer search.deinit();
    try testing.expectEqual(null, search.step(.mouse, null, .forward));
    try testing.expectEqual(null, search.matchOn(.mouse, 4));
}

test "matchOn keeps a preferred section only while it matches" {
    var search = try indexed("opacity");
    defer search.deinit();
    try testing.expectEqual(Match{ .page = .placement, .id = 3 }, search.matchOn(.placement, 3));
    try testing.expectEqual(Match{ .page = .app, .id = 1 }, search.matchOn(.app, 2));
}

test "a column has matches only while one of its own sections does" {
    var search = try indexed("hull");
    defer search.deinit();
    search.beginCapture(.performance);
    search.captureColumn(20);
    search.captureSection(5);
    search.captureText("Armor");
    search.captureColumn(21);
    search.captureSection(6);
    search.captureText("Hull");
    search.endIndex();
    try testing.expect(!search.columnHasMatches(20));
    try testing.expect(search.columnHasMatches(21));
}

test "text captured after resuming a section belongs to it, not the last one captured" {
    var search = try indexed("group name");
    defer search.deinit();
    search.beginCapture(.hotkey_groups);
    search.captureSection(5);
    search.captureText("Hotkey Groups");
    search.captureSection(6);
    search.captureText("Every Group");
    search.resumeSection(5);
    search.captureText("Group Name");
    search.endIndex();
    try testing.expect(search.sectionMatches(5));
    try testing.expect(!search.sectionMatches(6));
}

test "matching ignores case, also outside ASCII" {
    var search = try indexed("зВУК");
    defer search.deinit();
    search.beginCapture(.event_alerts);
    search.captureSection(5);
    search.captureText("Звук оповещения");
    search.endIndex();
    try testing.expectEqual(Page.event_alerts, search.firstMatchingPage());
}

//! The settings search: an index of each tab's section text, built by drawing every tab once out of sight, and which sections match; main thread only.
const std = @import("std");
const tab_mod = @import("tab.zig");
const utf8 = @import("../../util/utf8.zig");
const log = @import("../../log.zig");

const Tab = tab_mod.Tab;
const slog = log.Scoped("dialog_knots");

/// A longer query matches by its start.
const QUERY_MATCH_MAX = 256;

/// One section's searchable text: its heading, hint, labels and hints, lowercased.
const Entry = struct {
    tab: Tab,
    id: u64,
    /// Owned; freed in clearIndex.
    text: std.ArrayList(u8) = .empty,
};

pub const Direction = enum { forward, backward };

/// A matching section and the tab it's on.
pub const Match = struct { tab: Tab, id: u64 };

pub const Search = struct {
    allocator: std.mem.Allocator,
    /// The search box's text; owned, freed in deinit.
    query_text: std.ArrayList(u8) = .empty,
    /// Owned; freed in clearIndex.
    entries: std.ArrayList(Entry) = .empty,
    is_indexed: bool = false,
    /// The tab being drawn for the index, while it's being built.
    capture_tab: ?Tab = null,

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

    pub fn beginCapture(self: *Search, tab: Tab) void {
        self.capture_tab = tab;
    }

    pub fn endIndex(self: *Search) void {
        self.capture_tab = null;
        self.is_indexed = true;
    }

    /// From widgets.openSection while the index is built: what's captured next belongs to this section.
    pub fn captureSection(self: *Search, id: u64) void {
        const tab = self.capture_tab orelse return;
        self.entries.append(self.allocator, .{ .tab = tab, .id = id }) catch |err| {
            slog.warn("Failed to index a section for search: {}", .{err});
        };
    }

    /// Adds to the section captureSection named last; does nothing unless the index is being built.
    pub fn captureText(self: *Search, text: []const u8) void {
        if (self.capture_tab == null or self.entries.items.len == 0) return;
        const entry = &self.entries.items[self.entries.items.len - 1];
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

    pub fn tabHasMatches(self: *const Search, tab: Tab) bool {
        if (!self.isActive() or !self.is_indexed) return true;
        for (self.entries.items) |*entry| {
            if (entry.tab == tab and self.matches(entry)) return true;
        }
        return false;
    }

    /// The first tab, in sidebar order, with a matching section.
    pub fn firstMatchingTab(self: *const Search) ?Tab {
        var first: ?Tab = null;
        for (self.entries.items) |*entry| {
            if (!self.matches(entry)) continue;
            if (first == null or @backingInt(entry.tab) < @backingInt(first.?)) first = entry.tab;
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

    /// Section `preferred` while it matches on `tab`, else the first match there.
    pub fn matchOn(self: *const Search, tab: Tab, preferred: ?u64) ?Match {
        return self.matchAt(self.matchIndexOn(tab, preferred) orelse return null);
    }

    /// The match next to section `from`, wrapping at the ends; `tab`'s first match when `from` isn't one of its matches.
    pub fn step(self: *const Search, tab: Tab, from: ?u64, direction: Direction) ?Match {
        const start = self.matchIndexOn(tab, from) orelse return null;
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
        return .{ .tab = entry.tab, .id = entry.id };
    }

    fn matchIndexOn(self: *const Search, tab: Tab, preferred: ?u64) ?usize {
        var first: ?usize = null;
        for (self.entries.items, 0..) |*entry, index| {
            if (entry.tab != tab or !self.matches(entry)) continue;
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

/// Two sections on General, then one on Placement and one on Mouse; all but General's second mention opacity.
fn indexed(query_text: []const u8) !Search {
    var search: Search = .init(testing.allocator);
    errdefer search.deinit();
    try search.query_text.appendSlice(testing.allocator, query_text);
    search.beginCapture(.general);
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

test "stepping goes through the matches of every tab and wraps at both ends" {
    var search = try indexed("opacity");
    defer search.deinit();
    try testing.expectEqual(Match{ .tab = .placement, .id = 3 }, search.step(.general, 1, .forward));
    try testing.expectEqual(Match{ .tab = .general, .id = 1 }, search.step(.mouse, 4, .forward));
    try testing.expectEqual(Match{ .tab = .mouse, .id = 4 }, search.step(.general, 1, .backward));
}

test "stepping starts at the open tab's first match, also from a section on another tab" {
    var search = try indexed("opacity");
    defer search.deinit();
    try testing.expectEqual(Match{ .tab = .placement, .id = 3 }, search.step(.placement, null, .forward));
    try testing.expectEqual(Match{ .tab = .placement, .id = 3 }, search.step(.placement, 1, .backward));
}

test "stepping from the only match stays on it" {
    var search = try indexed("language");
    defer search.deinit();
    try testing.expectEqual(Match{ .tab = .general, .id = 2 }, search.step(.general, 2, .forward));
    try testing.expectEqual(Match{ .tab = .general, .id = 2 }, search.step(.general, 2, .backward));
}

test "a tab without a match has nothing to step from" {
    var search = try indexed("language");
    defer search.deinit();
    try testing.expectEqual(null, search.step(.mouse, null, .forward));
    try testing.expectEqual(null, search.matchOn(.mouse, 4));
}

test "matchOn keeps a preferred section only while it matches" {
    var search = try indexed("opacity");
    defer search.deinit();
    try testing.expectEqual(Match{ .tab = .placement, .id = 3 }, search.matchOn(.placement, 3));
    try testing.expectEqual(Match{ .tab = .general, .id = 1 }, search.matchOn(.general, 2));
}

test "matching ignores case, also outside ASCII" {
    var search = try indexed("зВУК");
    defer search.deinit();
    search.beginCapture(.notifications);
    search.captureSection(5);
    search.captureText("Звук оповещения");
    search.endIndex();
    try testing.expectEqual(Tab.notifications, search.firstMatchingTab());
}

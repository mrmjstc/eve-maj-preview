//! A URL hotkey that uploads the clipboard's text to a paste site and opens the resulting page.
const std = @import("std");
const clipboard = @import("../platform/clipboard.zig");
const http_client = @import("../platform/http_client.zig");
const mailbox_mod = @import("../platform/mailbox.zig");
const shell = @import("../platform/shell.zig");
const events = @import("../events.zig");
const detached = @import("../util/detached.zig");
const log = @import("../log.zig");

const Mailbox = mailbox_mod.Mailbox;
const slog = log.Scoped("paste_upload");

/// Most uploads running at once, so a held hotkey can't start a thread per repeat.
const MAX_UPLOADS = 4;

/// A finished upload's page, waiting for the main thread to copy it.
const UploadedPage = struct {
    allocator: std.mem.Allocator,
    /// Owned; freed in destroy.
    url: []u8,

    fn destroy(self: *UploadedPage) void {
        self.allocator.free(self.url);
        self.allocator.destroy(self);
    }
};

/// Hash of the text each running upload sends, or 0 for a free slot; claimed on the main thread, released by the upload's own thread.
var g_upload_hashes: [MAX_UPLOADS]std.atomic.Value(u64) = @splat(std.atomic.Value(u64).init(0));
/// Set by an upload's thread and taken by the main thread, since X11's clipboard belongs to the main thread; a newer page replaces one not yet copied.
var g_uploaded_page: std.atomic.Value(?*UploadedPage) = .init(null);

/// Reads the clipboard now and uploads on a background thread, ignoring text already uploading; main thread only, and `allocator` must be thread-safe.
/// `mailbox`: where the upload posts paste_uploaded once its page is ready to copy; null skips the copy.
pub fn uploadClipboardAndOpenAsync(allocator: std.mem.Allocator, mailbox: ?Mailbox, url: []const u8) void {
    const text = clipboard.readText(allocator) orelse {
        slog.info("Clipboard has no text; opening '{s}' without uploading", .{url});
        openFallback(url);
        return;
    };
    const slot_index = claimSlot(textHash(text)) orelse {
        allocator.free(text);
        return;
    };
    startUpload(allocator, mailbox, url, text, slot_index) catch |err| {
        slog.err("Failed to start the clipboard upload to '{s}': {}", .{ url, err });
        allocator.free(text);
        releaseSlot(slot_index);
    };
}

/// Main thread only, on paste_uploaded.
pub fn copyUploadedPage() void {
    const page = g_uploaded_page.swap(null, .acq_rel) orelse return;
    defer page.destroy();
    if (!clipboard.setText(page.url)) slog.warn("Failed to copy paste URL '{s}' to the clipboard", .{page.url});
}

/// Never 0, which marks a free slot.
fn textHash(text: []const u8) u64 {
    return @max(std.hash.Wyhash.hash(0, text), 1);
}

/// The slot now holding `hash`, or null (logged) if that text is already uploading or every slot is busy.
fn claimSlot(hash: u64) ?usize {
    for (&g_upload_hashes) |*slot| {
        if (slot.load(.acquire) == hash) {
            slog.info("This clipboard text is already uploading; ignoring", .{});
            return null;
        }
    }
    for (&g_upload_hashes, 0..) |*slot, i| {
        if (slot.cmpxchgStrong(0, hash, .acq_rel, .monotonic) == null) return i;
    }
    slog.warn("Failed to start a clipboard upload: {d} are already running", .{MAX_UPLOADS});
    return null;
}

fn releaseSlot(slot_index: usize) void {
    g_upload_hashes[slot_index].store(0, .release);
}

/// Takes ownership of `text` only on success.
fn startUpload(allocator: std.mem.Allocator, mailbox: ?Mailbox, url: []const u8, text: []const u8, slot_index: usize) !void {
    const url_copy = try allocator.dupe(u8, url);
    errdefer allocator.free(url_copy);
    try detached.spawn(uploadThread, .{ allocator, mailbox, url_copy, text, slot_index });
}

fn uploadThread(allocator: std.mem.Allocator, mailbox: ?Mailbox, url: []const u8, text: []const u8, slot_index: usize) void {
    defer releaseSlot(slot_index);
    defer allocator.free(url);
    defer allocator.free(text);
    uploadAndOpen(allocator, mailbox, url, text);
}

/// Posts `text` in aDashboard's paste-intake form shape and opens the page the site redirects to, falling back to the plain url if the upload fails.
fn uploadAndOpen(allocator: std.mem.Allocator, mailbox: ?Mailbox, url: []const u8, text: []const u8) void {
    const encoded = formUrlEncode(allocator, text) catch |err| {
        slog.err("Failed to encode clipboard content for upload: {}", .{err});
        openFallback(url);
        return;
    };
    defer allocator.free(encoded);

    const body = allocator.print("Paste+anything={s}&submit=new", .{encoded}) catch |err| {
        slog.err("Failed to build upload body: {}", .{err});
        openFallback(url);
        return;
    };
    defer allocator.free(body);

    var session = http_client.Session.init() catch {
        openFallback(url);
        return;
    };
    defer session.deinit();

    // Paste sites answer with Post/Redirect/Get, which the HTTP client follows to the new paste's page.
    const response = session.send(allocator, url, .{ .content_type = "application/x-www-form-urlencoded", .payload = body }) catch {
        openFallback(url);
        return;
    };
    defer response.deinit(allocator);
    if (response.status / 100 != 2) {
        slog.warn("Failed to upload to '{s}': status {d}", .{ url, response.status });
        openFallback(url);
        return;
    }

    slog.info("Uploaded clipboard, opening {s}", .{response.url});
    if (mailbox) |main_mailbox| handOverPage(allocator, main_mailbox, response.url);
    shell.openUrl(response.url) catch |err| slog.err("Failed to open uploaded paste URL '{s}': {}", .{ response.url, err });
}

/// Space becomes '+', as application/x-www-form-urlencoded has it, rather than %20.
fn formUrlEncode(allocator: std.mem.Allocator, text: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    for (text) |c| {
        switch (c) {
            'A'...'Z', 'a'...'z', '0'...'9', '-', '_', '.', '~' => try out.append(allocator, c),
            ' ' => try out.append(allocator, '+'),
            else => {
                var hex_buffer: [3]u8 = undefined;
                _ = std.mem.print(&hex_buffer, "%{X:0>2}", .{c}) catch unreachable;
                try out.appendSlice(allocator, &hex_buffer);
            },
        }
    }

    return out.toOwnedSlice(allocator);
}

/// Leaves `url` for copyUploadedPage, which the posted event runs on the main thread.
fn handOverPage(allocator: std.mem.Allocator, mailbox: Mailbox, url: []const u8) void {
    const page = allocator.create(UploadedPage) catch |err| {
        slog.warn("Failed to copy paste URL '{s}' to the clipboard: {}", .{ url, err });
        return;
    };
    const url_copy = allocator.dupe(u8, url) catch |err| {
        allocator.destroy(page);
        slog.warn("Failed to copy paste URL '{s}' to the clipboard: {}", .{ url, err });
        return;
    };
    page.* = .{ .allocator = allocator, .url = url_copy };
    if (g_uploaded_page.swap(page, .acq_rel)) |replaced| replaced.destroy();
    events.AppEvent.post(.paste_uploaded, mailbox) catch |err| slog.warn("Failed to copy paste URL '{s}' to the clipboard: {}", .{ url, err });
}

fn openFallback(url: []const u8) void {
    shell.openUrl(url) catch |err| slog.err("Failed to open URL '{s}': {}", .{ url, err });
}

test "formUrlEncode keeps unreserved characters and turns spaces into plus" {
    const encoded = try formUrlEncode(std.testing.allocator, "Az09-_.~ x");
    defer std.testing.allocator.free(encoded);
    try std.testing.expectEqualStrings("Az09-_.~+x", encoded);
}

test "formUrlEncode percent-encodes reserved characters, newlines and non-ASCII bytes" {
    const encoded = try formUrlEncode(std.testing.allocator, "a&b=c+d\r\n\xe9");
    defer std.testing.allocator.free(encoded);
    try std.testing.expectEqualStrings("a%26b%3Dc%2Bd%0D%0A%E9", encoded);
}

test "formUrlEncode of empty text is empty" {
    const encoded = try formUrlEncode(std.testing.allocator, "");
    defer std.testing.allocator.free(encoded);
    try std.testing.expectEqualStrings("", encoded);
}

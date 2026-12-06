//! The "Update Available!" prompt and its Update Now, shown when the window opens if the app's update check found a newer release, or from About's link or the tray; main thread only.
const std = @import("std");
const ui = @import("ui");
const shell = @import("../../platform/shell.zig");
const update = @import("../../update.zig");
const install_mod = @import("../../update/install.zig");
const release = @import("../../update/release.zig");
const release_notes = @import("release_notes.zig");
const style = @import("style.zig");
const widgets = @import("widgets.zig");
const lang = @import("../../lang/lang.zig");
const window_mod = @import("window.zig");
const log = @import("../../log.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

/// The update check runs in the background, so a window opened at startup looks once more after this.
const RETRY_DELAY_MS = 4000;
const BYTES_PER_MB = 1024.0 * 1024.0;
const MODAL_KEY: ui.Key = .str("knots.update");
const ACTIONS_KEY: ui.Key = .str("knots.update.actions");

const Check = enum { pending, retrying, done };

/// One window's, reset as each opens.
pub const State = struct {
    check: Check = .pending,
    retry_at_ms: i64 = 0,
    is_open: bool = false,
    /// Holds found's strings; null until a release is shown.
    arena: ?std.heap.ArenaAllocator = null,
    /// Borrows from arena.
    found: ?release.Found = null,
    /// Read as the prompt opens, rather than from the registry each frame.
    kind: release.Kind = .portable,

    pub fn deinit(self: *State) void {
        if (self.arena) |*arena| arena.deinit();
        self.arena = null;
        self.found = null;
    }
};

/// From About's link to a found release: opens the prompt if there's a release to show; the caller draws a frame.
pub fn openIfAvailable(window: *Window) void {
    _ = openWithRelease(window, window.session.appContext().io);
}

pub fn show(window: *Window, context: *ui.Frame) !void {
    if (window.host.takeUpdateRequest()) openIfAvailable(window);
    check(window, context);
    const notice = &window.update_notice;
    if (!notice.is_open) return;
    const found = notice.found orelse return;
    const dialog = try widgets.openModal(context, MODAL_KEY, &notice.is_open, &style.modal_notes, lang.text("Update Available!"));
    const line = Rect{ .key = .src(@src()), .style = &style.text_link_row };
    _ = try line.open(context);
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("A new version is available:"), .style = &style.modal_text_inline });
    if (try widgets.link(context, .src(@src()), found.version)) {
        shell.openUrl(found.page_url) catch |err| slog.warn("Failed to open '{s}' in the browser: {}", .{ found.page_url, err });
    }
    try line.close(context);
    if (found.notes) |notes| {
        const scroll = try window.widgets.openModalScroll(context, MODAL_KEY, .str("knots.update.scroll"), ACTIONS_KEY);
        try notesColumn(context, .str("knots.update.note"), notes);
        try scroll.close(context);
    }
    const can_install = release.filesFor(found, notice.kind) != null;
    try progressLine(window, context, can_install);
    try actions(window, context, found, can_install);
    try dialog.close(context);
}

/// One Text per line, its Markdown drawn as headings and bullets, since knots shows text as typed; keyed `base_key`, its lines indexed from it.
pub fn notesColumn(context: *ui.Frame, base_key: ui.Key, notes: []const u8) !void {
    const column = Rect{ .key = base_key, .style = &style.release_notes };
    _ = try column.open(context);
    var lines: release_notes.Lines = .init(notes);
    var index: usize = 0;
    while (lines.next()) |line| : (index += 1) {
        const key = base_key.indexed(index);
        try context.e(switch (line.kind) {
            .heading => Text{ .selectable = false, .key = key, .content = line.text, .style = &style.subheading },
            .bullet => Text{ .selectable = false, .key = key, .content = try context.arena().print("\u{2022}  {s}", .{line.text}), .style = &style.modal_text },
            .text => Text{ .selectable = false, .key = key, .content = line.text, .style = &style.modal_text },
        });
    }
    try column.close(context);
}

/// What Update Now is doing, why it stopped, or why it can't run.
fn progressLine(window: *Window, context: *ui.Frame, can_install: bool) !void {
    const install = window.session.appContext().update_install;
    const content: []const u8 = switch (install.stage.load(.acquire)) {
        .idle => if (!can_install)
            lang.text("This release can't be installed from here; download it from its page.")
        else if (window.session.isDirty())
            lang.text("Save or discard your changes before updating.")
        else
            return,
        .downloading => try lang.format(context.arena(), "Downloading... {received} of {total} MB", .{
            .received = try megabytes(context.arena(), install.received_bytes.load(.acquire)),
            .total = try megabytes(context.arena(), install.total_bytes.load(.acquire)),
        }),
        .verifying => lang.text("Checking the download..."),
        .installing => lang.text("Installing..."),
        .restarting => lang.text("Restarting..."),
        .failed => switch (install.failure.load(.acquire)) {
            .download => lang.text("Couldn't download the update. Check your connection and try again."),
            .verify => lang.text("The download didn't match the release's signature, so it wasn't installed."),
            .none, .install => lang.text("Couldn't install the update. Try again, or download it from its page."),
            .restart => lang.text("The update is installed. Restart EVE-Maj Preview to use it."),
        },
    };
    const is_failed = install.stage.load(.acquire) == .failed;
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = content, .style = if (is_failed) &style.hint_warning else &style.hint });
}

fn actions(window: *Window, context: *ui.Frame, found: release.Found, can_install: bool) !void {
    const install = window.session.appContext().update_install;
    const row = Rect{ .key = ACTIONS_KEY, .style = &style.modal_actions };
    _ = try row.open(context);
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Close"), .style = &style.outline_button })).clicked) {
        window.update_notice.is_open = false;
        context.requestRedraw();
    }
    const stage = install.stage.load(.acquire);
    const is_installed_unstarted = stage == .failed and install.failure.load(.acquire) == .restart;
    if (can_install and !is_installed_unstarted) {
        const is_disabled = install.isRunning() or window.session.isDirty();
        const label = if (stage == .failed) lang.text("Try Again") else lang.text("Update Now");
        const button = Button{ .key = .src(@src()), .label = label, .disabled = is_disabled, .style = if (is_disabled) &style.disabled_button else &style.primary_button };
        if ((try context.interact(button)).clicked and !is_disabled) {
            _ = window.host.installUpdate(found, window.update_notice.kind);
            context.requestRedraw();
        }
    }
    try row.close(context);
}

/// Allocated in `arena`, since the count comes from a download.
fn megabytes(arena: std.mem.Allocator, bytes: u64) ![]const u8 {
    return arena.print("{d:.1}", .{@as(f64, @floatFromInt(bytes)) / BYTES_PER_MB});
}

/// Once when the window opens, and once more if the check hadn't finished yet.
fn check(window: *Window, context: *ui.Frame) void {
    const now_ms = context.ui().input.now_ms;
    switch (window.update_notice.check) {
        .done => return,
        .retrying => if (now_ms < window.update_notice.retry_at_ms) return,
        .pending => {},
    }
    if (window.session.global().get("disable_update_checks")) {
        window.update_notice.check = .done;
        return;
    }
    if (!openWithRelease(window, window.session.appContext().io)) {
        if (window.update_notice.check == .pending) {
            window.update_notice.check = .retrying;
            window.update_notice.retry_at_ms = now_ms + RETRY_DELAY_MS;
        } else {
            window.update_notice.check = .done;
        }
        return;
    }
    window.update_notice.check = .done;
    context.requestRedraw();
}

/// False while no release has been found.
fn openWithRelease(window: *Window, io: std.Io) bool {
    const notice = &window.update_notice;
    var arena: std.heap.ArenaAllocator = .init(window.allocator);
    const found = update.g_update_status.cloneFound(io, arena.allocator()) orelse {
        arena.deinit();
        return false;
    };
    notice.deinit();
    notice.arena = arena;
    notice.found = found;
    notice.kind = install_mod.detectKind();
    notice.is_open = true;
    return true;
}

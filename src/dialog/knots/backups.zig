//! The profile menu's Restore From Backup prompt: profiles kept when they were backed up, deleted, reset, imported over or couldn't be read, each restored or deleted for good; main thread only.
const std = @import("std");
const ui = @import("ui");
const shell = @import("../../platform/shell.zig");
const config = @import("../../config.zig");
const profiles = @import("profiles.zig");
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

const MODAL_KEY: ui.Key = .str("knots.backups");
const ACTIONS_KEY: ui.Key = .str("knots.backups.actions");
const ROW_KEY: ui.Key = .str("knots.backups.row");

/// Reset each time the window opens.
pub const State = struct {
    is_open: bool = false,
    /// Holds the backup names; replaced on each scan, freed in deinit.
    arena: ?std.heap.ArenaAllocator = null,
    /// Newest first; borrows from arena.
    backups: []const []const u8 = &.{},
    /// The last scan failed, so an empty `backups` doesn't mean there are none.
    is_failed: bool = false,
    /// profiles.revision at the last scan, so a profile deleted since then shows up; null rescans.
    scanned_revision: ?u32 = null,

    pub fn deinit(self: *State) void {
        if (self.arena) |*arena| arena.deinit();
    }
};

/// Lists the backups afresh, since files may have changed while it was closed.
pub fn open(window: *Window) void {
    window.backups.is_open = true;
    window.backups.scanned_revision = null;
}

pub fn show(window: *Window, context: *ui.Frame) !void {
    if (!window.backups.is_open) return;
    if (window.backups.scanned_revision != profiles.revision(window)) scan(window);
    const dialog = try widgets.openModal(context, MODAL_KEY, &window.backups.is_open, &style.modal_notes, lang.text("Restore From Backup"));
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("Copies kept when a profile is deleted, reset, imported over or fails to load."), .style = &style.modal_text });
    const scroll = try window.widgets.openModalScroll(context, MODAL_KEY, .str("knots.backups.scroll"), ACTIONS_KEY);
    if (window.backups.backups.len == 0) {
        const message = if (window.backups.is_failed) "Failed to list backups" else "No backups yet.";
        try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text(message), .style = &style.empty_list_text });
    }
    const arena = context.arena();
    for (window.backups.backups, 0..) |backup, index| {
        const row = try window.widgets.openModalFieldRow(context, ROW_KEY.indexed(index));
        const parsed = config.parseBackupName(backup);
        try context.e(Text{ .selectable = false, .key = ROW_KEY.indexed(index).indexed(1), .content = parsed.name, .style = &style.label_aligned });
        const saved_at = if (parsed.saved_at_seconds) |seconds| try savedAt(arena, seconds) else "";
        if (saved_at.len > 0) try context.e(Text{ .selectable = false, .key = ROW_KEY.indexed(index).indexed(4), .content = saved_at, .style = &style.muted_text });
        // Several backups can share a profile's name, so their buttons are told apart by the time as well.
        _ = window.widgets.useControlName(parsed.name);
        if (saved_at.len > 0) window.widgets.useRowPart(saved_at);
        const restore_key = ROW_KEY.indexed(index).indexed(2);
        const is_restore_clicked = (try context.interact(Button{ .key = restore_key, .label = lang.text("Restore"), .style = &style.plain_button })).clicked;
        try context.ui().setAccessibilityName(restore_key.hash(), try window.widgets.rowAction(context, lang.text("Restore")));
        if (is_restore_clicked) {
            // The naming prompt it opens takes this one's place.
            window.backups.is_open = false;
            window.host.restoreBackup(backup, parsed.name);
            context.requestRedraw();
        }
        if (try window.widgets.confirmCrossButton(context, ROW_KEY.indexed(index).indexed(3), try window.widgets.rowAction(context, lang.text("Delete Backup")), true)) {
            profiles.request(window, .delete_backup, backup, null);
        }
        try row.close(context);
    }
    try scroll.close(context);
    const actions = Rect{ .key = ACTIONS_KEY, .style = &style.modal_actions };
    _ = try actions.open(context);
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Open Backups Folder"), .style = &style.plain_button })).clicked) openFolder(window);
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Close"), .style = &style.outline_button })).clicked) {
        window.backups.is_open = false;
        context.requestRedraw();
    }
    try actions.close(context);
    try dialog.close(context);
}

fn openFolder(window: *Window) void {
    showFolder(window) catch |err| {
        slog.err("Failed to open the backups folder: {}", .{err});
        window.status.show(.failure, "Failed to open the backups folder: {err}", .{ .err = err });
    };
}

/// Creates the folder first, so it opens before anything has been backed up.
fn showFolder(window: *Window) !void {
    const dir = try config.profileBackupDir(window.allocator, window.session.appContext().io);
    defer window.allocator.free(dir);
    try shell.openFolder(window.allocator, dir);
}

/// "2026-10-10 02:40", in UTC.
fn savedAt(arena: std.mem.Allocator, seconds: u64) ![]const u8 {
    const day: std.time.epoch.EpochSeconds = .{ .secs = seconds };
    const year_day = day.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    const time = day.getDaySeconds();
    return arena.print("{d}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}", .{
        year_day.year,
        month_day.month.numeric(),
        month_day.day_index + 1,
        time.getHoursIntoDay(),
        time.getMinutesIntoHour(),
    });
}

/// Done before the list is drawn, since it frees the names the last scan drew.
fn scan(window: *Window) void {
    window.backups.scanned_revision = profiles.revision(window);
    if (window.backups.arena) |*arena| arena.deinit();
    window.backups.arena = .init(window.allocator);
    window.backups.is_failed = false;
    window.backups.backups = config.listProfileBackups(window.backups.arena.?.allocator(), window.session.appContext().io) catch |err| {
        slog.err("Failed to list profile backups: {}", .{err});
        window.backups.backups = &.{};
        window.backups.is_failed = true;
        return;
    };
}

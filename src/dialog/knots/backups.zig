//! The profile menu's Restore From Backup prompt: profiles kept when they were backed up, deleted, reset, imported over or couldn't be read, each restored or deleted for good; main thread only.
const std = @import("std");
const ui = @import("ui");
const win32 = @import("../../platform/win32.zig");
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

/// One window's, reset as each opens.
pub const State = struct {
    is_open: bool = false,
    /// Holds the backup names; replaced on each scan, freed in deinit.
    arena: ?std.heap.ArenaAllocator = null,
    /// Newest first; borrows from arena.
    backups: []const []const u8 = &.{},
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
        try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text("No backups yet."), .style = &style.empty_list_text });
    }
    const arena = context.arena();
    for (window.backups.backups, 0..) |backup, index| {
        const row = try window.widgets.openModalFieldRow(context, ROW_KEY.indexed(index));
        const parsed = config.parseBackupName(backup);
        try context.e(Text{ .selectable = false, .key = ROW_KEY.indexed(index).indexed(1), .content = parsed.name, .style = &style.label_aligned });
        if (parsed.saved_at_seconds) |seconds| try context.e(Text{ .selectable = false, .key = ROW_KEY.indexed(index).indexed(4), .content = try savedAt(arena, seconds), .style = &style.muted_text });
        if ((try context.interact(Button{ .key = ROW_KEY.indexed(index).indexed(2), .label = lang.text("Restore"), .style = &style.plain_button })).clicked) {
            // The naming prompt it opens takes this one's place.
            window.backups.is_open = false;
            window.host.restoreBackup(backup, parsed.name);
            context.requestRedraw();
        }
        if (try window.widgets.confirmButton(context, ROW_KEY.indexed(index).indexed(3), "\u{00D7}", "OK", &style.icon_button_danger_text, &style.icon_button_confirm)) {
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
    const terminated_dir = try window.allocator.dupeSentinel(u8, dir, 0);
    defer window.allocator.free(terminated_dir);
    if (!win32.shellOpen(terminated_dir.ptr, null)) return error.ShellOpenFailed;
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
    const names = config.listProfileBackups(window.backups.arena.?.allocator(), window.session.appContext().io) catch |err| {
        slog.err("Failed to list profile backups: {}", .{err});
        window.backups.backups = &.{};
        return;
    };
    window.backups.backups = names.items;
}

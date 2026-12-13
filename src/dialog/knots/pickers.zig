//! Folder and file pickers, run on a thread of their own since a picker's modal loop on the main thread would stall the input hooks.
const std = @import("std");
const file_picker = @import("../../platform/file_picker.zig");
const mailbox_mod = @import("../../platform/mailbox.zig");
const window_id = @import("../../platform/window_id.zig");
const lang = @import("../../lang/lang.zig");
const detached = @import("../../util/detached.zig");
const handoff = @import("../../util/handoff.zig");
const events = @import("../../events.zig");
const log = @import("../../log.zig");

const WindowId = window_id.WindowId;
const slog = log.Scoped("dialog_knots");

/// Next to the exe; the release scripts, installer and build.zig ship the bundled alert sounds there.
const SOUNDS_FOLDER = "sounds";

pub const Target = enum {
    chatlog_dir,
    gamelog_dir,
    /// A notification type's sound; Picked.index is the type.
    sound_file,
    /// A chat alert rule's sound; Picked.index is the rule.
    rule_sound_file,
    /// A settings file for the Import dialog.
    import_file,
};

/// Waits in `takeAll` until the main thread takes it.
pub const Picked = struct {
    /// The Pickers' allocator, which `path` and the Picked itself came from.
    allocator: std.mem.Allocator,
    target: Target,
    /// Which item the path is for, e.g. the notification type of a sound.
    index: usize,
    /// Owned; freed by the main thread with `destroy`.
    path: []const u8,
    /// The next result, linked by handoff.Stack.
    next: ?*Picked = null,

    pub fn destroy(self: *Picked) void {
        self.allocator.free(self.path);
        self.allocator.destroy(self);
    }
};

pub const Pickers = struct {
    /// Read by picker threads too.
    allocator: std.mem.Allocator,
    /// Set while a picker is open, so a second click doesn't stack another; the main thread sets it and the picker's thread clears it.
    is_busy: std.atomic.Value(bool) = .init(false),
    /// Pushed by picker threads, taken by the main thread.
    results: handoff.Stack(Picked) = .{},

    pub fn init(allocator: std.mem.Allocator) Pickers {
        return .{ .allocator = allocator };
    }

    /// Main thread: the paths picked since the last call, oldest first through `next`; the caller destroys each.
    pub fn takeAll(self: *Pickers) ?*Picked {
        return self.results.takeAll();
    }

    /// `mailbox` receives `command` with the result, unless the user cancels; `title` is in English, and shown translated.
    pub fn browse(self: *Pickers, io: std.Io, target: Target, index: usize, title: []const u8, owner: ?WindowId, mailbox: mailbox_mod.Mailbox, command: usize) void {
        if (self.is_busy.swap(true, .acq_rel)) return;
        self.startPicker(io, target, index, title, owner, mailbox, command) catch |err| {
            slog.err("Failed to open the picker: {}", .{err});
            self.is_busy.store(false, .release);
        };
    }

    /// Copies the wording, since the language module is the main thread's.
    fn startPicker(self: *Pickers, io: std.Io, target: Target, index: usize, title: []const u8, owner: ?WindowId, mailbox: mailbox_mod.Mailbox, command: usize) !void {
        const shown_title = try self.allocator.dupe(u8, lang.text(title));
        errdefer self.allocator.free(shown_title);
        const file_type_name = try self.allocator.dupe(u8, lang.text(fileTypeName(target)));
        errdefer self.allocator.free(file_type_name);
        try detached.spawn(pickerThread, .{ self, io, target, index, shown_title, file_type_name, owner, mailbox, command });
    }

    /// Owns `title` and `file_type_name`; shares only the allocator, the results and the posted event with the main thread.
    fn pickerThread(self: *Pickers, io: std.Io, target: Target, index: usize, title: []const u8, file_type_name: []const u8, owner: ?WindowId, mailbox: mailbox_mod.Mailbox, command: usize) void {
        defer self.is_busy.store(false, .release);
        defer self.allocator.free(title);
        defer self.allocator.free(file_type_name);
        const shown = switch (target) {
            .chatlog_dir, .gamelog_dir => file_picker.show(self.allocator, io, .{ .title = title, .owner = owner }),
            .sound_file, .rule_sound_file => sound: {
                var sounds_folder_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
                break :sound file_picker.show(self.allocator, io, .{
                    .title = title,
                    .filter = .{ .name = file_type_name, .spec = "*.wav;*.mp3" },
                    .start_folder = soundsFolderPath(io, &sounds_folder_buffer),
                    .owner = owner,
                });
            },
            .import_file => file_picker.show(self.allocator, io, .{ .title = title, .filter = .{ .name = file_type_name, .spec = "*.json;*.ini" }, .owner = owner }),
        };
        const path = shown catch |err| {
            slog.err("Failed to open the picker: {}", .{err});
            return;
        } orelse return;
        const picked = self.allocator.create(Picked) catch |err| {
            slog.err("Failed to pass on the picked path: {}", .{err});
            self.allocator.free(path);
            return;
        };
        picked.* = .{ .allocator = self.allocator, .target = target, .index = index, .path = path };
        self.results.push(picked);
        events.AppEvent.post(.{ .knots_command = command }, mailbox) catch |err| {
            slog.err("Failed to pass on the picked path, it waits for the next pick: {}", .{err});
        };
    }
};

/// Null if the exe's folder can't be found, so the picker opens where it last was, or the home folder on Linux.
fn soundsFolderPath(io: std.Io, buffer: []u8) ?[]const u8 {
    var executable_dir_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const length = std.process.executableDirPath(io, &executable_dir_buffer) catch |err| {
        slog.warn("Failed to resolve the executable directory for the sounds folder: {}", .{err});
        return null;
    };
    const executable_dir = executable_dir_buffer[0..length];
    return std.mem.print(buffer, "{s}" ++ std.Io.Dir.path.sep_str ++ SOUNDS_FOLDER, .{executable_dir}) catch |err| {
        slog.warn("Failed to build the sounds folder path under '{s}': {}", .{ executable_dir, err });
        return null;
    };
}

fn fileTypeName(target: Target) []const u8 {
    return switch (target) {
        .chatlog_dir, .gamelog_dir => "",
        .sound_file, .rule_sound_file => "Audio Files (*.wav, *.mp3)",
        .import_file => "Settings Files (*.json, *.ini)",
    };
}

//! Folder and file pickers, run on a thread of their own since a picker's modal loop on the main thread would stall the input hooks.
const std = @import("std");
const file_picker = @import("../../platform/file_picker.zig");
const mailbox_mod = @import("../../platform/mailbox.zig");
const window_id = @import("../../platform/window_id.zig");
const lang = @import("../../lang/lang.zig");
const background = @import("../../util/background.zig");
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
    /// The next result, linked by the pickers' queue.
    next: ?*Picked = null,

    pub fn destroy(self: *Picked) void {
        self.allocator.free(self.path);
        self.allocator.destroy(self);
    }
};

const PickQueue = background.Queue(Picked, destroyPicked);

/// Main thread only.
pub const Pickers = struct {
    /// Thread-safe, as the pickers allocate their results from it.
    allocator: std.mem.Allocator,
    /// At most one picker at a time, so a second click doesn't stack another.
    picks: PickQueue = .{},

    pub fn init(allocator: std.mem.Allocator) Pickers {
        return .{ .allocator = allocator };
    }

    /// A picker still open frees what it picks.
    pub fn deinit(self: *Pickers) void {
        self.picks.deinit();
    }

    /// The paths picked since the last call, oldest first through `next`; the caller destroys each.
    pub fn takeAll(self: *Pickers) ?*Picked {
        return self.picks.takeAll();
    }

    /// `mailbox` receives `command` with the result, unless the user cancels; `title` is in English, and shown translated.
    pub fn browse(self: *Pickers, io: std.Io, target: Target, index: usize, title: []const u8, owner: ?WindowId, mailbox: mailbox_mod.Mailbox, command: usize) void {
        if (self.picks.runCount() > 0) return;
        self.startPicker(io, target, index, title, owner, mailbox, command) catch |err| {
            slog.err("Failed to open the picker: {}", .{err});
        };
    }

    /// Copies the wording, since the language module is the main thread's.
    fn startPicker(self: *Pickers, io: std.Io, target: Target, index: usize, title: []const u8, owner: ?WindowId, mailbox: mailbox_mod.Mailbox, command: usize) !void {
        const shown_title = try self.allocator.dupe(u8, lang.text(title));
        errdefer self.allocator.free(shown_title);
        const file_type_name = try self.allocator.dupe(u8, lang.text(fileTypeName(target)));
        errdefer self.allocator.free(file_type_name);
        try self.picks.start(self.allocator, pickerThread, .{ io, target, index, shown_title, file_type_name, owner, mailbox, command });
    }
};

fn destroyPicked(_: std.mem.Allocator, picked: *Picked) void {
    picked.destroy();
}

/// Owns `title` and `file_type_name`.
fn pickerThread(run: PickQueue.Run, io: std.Io, target: Target, index: usize, title: []const u8, file_type_name: []const u8, owner: ?WindowId, mailbox: mailbox_mod.Mailbox, command: usize) void {
    const allocator = run.allocator();
    defer allocator.free(title);
    defer allocator.free(file_type_name);
    const shown = switch (target) {
        .chatlog_dir, .gamelog_dir => file_picker.show(allocator, io, .{ .title = title, .owner = owner }),
        .sound_file, .rule_sound_file => sound: {
            var sounds_folder_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
            break :sound file_picker.show(allocator, io, .{
                .title = title,
                .filter = .{ .name = file_type_name, .spec = "*.wav;*.mp3" },
                .start_folder = soundsFolderPath(io, &sounds_folder_buffer),
                .owner = owner,
            });
        },
        .import_file => file_picker.show(allocator, io, .{ .title = title, .filter = .{ .name = file_type_name, .spec = "*.json;*.ini" }, .owner = owner }),
    };
    const path = shown catch |err| {
        slog.err("Failed to open the picker: {}", .{err});
        return;
    } orelse return;
    const picked = allocator.create(Picked) catch |err| {
        slog.err("Failed to pass on the picked path: {}", .{err});
        allocator.free(path);
        return;
    };
    picked.* = .{ .allocator = allocator, .target = target, .index = index, .path = path };
    run.push(picked);
    events.AppEvent.post(.{ .knots_command = command }, mailbox) catch |err| {
        slog.err("Failed to pass on the picked path, it waits for the next pick: {}", .{err});
    };
}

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

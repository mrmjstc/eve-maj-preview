//! What the knots configuration window edits: the running profile's `live` copy and a draft of the global settings, changed only through `Ref`'s setters; main thread only.
const std = @import("std");
const mailbox_mod = @import("../../platform/mailbox.zig");
const config = @import("../../config.zig");
const patch = @import("../../config/patch.zig");
const setup_switch = @import("../../config/setup_switch.zig");
const wire = @import("../../config/wire.zig");
const field_strings = @import("../../config/field_strings.zig");
const set = @import("../../thumbnail/set.zig");
const dialog_host = @import("../dialog_host.zig");
const notifier_mod = @import("../../notifications/notifier.zig");
const reorder_math = @import("reorder_math.zig");
const log = @import("../../log.zig");

const Config = config.Config;
const ThumbnailSet = set.ThumbnailSet;
const LiveLayout = dialog_host.LiveLayout;
const ListItem = field_strings.ListItem;
const fieldDefault = field_strings.fieldDefault;
const slog = log.Scoped("dialog_knots");

pub const Document = enum { profile, global };

const Retired = struct { allocator: std.mem.Allocator, bytes: []const u8 };

pub const Session = struct {
    /// What it borrows outlives the window.
    context: dialog_host.Context,
    app_host: dialog_host.Host,
    /// Set while the window is open, from begin to end.
    global_draft: ?config.Global = null,
    /// Replaced strings, freed at the start of the next frame since this one may still be drawing them; owned.
    retired: std.ArrayList(Retired) = .empty,
    is_dirty_stale: bool = true,
    is_profile_dirty: bool = false,
    is_global_dirty: bool = false,
    /// Set by a failed Save with global changes and cleared by the next that succeeds, since the running settings may match the draft yet not be on disk.
    is_global_save_pending: bool = false,
    /// Set by any edit, since one made after the widgets showing it were drawn needs another frame to appear.
    edited_this_frame: bool = false,

    pub fn init(app_context: dialog_host.Context, app_host: dialog_host.Host) Session {
        return .{ .context = app_context, .app_host = app_host };
    }

    /// What the window edits and previews into.
    pub fn appContext(self: *const Session) dialog_host.Context {
        return self.context;
    }

    /// Null while a rebuild failed; read each time, as it's rebuilt.
    pub fn thumbnailSet(self: *const Session) ?*ThumbnailSet {
        return self.app_host.thumbnail_set();
    }

    /// Null while the app isn't in its main loop.
    pub fn notifier(self: *const Session) ?notifier_mod.Notifier {
        return self.app_host.notifier();
    }

    /// Where commands are posted; null until App.start.
    pub fn mailbox(self: *const Session) ?mailbox_mod.Mailbox {
        return self.app_host.mailbox();
    }

    pub fn run(self: *const Session, request: dialog_host.Request) void {
        self.app_host.run(request);
    }

    pub fn switchProfile(self: *const Session, profile_name: []const u8) !void {
        try self.app_host.switch_profile(profile_name);
    }

    /// Starts over from what's saved; called as the window opens.
    pub fn begin(self: *Session) !void {
        self.global_draft = try self.context.global_settings.clone(self.context.allocator);
        self.is_dirty_stale = true;
    }

    /// Drops unsaved edits; called once the window has closed.
    pub fn end(self: *Session) void {
        self.freeRetired();
        self.retired.deinit(self.context.allocator);
        self.retired = .empty;
        if (self.global_draft) |*draft| draft.deinit();
        self.global_draft = null;
        applyLogSettings(self.context.global_settings);
        self.dropProfileEdits();
    }

    /// Call at the start of every frame.
    pub fn beginFrame(self: *Session) void {
        self.freeRetired();
    }

    /// The running profile, edited and previewed live.
    pub fn profile(self: *Session) Ref(Config) {
        return .{ .session = self, .document = .profile, .target = &self.context.store.live, .layout = .none };
    }

    /// Whether the edited profile shows thumbnails, which decides where thumbnail-only settings are offered.
    pub fn showsThumbnails(self: *Session) bool {
        return self.profile().target.display.view_mode.showsThumbnails();
    }

    /// Whether the edited profile shows the Client List, which decides where its settings are offered.
    pub fn showsClientList(self: *Session) bool {
        return self.profile().target.display.view_mode.showsClientList();
    }

    /// After the running profile was replaced, e.g. by a profile switch, so isDirty compares it again.
    pub fn profileReplaced(self: *Session) void {
        self.is_dirty_stale = true;
    }

    /// Adds a monitor setup in use to the draft, even one deleted there.
    pub fn addSetup(self: *Session, setup: *const config.MonitorSetup) void {
        const draft = if (self.global_draft) |*open| open else return;
        const was_added = draft.addSetup(.{ .setup = setup.setup, .name = setup.name, .monitors = setup.monitors.items }) catch |err| {
            slog.err("Failed to add a new monitor setup to the settings being edited: {}", .{err});
            return;
        };
        if (was_added) self.is_dirty_stale = true;
    }

    /// Gives the setup in use the places kept for `setup`, as an unsaved edit.
    pub fn copyPlacesFrom(self: *Session, setup: config.SetupId) void {
        if (!setup_switch.copyFrom(self.profile().target, setup)) return;
        self.edited(.profile, .all, .none);
    }

    /// The global settings as the window has them, saved or not; the running ones while it's closed.
    pub fn liveGlobal(self: *const Session) *const config.Global {
        if (self.global_draft) |*draft| return draft;
        return self.context.global_settings;
    }

    /// Only while the window is open, between begin and end.
    pub fn global(self: *Session) Ref(config.Global) {
        if (self.global_draft) |*draft| return .{ .session = self, .document = .global, .target = draft, .layout = .none };
        unreachable;
    }

    /// After profile `old_name` was renamed `new_name`: the draft's switch hotkeys follow it, as the running settings' did.
    pub fn retargetProfileSwitches(self: *Session, old_name: []const u8, new_name: []const u8) void {
        if (self.global_draft == null) return;
        const settings = self.global();
        for (settings.target.profile_switch_hotkeys.items, 0..) |entry, index| {
            if (std.mem.eql(u8, entry.target_profile, old_name)) settings.item("profile_switch_hotkeys", index).set("target_profile", new_name);
        }
    }

    pub fn isDirty(self: *Session) bool {
        self.refreshDirty();
        return self.is_profile_dirty or self.is_global_dirty;
    }

    /// Restarts subsystems, so only between frames.
    pub fn save(self: *Session) !void {
        self.refreshDirty();
        slog.info("Saving configuration (profile dirty: {}, global dirty: {})", .{ self.is_profile_dirty, self.is_global_dirty });
        const global_draft: ?*const config.Global = if (!self.is_global_dirty) null else if (self.global_draft) |*draft| draft else null;
        errdefer {
            if (global_draft != null) self.is_global_save_pending = true;
            self.is_dirty_stale = true;
        }
        try self.app_host.save(.{ .is_profile_dirty = self.is_profile_dirty, .global_draft = global_draft });
        if (global_draft != null) {
            try self.resetGlobalDraft();
            self.is_global_save_pending = false;
        }
        self.is_dirty_stale = true;
    }

    /// Replaces the documents, so only between frames.
    pub fn discard(self: *Session) !void {
        self.dropProfileEdits();
        try self.resetGlobalDraft();
        applyLogSettings(self.context.global_settings);
        self.is_dirty_stale = true;
    }

    /// Patch operations on the edited profile, e.g. an import's; `arena` holds what they allocate.
    pub fn applyOperations(self: *Session, arena: std.mem.Allocator, operations: []const patch.Operation) !void {
        const target = self.profile().target;
        const ids = &self.context.store.ids;
        const patch_context: patch.Context = .{ .arena = arena, .allocator = target.allocator, .ids = ids };
        // Even after a failed operation, since those before it were applied.
        defer {
            // A list set whole comes in without ids.
            patch.assignIds(Config, target, ids);
            self.edited(.profile, .all, .none);
        }
        for (operations) |operation| _ = try patch.apply(Config, target, operation, patch_context);
    }

    /// Patch operations on the global settings' draft, e.g. an import's Log Monitoring.
    pub fn applyGlobalOperations(self: *Session, arena: std.mem.Allocator, operations: []const patch.Operation) !void {
        if (operations.len == 0) return;
        const target = self.global().target;
        const patch_context: patch.Context = .{ .arena = arena, .allocator = target.allocator, .ids = &self.context.store.ids };
        // Even after a failed operation, since those before it were applied.
        defer self.edited(.global, .none, .none);
        for (operations) |operation| _ = try patch.apply(config.Global, target, operation, patch_context);
    }

    /// Whether anything was edited since the last call, so the frame should be drawn again.
    pub fn takeEdited(self: *Session) bool {
        defer self.edited_this_frame = false;
        return self.edited_this_frame;
    }

    fn edited(self: *Session, document: Document, field_layout: LiveLayout, ref_layout: LiveLayout) void {
        self.is_dirty_stale = true;
        self.edited_this_frame = true;
        switch (document) {
            .profile => {
                self.context.store.live.validate();
                self.run(.{ .live_profile_edited = wider(field_layout, ref_layout) });
            },
            .global => {
                const draft = if (self.global_draft) |*open| open else {
                    slog.err("Failed to apply a global setting: the configuration window isn't open", .{});
                    return;
                };
                draft.validate();
                applyLogSettings(draft);
            },
        }
    }

    fn dropProfileEdits(self: *const Session) void {
        const store = self.context.store;
        if (!store.isDirty()) return;
        slog.info("Dropping unsaved edits to the running profile", .{});
        store.discard() catch |err| {
            slog.err("Failed to drop unsaved edits to the running profile: {}", .{err});
            return;
        };
        self.run(.{ .live_profile_edited = .all });
    }

    fn resetGlobalDraft(self: *Session) !void {
        const fresh = try self.context.global_settings.clone(self.context.allocator);
        if (self.global_draft) |*draft| draft.deinit();
        self.global_draft = fresh;
    }

    /// Serializes both documents, so it runs at most once per frame that edited something.
    fn refreshDirty(self: *Session) void {
        if (!self.is_dirty_stale) return;
        self.is_dirty_stale = false;
        self.is_profile_dirty = self.context.store.isDirty();
        const is_draft_changed = self.isGlobalDirty() catch |err| blk: {
            slog.err("Failed to compare the edited global settings with the saved ones: {}", .{err});
            break :blk true;
        };
        self.is_global_dirty = self.is_global_save_pending or is_draft_changed;
    }

    fn isGlobalDirty(self: *const Session) !bool {
        const draft = if (self.global_draft) |*open| open else return false;
        var arena_state: std.heap.ArenaAllocator = .init(self.context.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        return !std.mem.eql(u8, try editableJson(arena, draft), try editableJson(arena, self.context.global_settings));
    }

    fn documentAllocator(self: *Session, document: Document) std.mem.Allocator {
        return switch (document) {
            .profile => self.profile().target.allocator,
            // begin clones the draft with it.
            .global => self.context.allocator,
        };
    }

    fn retireString(self: *Session, allocator: std.mem.Allocator, bytes: []const u8, default: []const u8) void {
        if (!field_strings.isOwned(bytes, default)) return;
        self.retired.append(self.context.allocator, .{ .allocator = allocator, .bytes = bytes }) catch |err| {
            slog.warn("Failed to queue a replaced setting for freeing, leaking it: {}", .{err});
        };
    }

    /// In nested sections too.
    fn retireStrings(self: *Session, comptime Item: type, allocator: std.mem.Allocator, value: Item) void {
        const info = @typeInfo(Item).@"struct";
        inline for (info.field_names, info.field_types) |name, F| {
            if (F == []const u8) {
                self.retireString(allocator, @field(value, name), fieldDefault(Item, name));
            } else if (F == ?[]const u8) {
                if (@field(value, name)) |text| self.retireString(allocator, text, fieldDefault(Item, name));
            } else if (F == std.ArrayList([]const u8)) {
                // A string list's strings may still be drawn this frame, but nothing reads the list itself again.
                var strings = @field(value, name);
                for (strings.items) |text| self.retireString(allocator, text, "");
                strings.deinit(allocator);
            } else if (comptime holdsPlainItems(F)) {
                var items = @field(value, name);
                items.deinit(allocator);
            } else if (comptime wire.isNested(F)) {
                self.retireStrings(F, allocator, @field(value, name));
            } else if (comptime wire.hasPointers(F)) {
                @compileError("retireStrings can't free " ++ @typeName(Item) ++ "." ++ name ++ " (" ++ @typeName(F) ++ "), which would leak when its item is removed");
            }
        }
    }

    fn freeRetired(self: *Session) void {
        for (self.retired.items) |retired| retired.allocator.free(retired.bytes);
        self.retired.clearRetainingCapacity();
    }
};

/// A struct inside one of the documents, edited field by field.
pub fn Ref(comptime T: type) type {
    return struct {
        /// Borrows the session the document belongs to.
        session: *Session,
        document: Document,
        target: *T,
        /// What the thumbnails need after an edit.
        layout: LiveLayout,
        /// Which item of a list this is, so its widgets' keys differ from its siblings'.
        index: usize = 0,

        const Self = @This();

        pub fn get(self: Self, comptime field: []const u8) @FieldType(T, field) {
            return @field(self.target, field);
        }

        /// Stores `value` (copying strings), clamps the document and previews it.
        pub fn set(self: Self, comptime field: []const u8, value: @FieldType(T, field)) void {
            const F = @FieldType(T, field);
            const slot = &@field(self.target, field);
            if (F == []const u8 or F == ?[]const u8) {
                const old_text: ?[]const u8 = slot.*;
                const new_text: ?[]const u8 = value;
                if (isSameText(old_text, new_text)) return;
                const allocator = self.session.documentAllocator(self.document);
                const owned: ?[]const u8 = if (new_text) |text| allocator.dupe(u8, text) catch |err| {
                    slog.err("Failed to store setting '{s}': {}", .{ field, err });
                    return;
                } else null;
                self.session.retireString(allocator, old_text orelse "", fieldDefault(T, field));
                slot.* = if (F == []const u8) owned.? else owned;
            } else {
                if (std.meta.eql(slot.*, value)) return;
                slot.* = value;
            }
            self.session.edited(self.document, comptime layoutFor(T, field), self.layout);
        }

        /// `set` for several non-string fields, previewed once so thumbnails never lay out a half-applied change; `values` is e.g. `.{ .width = w, .height = h }`.
        pub fn setFields(self: Self, values: anytype) void {
            var layout: LiveLayout = .none;
            var is_changed = false;
            inline for (@typeInfo(@TypeOf(values)).@"struct".field_names) |field| {
                const F = @FieldType(T, field);
                if (F == []const u8 or F == ?[]const u8) @compileError("setFields doesn't copy strings; use set for '" ++ field ++ "'");
                const value: F = @field(values, field);
                const slot = &@field(self.target, field);
                if (!std.meta.eql(slot.*, value)) {
                    slot.* = value;
                    is_changed = true;
                    layout = wider(layout, comptime layoutFor(T, field));
                }
            }
            if (is_changed) self.session.edited(self.document, layout, self.layout);
        }

        /// A nested section, e.g. `profile().child("thumbnail")`.
        pub fn child(self: Self, comptime field: []const u8) Ref(@FieldType(T, field)) {
            return .{ .session = self.session, .document = self.document, .target = &@field(self.target, field), .layout = comptime layoutFor(T, field), .index = self.index };
        }

        /// Item `index` of the list field `field`, e.g. `profile().item("characters", 2)`.
        pub fn item(self: Self, comptime field: []const u8, index: usize) Ref(ListItem(@FieldType(T, field))) {
            return .{ .session = self.session, .document = self.document, .target = &@field(self.target, field).items[index], .layout = comptime layoutFor(T, field), .index = index };
        }

        /// Appends a copy of `value`; null once it has logged a failure.
        pub fn append(self: Self, comptime field: []const u8, value: ListItem(@FieldType(T, field))) ?Ref(ListItem(@FieldType(T, field))) {
            const allocator = self.session.documentAllocator(self.document);
            const list = &@field(self.target, field);
            var entry = value;
            // Copied, since a later set frees the string it replaces.
            field_strings.ownStrings(@TypeOf(entry), allocator, &entry) catch |err| {
                slog.err("Failed to add to '{s}': {}", .{ field, err });
                return null;
            };
            list.append(allocator, entry) catch |err| {
                slog.err("Failed to add to '{s}': {}", .{ field, err });
                field_strings.freeOwnedStrings(@TypeOf(entry), allocator, &entry);
                return null;
            };
            // Characters and hotkey groups are tracked by id, e.g. to keep a selection across a reorder.
            if (self.document == .profile) patch.assignIds(Config, self.session.profile().target, &self.session.context.store.ids);
            self.session.edited(self.document, comptime layoutFor(T, field), self.layout);
            return self.item(field, list.items.len - 1);
        }

        /// Removes item `index` of the list field `field`, freeing its strings once this frame has drawn.
        pub fn remove(self: Self, comptime field: []const u8, index: usize) void {
            const Item = ListItem(@FieldType(T, field));
            const list = &@field(self.target, field);
            if (index >= list.items.len) return;
            const removed = list.orderedRemove(index);
            const allocator = self.session.documentAllocator(self.document);
            if (Item == []const u8) self.session.retireString(allocator, removed, "") else self.session.retireStrings(Item, allocator, removed);
            self.session.edited(self.document, comptime layoutFor(T, field), self.layout);
        }

        /// Moves item `from_index` of the list field `field` to sit before what was item `before_index` (the length for the end).
        pub fn move(self: Self, comptime field: []const u8, from_index: usize, before_index: usize) void {
            const list = &@field(self.target, field);
            if (from_index >= list.items.len or before_index > list.items.len or !reorder_math.isMove(from_index, before_index)) return;
            const item_value = list.orderedRemove(from_index);
            list.insertAssumeCapacity(reorder_math.landingIndex(from_index, before_index), item_value);
            self.session.edited(self.document, comptime layoutFor(T, field), self.layout);
        }

        /// Adds a copy of `value` to the end of the string list `field`.
        pub fn appendString(self: Self, comptime field: []const u8, value: []const u8) void {
            const allocator = self.session.documentAllocator(self.document);
            const owned = allocator.dupe(u8, value) catch |err| {
                slog.err("Failed to add to '{s}': {}", .{ field, err });
                return;
            };
            @field(self.target, field).append(allocator, owned) catch |err| {
                slog.err("Failed to add to '{s}': {}", .{ field, err });
                allocator.free(owned);
                return;
            };
            self.session.edited(self.document, comptime layoutFor(T, field), self.layout);
        }

        /// Replaces entry `index` of the string list `field` with a copy of `value`.
        pub fn setStringAt(self: Self, comptime field: []const u8, index: usize, value: []const u8) void {
            const list = &@field(self.target, field);
            if (index >= list.items.len or std.mem.eql(u8, list.items[index], value)) return;
            const allocator = self.session.documentAllocator(self.document);
            const owned = allocator.dupe(u8, value) catch |err| {
                slog.err("Failed to store an entry of '{s}': {}", .{ field, err });
                return;
            };
            self.session.retireString(allocator, list.items[index], "");
            list.items[index] = owned;
            self.session.edited(self.document, comptime layoutFor(T, field), self.layout);
        }

        /// Replaces the whole string list `field` with copies of `values`.
        pub fn setStrings(self: Self, comptime field: []const u8, values: []const []const u8) void {
            const list = &@field(self.target, field);
            if (list.items.len == values.len) {
                for (list.items, values) |old, new| {
                    if (!std.mem.eql(u8, old, new)) break;
                } else return;
            }
            const allocator = self.session.documentAllocator(self.document);
            var replacement: std.ArrayList([]const u8) = .empty;
            for (values) |value| {
                const owned = allocator.dupe(u8, value) catch |err| {
                    slog.err("Failed to store '{s}': {}", .{ field, err });
                    for (replacement.items) |copy| allocator.free(copy);
                    replacement.deinit(allocator);
                    return;
                };
                replacement.append(allocator, owned) catch |err| {
                    slog.err("Failed to store '{s}': {}", .{ field, err });
                    allocator.free(owned);
                    for (replacement.items) |copy| allocator.free(copy);
                    replacement.deinit(allocator);
                    return;
                };
            }
            for (list.items) |old| self.session.retireString(allocator, old, "");
            list.deinit(allocator);
            list.* = replacement;
            self.session.edited(self.document, comptime layoutFor(T, field), self.layout);
        }
    };
}

/// A list whose items own nothing, so freeing the list is enough.
fn holdsPlainItems(comptime F: type) bool {
    const Item = wire.ListItem(F) orelse return false;
    return !wire.hasPointers(Item);
}

/// Leaves out config.Global.running_fields, which the app changes and the form never does.
fn editableJson(arena: std.mem.Allocator, settings: *const config.Global) ![]const u8 {
    return wire.toJsonAllocWithout(arena, settings, &config.Global.running_fields);
}

/// What an edit to `field` re-lays out: everything for display and spaces, only the spaces for thumbnail size and member lists.
fn layoutFor(comptime T: type, comptime field: []const u8) LiveLayout {
    if (T == Config) {
        if (std.mem.eql(u8, field, "display") or std.mem.eql(u8, field, "thumbnail_spaces")) return .all;
        if (std.mem.eql(u8, field, "characters") or std.mem.eql(u8, field, "hotkey_groups")) return .spaces;
    }
    if (T == config.Thumbnail and (std.mem.eql(u8, field, "width") or std.mem.eql(u8, field, "height"))) return .spaces;
    return .none;
}

fn isSameText(first: ?[]const u8, second: ?[]const u8) bool {
    const first_text = first orelse return second == null;
    return std.mem.eql(u8, first_text, second orelse return false);
}

/// LiveLayout's tags run from narrowest to widest.
fn wider(first: LiveLayout, second: LiveLayout) LiveLayout {
    return if (@backingInt(first) >= @backingInt(second)) first else second;
}

/// Previews the edited logging settings, or puts the saved ones back.
fn applyLogSettings(settings: *const config.Global) void {
    log.setHidesNames(settings.hide_names_in_logs);
    log.setLevel(settings.log_level);
}

const testing = std.testing;
const Scout = std.meta.Child(@FieldType(dialog_host.Context, "scout"));
const CharacterIds = std.meta.Child(@FieldType(dialog_host.Context, "character_ids"));
const Fetcher = std.meta.Child(@FieldType(dialog_host.Context, "ore_prices"));
const Install = std.meta.Child(@FieldType(dialog_host.Context, "update_install"));

/// Stands in for App: nothing runs, and a Save does nothing or fails.
const NoApp = struct {
    fn thumbnailSet() ?*ThumbnailSet {
        return null;
    }

    fn notifier() ?notifier_mod.Notifier {
        return null;
    }

    fn mailbox() ?mailbox_mod.Mailbox {
        return null;
    }

    fn save(_: dialog_host.Save) anyerror!void {}

    fn failSave(_: dialog_host.Save) anyerror!void {
        return error.SaveFailed;
    }

    fn switchProfile(_: []const u8) anyerror!void {}

    fn run(_: dialog_host.Request) void {}
};

const SAVING_HOST: dialog_host.Host = .{
    .thumbnail_set = NoApp.thumbnailSet,
    .notifier = NoApp.notifier,
    .mailbox = NoApp.mailbox,
    .save = NoApp.save,
    .switch_profile = NoApp.switchProfile,
    .run = NoApp.run,
};

const FAILING_HOST: dialog_host.Host = .{
    .thumbnail_set = NoApp.thumbnailSet,
    .notifier = NoApp.notifier,
    .mailbox = NoApp.mailbox,
    .save = NoApp.failSave,
    .switch_profile = NoApp.switchProfile,
    .run = NoApp.run,
};

/// A session over a profile and global settings built in memory, with the window open; nothing reaches the disk.
const TestApp = struct {
    store: config.ProfileStore,
    global_settings: config.Global,
    scout: Scout,
    character_ids: CharacterIds,
    ore_prices: Fetcher,
    update_install: Install = .{},
    session: Session = undefined,

    /// In place, since the session borrows the rest; `json_text` is the profile.
    fn init(self: *TestApp, json_text: []const u8, app_host: dialog_host.Host) !void {
        self.* = .{
            .store = try .init(try .buildConfigFromJson(testing.allocator, json_text, "Test"), testing.io),
            .global_settings = try .fromWire(.{}, testing.allocator),
            .scout = .init(testing.allocator),
            .character_ids = .{ .allocator = testing.allocator, .io = testing.io },
            .ore_prices = .init(testing.allocator),
        };
        self.session = .init(.{
            .allocator = testing.allocator,
            .io = testing.io,
            .store = &self.store,
            .global_settings = &self.global_settings,
            .scout = &self.scout,
            .character_ids = &self.character_ids,
            .ore_prices = &self.ore_prices,
            .update_install = &self.update_install,
        }, app_host);
        try self.session.begin();
    }

    fn deinit(self: *TestApp) void {
        self.session.end();
        self.ore_prices.deinit();
        self.character_ids.deinit();
        // Not scout.deinit, which links X11 into the test build; the scout is never scanned, so holds nothing.
        self.global_settings.deinit();
        self.store.deinit();
    }
};

test "a replaced string is freed at the next frame, not while this one may still draw it" {
    var app: TestApp = undefined;
    try app.init("{}", SAVING_HOST);
    defer app.deinit();
    const settings = app.session.global();
    settings.set("last_used_profile", "Alpha");
    app.session.beginFrame();

    settings.set("last_used_profile", "Beta");
    try testing.expectEqual(1, app.session.retired.items.len);
    try testing.expectEqualStrings("Alpha", app.session.retired.items[0].bytes);
    app.session.beginFrame();
    try testing.expectEqual(0, app.session.retired.items.len);
}

test "a removed character's strings are freed once the frame has drawn" {
    var app: TestApp = undefined;
    try app.init("{}", SAVING_HOST);
    defer app.deinit();
    const profile = app.session.profile();
    _ = profile.append("characters", .{ .name = "Alpha", .display_name = "Main" }) orelse return error.TestUnexpectedResult;
    app.session.beginFrame();

    profile.remove("characters", 0);
    try testing.expectEqual(0, app.store.live.characters.items.len);
    try testing.expectEqual(2, app.session.retired.items.len);
}

test "a global edit undone leaves the settings clean, and setting a value already there isn't an edit" {
    var app: TestApp = undefined;
    try app.init("{}", SAVING_HOST);
    defer app.deinit();
    const settings = app.session.global();
    try testing.expect(!app.session.isDirty());

    settings.set("disable_update_checks", false);
    try testing.expect(app.session.isDirty());
    try testing.expect(app.session.takeEdited());
    settings.set("disable_update_checks", false);
    try testing.expect(!app.session.takeEdited());

    settings.set("disable_update_checks", true);
    try testing.expect(!app.session.isDirty());
}

test "setting the text already there isn't an edit, so leaving an untouched box restyles nothing" {
    var app: TestApp = undefined;
    try app.init("{}", SAVING_HOST);
    defer app.deinit();
    const profile = app.session.profile();
    const character = profile.append("characters", .{ .name = "Alpha", .display_name = "Main" }) orelse return error.TestUnexpectedResult;
    _ = app.session.takeEdited();

    character.set("name", "Alpha");
    character.set("display_name", "Main");
    try testing.expect(!app.session.takeEdited());

    character.set("display_name", null);
    try testing.expect(app.session.takeEdited());
    character.set("display_name", null);
    try testing.expect(!app.session.takeEdited());
}

test "a failed save keeps global edits unsaved, even once they match the running settings, until a save succeeds" {
    var app: TestApp = undefined;
    try app.init("{}", FAILING_HOST);
    defer app.deinit();
    app.session.global().set("disable_update_checks", false);
    try testing.expectError(error.SaveFailed, app.session.save());

    // As if App adopted the draft before its write failed.
    app.global_settings.disable_update_checks = false;
    try testing.expect(app.session.isDirty());

    app.session.app_host = SAVING_HOST;
    try app.session.save();
    try testing.expect(!app.session.isDirty());
}

test "discard puts back the saved profile and drops global edits" {
    var app: TestApp = undefined;
    try app.init("{}", SAVING_HOST);
    defer app.deinit();
    app.session.profile().child("thumbnail").set("width", 400);
    app.session.global().set("disable_update_checks", false);
    try testing.expect(app.session.isDirty());

    try app.session.discard();
    try testing.expect(!app.session.isDirty());
    try testing.expectEqual(app.store.saved.thumbnail.width, app.store.live.thumbnail.width);
    try testing.expect(app.session.global().get("disable_update_checks"));
}

test "display edits re-lay out every thumbnail, size edits only the spaces, and the wider layout wins" {
    try testing.expectEqual(LiveLayout.all, layoutFor(Config, "display"));
    try testing.expectEqual(LiveLayout.spaces, layoutFor(Config, "characters"));
    try testing.expectEqual(LiveLayout.spaces, layoutFor(config.Thumbnail, "width"));
    try testing.expectEqual(LiveLayout.none, layoutFor(config.Thumbnail, "show_live_preview"));
    try testing.expectEqual(LiveLayout.all, wider(.spaces, .all));
    try testing.expectEqual(LiveLayout.spaces, wider(.spaces, .none));
}

test "a new monitor setup joins the settings being edited, so their Save keeps it and nothing counts as changed" {
    var app: TestApp = undefined;
    try app.init("{}", SAVING_HOST);
    defer app.deinit();
    _ = try app.global_settings.addSetup(.{ .setup = .{ .value = 7 }, .name = "Desk", .monitors = &.{"NEC 1920x1200"} });
    try testing.expect(app.session.isDirty());
    app.session.addSetup(&app.global_settings.monitor_setups.items[0]);
    try testing.expect(!app.session.isDirty());

    app.session.global().remove("monitor_setups", 0);
    try testing.expect(app.session.isDirty());
    app.session.addSetup(&app.global_settings.monitor_setups.items[0]);
    try testing.expect(!app.session.isDirty());
}

test "copied places are an unsaved edit that Discard takes back" {
    var app: TestApp = undefined;
    try app.init(
        \\{"placesSetup": "0000000000000001", "thumbnail": {"width": 300}, "setupPlaces": [{"setup": "0000000000000002", "thumbnail": {"width": 200, "height": 100}}]}
    , SAVING_HOST);
    defer app.deinit();
    app.session.copyPlacesFrom(.{ .value = 3 });
    try testing.expect(!app.session.isDirty());
    app.session.copyPlacesFrom(.{ .value = 2 });
    try testing.expectEqual(200, app.store.live.thumbnail.width);
    try testing.expect(app.session.isDirty());
    try app.session.discard();
    try testing.expectEqual(300, app.store.live.thumbnail.width);
}

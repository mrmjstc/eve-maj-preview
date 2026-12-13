//! Registering hotkeys and gating each press, which then runs through App's Commands; suspending hotkeys is its own.
const std = @import("std");
const builtin = @import("builtin");
const mailbox_mod = @import("../platform/mailbox.zig");
const vk = @import("../platform/virtual_keys.zig");
const window_id = @import("../platform/window_id.zig");
const scout = @import("../clients/scout.zig");
const config_mod = @import("../config.zig");
const set = @import("../thumbnail/set.zig");
const keyboard_hook = @import("keyboard_hook.zig");
const hooks = @import("hooks.zig");
const hook_bindings = @import("hook_bindings.zig");
const grab_bindings = @import("grab_bindings.zig");
const bindings = @import("bindings.zig");
const plan_mod = @import("plan.zig");
const cycle_order = @import("cycle_order.zig");
const commands_mod = @import("commands.zig");
const events = @import("../events.zig");
const log = @import("../log.zig");

const HotkeyAction = bindings.HotkeyAction;
const ThumbnailSet = set.ThumbnailSet;
const WindowId = window_id.WindowId;
const Commands = commands_mod.Commands;
const Outcome = commands_mod.Outcome;
const slog = log.Scoped("hotkeys");

const KEY_NAME_SIZE = 32;

/// What the manager borrows from App, which outlives it and keeps these across the Save that recreates it.
pub const Borrowed = struct {
    store: *config_mod.ProfileStore,
    global_settings: *const config_mod.Global,
    /// Where the hooks post presses and the manager posts suspend changes.
    mailbox: mailbox_mod.Mailbox,
};

pub const HotkeyManager = struct {
    allocator: std.mem.Allocator,
    /// The saved copy: the bindings come from it, and their ids index its groups and characters; other settings read live().
    config: *const config_mod.Config,
    /// Borrowed; outlives the manager.
    store: *config_mod.ProfileStore,
    /// Borrowed; outlives the manager.
    global_settings: *const config_mod.Global,
    /// See Borrowed.mailbox.
    mailbox: mailbox_mod.Mailbox,
    hotkey_map: std.AutoHashMapUnmanaged(c_int, HotkeyAction),
    /// What the registered actions' index slices borrow from; null while none are registered.
    plan: ?plan_mod.Plan = null,
    /// The suspend hotkey itself stays live.
    are_hotkeys_suspended: bool = false,
    /// Whether the config dialog is recording a new hotkey; kept separate from are_hotkeys_suspended so the two don't clobber each other.
    is_dialog_suspended: bool = false,
    /// Whether a text box outside the config dialog has the keyboard.
    is_typing_suspended: bool = false,
    /// What syncFocusFilter last handed the hook thread; null until it first does, so a recreated manager sends it again.
    sent_focus_filter: ?hook_bindings.FocusFilter = null,
    /// Once per manager, since registerHotkeys runs again on every resume and only a Save changes the bindings.
    has_warned_conflicts: bool = false,

    /// Registers from the profile's saved copy, since bindings only change on Save.
    pub fn init(allocator: std.mem.Allocator, borrowed: Borrowed) HotkeyManager {
        return .{
            .allocator = allocator,
            .config = &borrowed.store.saved,
            .store = borrowed.store,
            .global_settings = borrowed.global_settings,
            .mailbox = borrowed.mailbox,
            .hotkey_map = .empty,
        };
    }

    /// The running copy, including the dialog's unsaved edits.
    pub fn live(self: *const HotkeyManager) *const config_mod.Config {
        return &self.store.live;
    }

    fn planSettings(self: *const HotkeyManager) plan_mod.Settings {
        return .{
            .characters = self.config.characters.items,
            .groups = self.config.hotkey_groups.items,
            .hotkeys = &self.config.hotkeys,
            .global = self.global_settings,
        };
    }

    /// For profiles the configuration window never refused, e.g. imports and hand edits.
    fn warnConflicts(self: *HotkeyManager) void {
        if (self.has_warned_conflicts) return;
        self.has_warned_conflicts = true;
        var arena: std.heap.ArenaAllocator = .init(self.allocator);
        defer arena.deinit();
        const found = plan_mod.conflicts(arena.allocator(), self.planSettings()) catch |err| {
            slog.warn("Failed to check the hotkeys for keys bound twice: {}", .{err});
            return;
        };
        var key_name_buffer: [KEY_NAME_SIZE]u8 = undefined;
        for (found) |combo| slog.warn("Hotkey {s} is bound to actions that can't share it, so only the first to register gets it", .{formatKeyName(combo, &key_name_buffer)});
    }

    fn formatKeyName(virtual_key: u32, buffer: *[KEY_NAME_SIZE]u8) []const u8 {
        var writer: std.Io.Writer = .fixed(buffer);
        vk.writeVirtualKey(&writer, virtual_key) catch |err| {
            slog.warn("Failed to format virtual key 0x{X}: {}", .{ virtual_key, err });
            // "VK" and at most 8 hex digits always fit.
            return std.mem.print(buffer, "VK{X}", .{virtual_key}) catch unreachable;
        };
        return writer.buffered();
    }

    /// Tracks the entry's action once if any key registers, since they all post one ID; logs each failure itself and returns how many failed.
    fn registerKeys(self: *HotkeyManager, entry: plan_mod.Entry) usize {
        var key_name_buffer: [KEY_NAME_SIZE]u8 = undefined;
        var registered: config_mod.KeyList = .empty;
        for (entry.keys.slice()) |virtual_key| {
            hooks.register(self.mailbox, virtual_key, entry.id) catch |err| {
                slog.err("Failed to register hotkey {s} ({s}): {}", .{ formatKeyName(virtual_key, &key_name_buffer), entry.description, err });
                continue;
            };
            _ = registered.append(virtual_key);
            slog.debug("Registered hotkey: {s} -> {s}", .{ formatKeyName(virtual_key, &key_name_buffer), entry.description });
        }
        if (registered.isEmpty()) return entry.keys.len;

        self.hotkey_map.put(self.allocator, entry.id, entry.action) catch |err| {
            slog.err("Failed to track hotkey ({s}): {}", .{ entry.description, err });
            for (registered.slice()) |virtual_key| hooks.unregister(virtual_key);
            return entry.keys.len;
        };
        return entry.keys.len - registered.len;
    }

    /// Replaces whatever is registered, so resuming restores exactly the saved bindings.
    pub fn registerHotkeys(self: *HotkeyManager) !void {
        hooks.hold();
        defer hooks.releaseHold();
        self.unregisterAll();
        hooks.setExactModifiers(self.config.hotkeys.exact_hotkey_modifiers);

        var built = try plan_mod.build(self.allocator, self.planSettings());
        if (built.isEmpty()) {
            built.deinit();
            slog.debug("No hotkeys configured", .{});
            return;
        }
        self.plan = built;
        const planned = &self.plan.?;
        self.warnConflicts();

        const counts = planned.counts;
        slog.debug("Registering hotkeys: {} group(s), {} global action(s), {} per-character hotkey(s), {} profile-switch hotkey(s), {} app hotkey(s), {} url hotkey(s)", .{ counts.groups, counts.globals, counts.character_combos, counts.profile_switches, counts.apps, counts.urls });

        var failed_count: usize = 0;
        for (planned.overflows.items) |overflow| {
            slog.err("Failed to register hotkey group '{s}' {s}: too many group cycle keys", .{ overflow.group_name, cycle_order.directionName(overflow.is_forward) });
            failed_count += 1;
        }
        for (planned.entries.items) |entry| failed_count += self.registerKeys(entry);

        const success_count: usize = self.hotkey_map.count();
        if (failed_count > 0) {
            if (success_count == 0) {
                slog.err("Failed to register any hotkeys ({} key(s) failed), so none will work", .{failed_count});
                self.unregisterAll();
                return error.RegisterHotkeysFailed;
            }
            // The hotkeys that did register stay live.
            slog.warn("Failed to register {} key(s); the other {} hotkey(s) still work", .{ failed_count, success_count });
            return error.RegisterHotkeysFailed;
        }

        slog.debug("Successfully registered all {} hotkey(s)", .{success_count});
    }

    pub fn unregisterAll(self: *HotkeyManager) void {
        hooks.unregisterAll();
        slog.debug("Unregistering {} hotkey(s)", .{self.hotkey_map.count()});
        self.hotkey_map.clearRetainingCapacity();
        if (self.plan) |*planned| planned.deinit();
        self.plan = null;
    }

    /// Runs a press through `commands` once it passes the gate.
    pub fn handleHotkeyPress(self: *HotkeyManager, press: events.HotkeyPress, commands: *const Commands, thumbnail_set: ?*ThumbnailSet) Outcome {
        const hotkey_id = press.id;
        const action = self.hotkey_map.getPtr(hotkey_id) orelse {
            slog.warn("Received unknown hotkey ID: {}", .{hotkey_id});
            return .none;
        };

        const verdict = plan_mod.pressVerdict(.{
            .is_repeat = press.is_repeat,
            .allows_repeat = self.live().hotkeys.allow_hotkey_auto_repeat,
            .is_suspend_key = action.* == .suspend_hotkeys,
            .are_hotkeys_suspended = self.are_hotkeys_suspended,
            .is_dialog_recording = self.is_dialog_suspended,
            .requires_eve_focus = self.live().hotkeys.require_eve_focus,
            // Checked again after the hook's check, since focus can move before this message arrives.
            .has_eve_focus = commands.foregroundEveWindow() != null,
        });
        switch (verdict) {
            .run => return commands.run(action, thumbnail_set),
            .toggle_suspend => self.toggleSuspend(),
            .ignore_repeat => slog.debug("Hotkey {} ignored - key-repeat re-fire while held", .{hotkey_id}),
            .ignore_suspended => slog.debug("Hotkey {} ignored - hotkeys suspended", .{hotkey_id}),
            .ignore_recording => slog.debug("Hotkey {} ignored - config dialog is recording a new hotkey", .{hotkey_id}),
            .ignore_unfocused => slog.debug("Hotkey {} ignored - EVE window not in focus", .{hotkey_id}),
        }
        return .none;
    }

    /// Per tick, and on X11 at each focus change, so keys reach other apps while hotkeys need EVE in front.
    pub fn syncFocusFilter(self: *HotkeyManager, windows: []const scout.EveWindow) void {
        if (builtin.os.tag != .windows) {
            grab_bindings.setWithdrawn(self.live().hotkeys.require_eve_focus and !isAnyFocused(windows), bindings.globalId(.suspend_hotkeys));
            return;
        }
        var filter: hook_bindings.FocusFilter = .{
            .is_required = self.live().hotkeys.require_eve_focus,
            .exempt_id = bindings.globalId(.suspend_hotkeys),
        };
        const is_complete = for (windows) |eve_window| {
            if (!filter.add(eve_window.window.toHwnd())) break false;
        } else true;
        if (self.sent_focus_filter) |*sent| {
            if (sent.eql(&filter)) return;
        }
        if (!is_complete) slog.warn("Failed to pass every window to the require-EVE-focus check: over {} tracked, so hotkeys pass through in the rest", .{filter.window_count});
        if (hook_bindings.setFocusFilter(filter)) self.sent_focus_filter = filter;
    }

    /// For the suspend hotkey's own press, the tray and a protocol link.
    pub fn toggleSuspend(self: *HotkeyManager) void {
        self.are_hotkeys_suspended = !self.are_hotkeys_suspended;
        const state = if (self.are_hotkeys_suspended) "suspended" else "resumed";
        slog.info("Hotkeys {s}", .{state});

        if (self.are_hotkeys_suspended) {
            hooks.hold();
            defer hooks.releaseHold();
            // Unbound, since the hooks would otherwise keep swallowing these keys system-wide.
            self.unregisterAll();
            // Pressing it again must still be able to resume everything else.
            if (plan_mod.globalEntry(self.planSettings(), bindings.SUSPEND_BINDING)) |entry| _ = self.registerKeys(entry);
        } else {
            self.registerHotkeys() catch |err| {
                slog.err("Failed to re-register hotkeys after resuming: {}", .{err});
            };
        }
        events.AppEvent.post(.hotkeys_state_changed, self.mailbox) catch |err| {
            slog.warn("Failed to show that hotkeys were {s}: {}", .{ state, err });
        };
    }

    pub fn areHotkeysSuspended(self: *const HotkeyManager) bool {
        return self.are_hotkeys_suspended;
    }

    /// Unbinds rather than gates, since the hooks would otherwise swallow the key the dialog is recording.
    pub fn dialogSuspendHotkeys(self: *HotkeyManager) void {
        if (self.is_dialog_suspended) return;
        slog.debug("Config dialog is recording a hotkey - unregistering live hotkeys", .{});
        self.is_dialog_suspended = true;
        // Armed first, so the keyboard hook stays installed and keeps the presses still held; X11 has no hook, as the dialog reads its own keys.
        if (builtin.os.tag == .windows) keyboard_hook.armKeyCapture(self.mailbox);
        self.unregisterAll();
    }

    /// Re-registers from the same in-memory config unregisterAll left untouched, so this restores exactly what was live before.
    pub fn dialogResumeHotkeys(self: *HotkeyManager) void {
        if (!self.is_dialog_suspended) return;
        slog.debug("Config dialog finished recording - re-registering hotkeys", .{});
        self.is_dialog_suspended = false;
        self.registerHotkeys() catch |err| {
            slog.err("Failed to re-register hotkeys after dialog recording: {}", .{err});
        };
        // Disarmed after, so the keyboard hook stays installed throughout.
        if (builtin.os.tag == .windows) keyboard_hook.disarmKeyCapture();
    }

    /// Unbinds rather than gates, since the hooks would otherwise swallow the letters typed; hotkeys already suspended stay as they are.
    pub fn typingSuspendHotkeys(self: *HotkeyManager) void {
        if (self.are_hotkeys_suspended or self.is_dialog_suspended or self.is_typing_suspended) return;
        self.is_typing_suspended = true;
        self.unregisterAll();
    }

    pub fn typingResumeHotkeys(self: *HotkeyManager) void {
        if (!self.is_typing_suspended) return;
        self.is_typing_suspended = false;
        self.registerHotkeys() catch |err| {
            slog.err("Failed to re-register hotkeys after typing: {}", .{err});
        };
    }

    /// Moves the per-character hotkeys' cursors onto a manually focused character, after Commands moved the rest.
    pub fn syncCharacterCursors(self: *HotkeyManager, character_name: []const u8) void {
        const characters = self.config.characters.items;
        var actions = self.hotkey_map.valueIterator();
        while (actions.next()) |action| {
            if (action.* != .activate_character) continue;
            const group = &action.activate_character;
            for (group.character_indices, 0..) |character_index, member_index| {
                if (character_index < characters.len and std.mem.eql(u8, characters[character_index].name, character_name)) {
                    group.current_index = member_index;
                    break;
                }
            }
        }
    }

    pub fn deinit(self: *HotkeyManager) void {
        self.unregisterAll();
        self.hotkey_map.deinit(self.allocator);
    }
};

/// Whether the window in front is one of `windows`.
fn isAnyFocused(windows: []const scout.EveWindow) bool {
    const foreground = WindowId.foreground() orelse return false;
    for (windows) |eve_window| {
        if (eve_window.window == foreground) return true;
    }
    return false;
}

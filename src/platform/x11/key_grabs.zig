//! Global hotkeys on X11: each bound combo is grabbed on the root window, so its presses come to the app instead of the focused window.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const keysyms = @import("keysyms.zig");
const vk = @import("../virtual_keys.zig");

const Connection = connection_mod.Connection;

/// Caps Lock and Num Lock each change the modifier state, so every grab is repeated under each combination of them.
const LOCK_VARIANTS = [_]c_uint{ 0, xlib.LockMask, xlib.Mod2Mask, xlib.LockMask | xlib.Mod2Mask };
/// Every set of the MOD_ flags, which take the low bits.
const MODIFIER_COMBINATION_COUNT = (vk.MOD_ALT | vk.MOD_CONTROL | vk.MOD_SHIFT | vk.MOD_WIN) + 1;
/// Windows' MOD_ flags and the X modifier each stands for.
const MODIFIER_MASKS = [_]struct { flag: u32, mask: c_uint }{
    .{ .flag = vk.MOD_SHIFT, .mask = xlib.ShiftMask },
    .{ .flag = vk.MOD_CONTROL, .mask = xlib.ControlMask },
    .{ .flag = vk.MOD_ALT, .mask = xlib.Mod1Mask },
    .{ .flag = vk.MOD_WIN, .mask = xlib.Mod4Mask },
};

pub const KeyPress = struct {
    vk_code: u32,
    /// MOD_ flags held with it.
    modifiers: u32,
    is_repeat: bool,
};

pub const GrabOptions = struct {
    /// Grabs the key under every modifier combo no other app holds, as a bare key's binding fires whatever else is held.
    any_modifier: bool = false,
};

const Grab = struct {
    combined_vk: u32,
    keycode: xlib.KeyCode,
    any_modifier: bool,
};

/// Main thread only.
pub const KeyGrabs = struct {
    /// Searched linearly: there are only ever a few dozen.
    grabs: std.ArrayList(Grab) = .empty,
    /// Keys pressed and not yet released, so a held key's next press reads as a repeat.
    held: [256]bool = @splat(false),

    pub fn deinit(self: *KeyGrabs, allocator: std.mem.Allocator, connection: *const Connection) void {
        self.releaseAll(connection);
        self.grabs.deinit(allocator);
    }

    /// error.UnsupportedKey for a key with no keysym, error.AlreadyGrabbed when another app holds the combo itself.
    pub fn grab(self: *KeyGrabs, allocator: std.mem.Allocator, connection: *const Connection, combined_vk: u32, options: GrabOptions) !void {
        const keysym = keysyms.forVk(vk.extractVk(combined_vk)) orelse return error.UnsupportedKey;
        const keycode = xlib.XKeysymToKeycode(connection.display, keysym);
        if (keycode == 0) return error.MissingKeycode;
        const entry: Grab = .{ .combined_vk = combined_vk, .keycode = keycode, .any_modifier = options.any_modifier };
        try self.grabs.ensureUnusedCapacity(allocator, 1);
        const modifiers = vk.extractModifiers(combined_vk);
        if (grabUnder(connection, keycode, modifiers)) |error_code| {
            ungrab(connection, entry);
            return if (error_code == xlib.BadAccess) error.AlreadyGrabbed else error.GrabKeyFailed;
        }
        if (options.any_modifier) {
            // Not one grab under any modifier, which fails when another app holds any combo with the key, as window managers do.
            for (0..MODIFIER_COMBINATION_COUNT) |combination| {
                if (combination == modifiers) continue;
                _ = grabUnder(connection, keycode, @intCast(combination));
            }
        }
        self.grabs.appendAssumeCapacity(entry);
    }

    pub fn release(self: *KeyGrabs, connection: *const Connection, combined_vk: u32) void {
        for (self.grabs.items, 0..) |entry, index| {
            if (entry.combined_vk != combined_vk) continue;
            ungrab(connection, entry);
            _ = self.grabs.swapRemove(index);
            return;
        }
    }

    pub fn releaseAll(self: *KeyGrabs, connection: *const Connection) void {
        for (self.grabs.items) |entry| ungrab(connection, entry);
        self.grabs.clearRetainingCapacity();
        self.held = @splat(false);
    }

    /// Null for anything but a grabbed key's press; a release is noted, so the key's next press isn't a repeat.
    pub fn decode(self: *KeyGrabs, event: *const xlib.XEvent) ?KeyPress {
        if (event.type != xlib.KeyPress and event.type != xlib.KeyRelease) return null;
        const keycode: u8 = std.math.cast(u8, event.xkey.keycode) orelse return null;
        if (event.type == xlib.KeyRelease) {
            self.held[keycode] = false;
            return null;
        }
        const vk_code = self.vkFor(keycode) orelse return null;
        defer self.held[keycode] = true;
        return .{ .vk_code = vk_code, .modifiers = modifiersOf(event.xkey.state), .is_repeat = self.held[keycode] };
    }

    fn vkFor(self: *const KeyGrabs, keycode: xlib.KeyCode) ?u32 {
        for (self.grabs.items) |entry| {
            if (entry.keycode == keycode) return vk.extractVk(entry.combined_vk);
        }
        return null;
    }
};

/// The first error the server reports for the grabs, or null once they all hold.
fn grabUnder(connection: *const Connection, keycode: xlib.KeyCode, modifiers: u32) ?u8 {
    const mask = maskOf(modifiers);
    for (LOCK_VARIANTS) |lock| _ = xlib.XGrabKey(connection.display, keycode, mask | lock, connection.root, 0, xlib.GrabModeAsync, xlib.GrabModeAsync);
    return connection.syncErrorCode();
}

/// Releases every combo `entry` may hold; the server ignores those another app holds instead.
fn ungrab(connection: *const Connection, entry: Grab) void {
    if (!entry.any_modifier) return ungrabUnder(connection, entry.keycode, vk.extractModifiers(entry.combined_vk));
    for (0..MODIFIER_COMBINATION_COUNT) |combination| ungrabUnder(connection, entry.keycode, @intCast(combination));
}

fn ungrabUnder(connection: *const Connection, keycode: xlib.KeyCode, modifiers: u32) void {
    const mask = maskOf(modifiers);
    for (LOCK_VARIANTS) |lock| _ = xlib.XUngrabKey(connection.display, keycode, mask | lock, connection.root);
}

fn maskOf(modifiers: u32) c_uint {
    var mask: c_uint = 0;
    for (MODIFIER_MASKS) |pair| {
        if (modifiers & pair.flag != 0) mask |= pair.mask;
    }
    return mask;
}

fn modifiersOf(state: c_uint) u32 {
    var modifiers: u32 = 0;
    for (MODIFIER_MASKS) |pair| {
        if (state & pair.mask != 0) modifiers |= pair.flag;
    }
    return modifiers;
}

//! Global hotkeys on X11: each bound combo's key, both keys of a bare modifier, or its mouse button is grabbed on the root window, so its presses come to the app instead of the focused window.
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
/// Windows' MOD_ flags, the X modifier each stands for, and the generic code of its keys.
const MODIFIER_MASKS = [_]struct { flag: u32, mask: c_uint, vk_code: u32 }{
    .{ .flag = vk.MOD_SHIFT, .mask = xlib.ShiftMask, .vk_code = vk.VK_SHIFT },
    .{ .flag = vk.MOD_CONTROL, .mask = xlib.ControlMask, .vk_code = vk.VK_CONTROL },
    .{ .flag = vk.MOD_ALT, .mask = xlib.Mod1Mask, .vk_code = vk.VK_MENU },
    .{ .flag = vk.MOD_WIN, .mask = xlib.Mod4Mask, .vk_code = vk.VK_LWIN },
};
/// A bare modifier has a key each side.
const MAX_INPUTS_PER_COMBO = 2;
const BUTTON_EVENT_MASK: c_uint = @intCast(xlib.ButtonPressMask | xlib.ButtonReleaseMask);

pub const KeyPress = struct {
    vk_code: u32,
    /// MOD_ flags held with it; a bare modifier's leaves out its own, as Windows' hook does.
    modifiers: u32,
    is_repeat: bool,
    /// A bare modifier's, whose grab passOnKeyboard should end.
    is_modifier: bool,
};

pub const GrabOptions = struct {
    /// Grabs the combo under every modifier combo no other app holds, as a bare key's binding fires whatever else is held.
    any_modifier: bool = false,
};

/// What a grab holds on the root window.
const Input = union(enum) {
    key: xlib.KeyCode,
    button: c_uint,
};

const Grab = struct {
    combined_vk: u32,
    input: Input,
    any_modifier: bool,
};

/// Main thread only.
pub const KeyGrabs = struct {
    /// One per key or button, so a bare modifier has two; searched linearly, as there are only ever a few dozen.
    grabs: std.ArrayList(Grab) = .empty,
    /// Keys pressed and not yet released, so a held key's next press reads as a repeat.
    held: [256]bool = @splat(false),

    pub fn deinit(self: *KeyGrabs, allocator: std.mem.Allocator, connection: *const Connection) void {
        self.releaseAll(connection);
        self.grabs.deinit(allocator);
    }

    /// error.UnsupportedKey for a key with no keysym, error.AlreadyGrabbed when another app holds the combo itself.
    pub fn grab(self: *KeyGrabs, allocator: std.mem.Allocator, connection: *const Connection, combined_vk: u32, options: GrabOptions) !void {
        var inputs_buffer: [MAX_INPUTS_PER_COMBO]Input = undefined;
        const inputs = try inputsFor(connection, vk.extractVk(combined_vk), &inputs_buffer);
        try self.grabs.ensureUnusedCapacity(allocator, inputs.len);
        const modifiers = vk.extractModifiers(combined_vk);
        for (inputs, 0..) |input, index| {
            if (grabUnder(connection, input, modifiers)) |error_code| {
                for (inputs[0 .. index + 1]) |taken| self.ungrab(connection, .{ .combined_vk = combined_vk, .input = taken, .any_modifier = options.any_modifier });
                return if (error_code == xlib.BadAccess) error.AlreadyGrabbed else error.GrabFailed;
            }
            if (!options.any_modifier) continue;
            // Not one grab under any modifier, which fails when another app holds any combo with the key, as window managers do.
            for (0..MODIFIER_COMBINATION_COUNT) |combination| {
                if (combination == modifiers) continue;
                _ = grabUnder(connection, input, @intCast(combination));
            }
        }
        for (inputs) |input| self.grabs.appendAssumeCapacity(.{ .combined_vk = combined_vk, .input = input, .any_modifier = options.any_modifier });
    }

    pub fn release(self: *KeyGrabs, connection: *const Connection, combined_vk: u32) void {
        var index: usize = 0;
        while (index < self.grabs.items.len) {
            if (self.grabs.items[index].combined_vk != combined_vk) {
                index += 1;
                continue;
            }
            const entry = self.grabs.swapRemove(index);
            self.ungrab(connection, entry);
            // Its release may now go to another window, so its next press isn't a repeat.
            switch (entry.input) {
                .key => |keycode| self.held[keycode] = false,
                .button => {},
            }
        }
    }

    pub fn releaseAll(self: *KeyGrabs, connection: *const Connection) void {
        while (self.grabs.pop()) |entry| self.ungrab(connection, entry);
        self.held = @splat(false);
    }

    /// Null for anything but a grabbed key's or button's press; a key's release is noted, so its next press isn't a repeat.
    pub fn decode(self: *KeyGrabs, event: *const xlib.XEvent) ?KeyPress {
        switch (event.type) {
            xlib.KeyPress, xlib.KeyRelease => {},
            xlib.ButtonPress => {
                const button = &event.xbutton;
                if (!self.holds(.{ .button = button.button })) return null;
                const vk_code = keysyms.vkForButton(button.button) orelse return null;
                return .{ .vk_code = vk_code, .modifiers = modifiersOf(button.state), .is_repeat = false, .is_modifier = false };
            },
            else => return null,
        }
        const keycode: u8 = std.math.cast(u8, event.xkey.keycode) orelse return null;
        if (event.type == xlib.KeyRelease) {
            self.held[keycode] = false;
            return null;
        }
        const vk_code = self.vkFor(keycode) orelse return null;
        // A modifier doesn't repeat, and its release goes to the focused window once passOnKeyboard ends the grab.
        if (ownFlag(vk_code)) |flag| return .{ .vk_code = vk_code, .modifiers = modifiersOf(event.xkey.state) & ~flag, .is_repeat = false, .is_modifier = true };
        defer self.held[keycode] = true;
        return .{ .vk_code = vk_code, .modifiers = modifiersOf(event.xkey.state), .is_repeat = self.held[keycode], .is_modifier = false };
    }

    pub fn isAnyHeld(self: *const KeyGrabs) bool {
        return std.mem.findScalar(bool, &self.held, true) != null;
    }

    /// Forgets the held keys the X server says are up, as XWayland sends a key's release to the window its press focused; whether any is still held.
    pub fn forgetReleased(self: *KeyGrabs, connection: *const Connection) bool {
        var keymap: [32]u8 = undefined;
        _ = xlib.XQueryKeymap(connection.display, &keymap);
        var is_any_held = false;
        for (&self.held, 0..) |*is_held, keycode| {
            if (!is_held.*) continue;
            is_held.* = keymap[keycode / 8] & (@as(u8, 1) << @intCast(keycode % 8)) != 0;
            is_any_held = is_any_held or is_held.*;
        }
        return is_any_held;
    }

    /// Releases every combo `entry` may hold but those a remaining entry needs; `entry` itself must be out of the list.
    fn ungrab(self: *const KeyGrabs, connection: *const Connection, entry: Grab) void {
        const own_modifiers = vk.extractModifiers(entry.combined_vk);
        for (0..MODIFIER_COMBINATION_COUNT) |combination| {
            const modifiers: u32 = @intCast(combination);
            if (!entry.any_modifier and modifiers != own_modifiers) continue;
            // The server ignores the release of a combo another app holds.
            if (!self.needs(entry.input, modifiers)) ungrabUnder(connection, entry.input, modifiers);
        }
    }

    fn needs(self: *const KeyGrabs, input: Input, modifiers: u32) bool {
        for (self.grabs.items) |entry| {
            if (!std.meta.eql(entry.input, input)) continue;
            if (entry.any_modifier or vk.extractModifiers(entry.combined_vk) == modifiers) return true;
        }
        return false;
    }

    fn holds(self: *const KeyGrabs, input: Input) bool {
        for (self.grabs.items) |entry| {
            if (std.meta.eql(entry.input, input)) return true;
        }
        return false;
    }

    fn vkFor(self: *const KeyGrabs, keycode: xlib.KeyCode) ?u32 {
        for (self.grabs.items) |entry| {
            switch (entry.input) {
                .key => |grabbed| if (grabbed == keycode) return vk.extractVk(entry.combined_vk),
                .button => {},
            }
        }
        return null;
    }
};

/// After a bare modifier's press: the keys typed while it's held go to the focused window with it held, rather than to the grab.
pub fn passOnKeyboard(connection: *const Connection) void {
    _ = xlib.XUngrabKeyboard(connection.display, xlib.CurrentTime);
}

/// Fills `buffer` with what `vk_code` is grabbed by: its button, both of a modifier's keys, or its key.
fn inputsFor(connection: *const Connection, vk_code: u32, buffer: *[MAX_INPUTS_PER_COMBO]Input) ![]const Input {
    if (keysyms.buttonForVk(vk_code)) |button| {
        buffer[0] = .{ .button = button };
        return buffer[0..1];
    }
    var keysym_buffer: [MAX_INPUTS_PER_COMBO]u32 = undefined;
    const keysym_list: []const u32 = if (keysyms.forModifierVk(vk_code)) |sides| blk: {
        keysym_buffer = sides;
        break :blk &keysym_buffer;
    } else &.{keysyms.forVk(vk_code) orelse return error.UnsupportedKey};
    var input_count: usize = 0;
    for (keysym_list) |keysym| {
        const keycode = xlib.XKeysymToKeycode(connection.display, keysym);
        // A layout may lack one side, such as a right Super key.
        if (keycode == 0) continue;
        buffer[input_count] = .{ .key = keycode };
        input_count += 1;
    }
    if (input_count == 0) return error.MissingKeycode;
    return buffer[0..input_count];
}

/// The first error the server reports for the grabs, or null once they all hold.
fn grabUnder(connection: *const Connection, input: Input, modifiers: u32) ?u8 {
    const mask = maskOf(modifiers);
    for (LOCK_VARIANTS) |lock| switch (input) {
        .key => |keycode| _ = xlib.XGrabKey(connection.display, keycode, mask | lock, connection.root, 0, xlib.GrabModeAsync, xlib.GrabModeAsync),
        .button => |button| _ = xlib.XGrabButton(connection.display, button, mask | lock, connection.root, 0, BUTTON_EVENT_MASK, xlib.GrabModeAsync, xlib.GrabModeAsync, xlib.None, xlib.None),
    };
    return connection.syncErrorCode();
}

fn ungrabUnder(connection: *const Connection, input: Input, modifiers: u32) void {
    const mask = maskOf(modifiers);
    for (LOCK_VARIANTS) |lock| switch (input) {
        .key => |keycode| _ = xlib.XUngrabKey(connection.display, keycode, mask | lock, connection.root),
        .button => |button| _ = xlib.XUngrabButton(connection.display, button, mask | lock, connection.root),
    };
}

fn maskOf(modifiers: u32) c_uint {
    var mask: c_uint = 0;
    for (MODIFIER_MASKS) |pair| {
        if (modifiers & pair.flag != 0) mask |= pair.mask;
    }
    return mask;
}

/// A bare modifier's own MOD_ flag; null for any other code.
fn ownFlag(vk_code: u32) ?u32 {
    for (MODIFIER_MASKS) |pair| {
        if (pair.vk_code == vk_code) return pair.flag;
    }
    return null;
}

fn modifiersOf(state: c_uint) u32 {
    var modifiers: u32 = 0;
    for (MODIFIER_MASKS) |pair| {
        if (state & pair.mask != 0) modifiers |= pair.flag;
    }
    return modifiers;
}

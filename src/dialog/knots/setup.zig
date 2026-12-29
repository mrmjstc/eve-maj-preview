//! Guided setup for new users: import, Log Monitoring, a first hotkey group, placing thumbnails, then trying the group's key; main thread only.
const std = @import("std");
const ui = @import("ui");
const config = @import("../../config.zig");
const key_list = @import("../../config/key_list.zig");
const spaces = @import("../../layout/spaces.zig");
const glyphs = @import("glyphs.zig");
const hotkey = @import("hotkey.zig");
const positions = @import("positions.zig");
const style = @import("style.zig");
const widgets = @import("widgets.zig");
const import_dialog = @import("import_dialog.zig");
const hotkey_groups = @import("tabs/hotkey_groups.zig");
const lang = @import("../../lang/lang.zig");
const window_mod = @import("window.zig");
const log = @import("../../log.zig");

const Rect = ui.component.Rect;
const Text = ui.component.Text;
const Button = ui.component.Button;
const TextInput = ui.component.TextInput;
const Canvas = ui.component.Canvas;
const KeyList = key_list.KeyList;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const MODAL_KEY: ui.Key = .str("knots.setup");
const ACTIONS_KEY: ui.Key = .str("knots.setup.actions");
const NAME_KEY: ui.Key = .str("knots.setup.name");
const ADD_MEMBER_KEY: ui.Key = .str("knots.setup.add_member");
const MEMBER_KEY: ui.Key = .str("knots.setup.member");

pub const Step = enum {
    welcome,
    log_monitoring,
    hotkey_group,
    placement,
    try_it,

    /// Welcome introduces the steps rather than being one.
    const count = std.enums.values(Step).len - 1;

    fn title(self: Step) []const u8 {
        return switch (self) {
            .welcome => "Welcome",
            .log_monitoring => "Log Monitoring",
            .hotkey_group => "Your First Hotkey Group",
            .placement => "Place Your Thumbnails",
            .try_it => "Try It",
        };
    }

    /// Counting from 1; null for Welcome.
    fn number(self: Step) ?usize {
        return if (self == .welcome) null else @backingInt(self);
    }
};

/// What setup has chosen so far; nothing reaches the settings until finish writes it there.
const Draft = struct {
    is_log_monitoring_on: bool = false,
    shows_system_name: bool = false,
    shows_incoming_dps: bool = false,
    shows_outgoing_dps: bool = false,
    shows_mining: bool = false,
    shows_bounty: bool = false,
    /// Owned; freed in deinit.
    name: std.ArrayList(u8) = .empty,
    /// Owned, each name too; freed in deinit.
    characters: std.ArrayList([]const u8) = .empty,
    /// The name typed into the add box; owned, freed in deinit.
    new_member: std.ArrayList(u8) = .empty,
    forward_key: KeyList = .empty,
    backward_key: KeyList = .empty,

    fn deinit(self: *Draft, allocator: std.mem.Allocator) void {
        self.name.deinit(allocator);
        for (self.characters.items) |name| allocator.free(name);
        self.characters.deinit(allocator);
        self.new_member.deinit(allocator);
    }

    fn hasGroup(self: *const Draft) bool {
        return self.name.items.len > 0 or self.characters.items.len > 0 or !self.forward_key.isEmpty() or !self.backward_key.isEmpty();
    }
};

/// Hands the hotkey recorder one of the draft's keys, in place of a session.Ref.
const DraftKeys = struct {
    draft: *Draft,
    index: usize = 0,

    pub fn get(self: DraftKeys, comptime field: []const u8) KeyList {
        return @field(self.draft, field);
    }

    pub fn set(self: DraftKeys, comptime field: []const u8, value: KeyList) void {
        @field(self.draft, field) = value;
    }
};

/// Reset each time the window opens.
pub const State = struct {
    is_open: bool = false,
    step: Step = .welcome,
    draft: Draft = .{},
    /// Hidden behind Import Settings, coming back if it's cancelled.
    is_waiting_for_import: bool = false,
    /// Try It's key, as finish saved it.
    finished_key: KeyList = .empty,

    pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
        self.draft.deinit(allocator);
        self.* = .{};
    }
};

/// Opens setup at `step`, from the Overview's Get Started, starting from the settings as they are.
pub fn open(window: *Window, step: Step) void {
    window.setup.deinit(window.allocator);
    const thumbnail = &window.session.profile().target.thumbnail;
    window.setup = .{ .is_open = true, .step = step, .draft = .{
        .is_log_monitoring_on = window.session.global().target.chatlog.enabled,
        .shows_system_name = thumbnail.system_name_text.shown,
        .shows_incoming_dps = thumbnail.combat_text.incoming.shown,
        .shows_outgoing_dps = thumbnail.combat_text.outgoing.shown,
        .shows_mining = thumbnail.mining_text.shown,
        .shows_bounty = thumbnail.bounty_text.shown,
    } };
}

/// Thumbnails count as placed once a thumbnail space is active, or once one has been dragged and so has a saved position.
pub fn isPlaced(profile: *const config.Config) bool {
    if (spaces.anyActive(profile)) return true;
    for (profile.characters.items) |character| {
        if (character.position != null) return true;
    }
    return false;
}

pub fn show(window: *Window, context: *ui.Frame) !void {
    const state = &window.setup;
    // A drag sends the window no message, so the placement step looks again on a timer.
    window.host.watch(state.is_open and state.step == .placement);
    if (state.is_waiting_for_import and !window.import_dialog.is_open) {
        state.is_waiting_for_import = false;
        // Read before import_dialog.show clears it, the frame after it closes.
        state.is_open = window.import_dialog.summary == null;
    }
    if (!state.is_open) return;
    const was_aligned = window.widgets.useAlignedRows(true);
    defer _ = window.widgets.useAlignedRows(was_aligned);
    const dialog = try widgets.openModal(context, MODAL_KEY, &state.is_open, try modalStyle(context), lang.text(state.step.title()));
    const scroll = try window.widgets.openModalScroll(context, MODAL_KEY, .str("knots.setup.scroll"), ACTIONS_KEY);
    switch (state.step) {
        .welcome => try welcome(window, context),
        .log_monitoring => try logMonitoring(window, context),
        .hotkey_group => try hotkeyGroup(window, context),
        .placement => try placement(window, context),
        .try_it => try tryIt(window, context),
    }
    try scroll.close(context);
    try actions(window, context);
    // After the buttons, so the list of names is drawn over them.
    if (state.step == .hotkey_group) try suggestClients(window, context, &state.draft);
    try dialog.close(context);
}

/// style.modal_notes, widened on every step alike to fit the longest step's buttons in the chosen language.
fn modalStyle(context: *ui.Frame) !*const ui.Style {
    const modal_padding = comptime style.modal_notes.padding.?;
    const button_padding = comptime style.plain_button.padding.?;
    const gap = comptime style.modal_actions.gap.?;
    var needed = modal_padding.left() + try widgets.textWidth(context, try positionText(context, comptime Step.placement.number().?), &style.modal_text_inline) + gap + modal_padding.right();
    for ([_][]const u8{ "Skip Setup", "Back", "Save and Try It" }) |label| {
        needed += gap + button_padding.left() + try widgets.textWidth(context, lang.text(label), &style.button_text) + button_padding.right();
    }
    return widgets.withWidth(context, &style.modal_notes, @max(style.MODAL_WIDE_WIDTH, @ceil(needed)));
}

fn positionText(context: *ui.Frame, number: usize) ![]const u8 {
    return lang.format(context.arena(), "Step {n} of {total}", .{ .n = number, .total = Step.count });
}

fn welcome(window: *Window, context: *ui.Frame) !void {
    try modalText(context, .src(@src()), "A few steps get you switching between your characters with one key. Everything here can be changed later in the tabs.");
    try modalText(context, .src(@src()), "Coming from EVE-O Preview, EVE-X Preview or EVE-APM? Import your settings instead.");
    const row = Rect{ .key = .src(@src()), .style = &style.setup_buttons };
    _ = try row.open(context);
    if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Import Settings"), .style = &style.outline_button })).clicked) {
        window.setup.is_open = false;
        window.setup.is_waiting_for_import = true;
        import_dialog.open(window);
    }
    try row.close(context);
}

fn logMonitoring(window: *Window, context: *ui.Frame) !void {
    const draft = &window.setup.draft;
    try modalText(context, .src(@src()), "Reads EVE's chat and game logs to show each character's system, and to alert you to things like fleet invites and incoming damage. It only reads files on this PC.");
    _ = try window.widgets.checkbox(context, .src(@src()), "Enable Log Monitoring", &draft.is_log_monitoring_on);
    if (!draft.is_log_monitoring_on) return;
    try modalText(context, .src(@src()), "Show on thumbnails:");
    _ = try window.widgets.checkbox(context, .src(@src()), "System Name", &draft.shows_system_name);
    _ = try window.widgets.checkbox(context, .src(@src()), "Incoming DPS", &draft.shows_incoming_dps);
    _ = try window.widgets.checkbox(context, .src(@src()), "Outgoing DPS", &draft.shows_outgoing_dps);
    _ = try window.widgets.checkbox(context, .src(@src()), "Mining Rate", &draft.shows_mining);
    _ = try window.widgets.checkbox(context, .src(@src()), "Bounty Rate", &draft.shows_bounty);
}

fn hotkeyGroup(window: *Window, context: *ui.Frame) !void {
    const draft = &window.setup.draft;
    try modalText(context, .src(@src()), "List the characters to cycle through, then press the key that switches to the next one.");
    const name_row = try window.widgets.openModalRow(context, .src(@src()), "Group Name");
    const placeholder = try lang.format(context.arena(), hotkey_groups.UNNAMED_GROUP_FORMAT, .{ .n = window.session.profile().target.hotkey_groups.items.len + 1 });
    try context.e(TextInput{ .key = NAME_KEY, .buf = &draft.name, .allocator = window.allocator, .style = &style.text_input_aligned, .placeholder = placeholder });
    try name_row.close(context);
    const keys: DraftKeys = .{ .draft = draft };
    inline for (.{
        .{ "forward_key", "Cycle Forward" },
        .{ "backward_key", "Cycle Backward" },
    }) |key| {
        const row = try window.widgets.openModalRow(context, .str("knots.setup.key:" ++ key[0]), key[1]);
        try window.hotkey.field(context, keys, key[0]);
        try row.close(context);
    }
    try members(window, context, draft);
    try addMemberRow(window, context, draft);
}

fn placement(window: *Window, context: *ui.Frame) !void {
    try modalText(context, .src(@src()), "Drag any thumbnail to where you want it on screen. Each one is remembered, so it comes back there next time.");
    const is_placed = isPlaced(window.session.profile().target);
    const row = Rect{ .key = .src(@src()), .style = &style.setup_status };
    _ = try row.open(context);
    const glyph_box = Rect{ .key = .src(@src()), .style = &style.overview_step_box };
    _ = try glyph_box.open(context);
    if (is_placed) {
        try context.e(Canvas{ .key = .src(@src()), .commands = try glyphs.commands(context.arena(), .check, style.OVERVIEW_STEP_SIZE, style.SUCCESS.value), .style = &style.overview_step_box });
    } else {
        try context.e(Rect{ .key = .src(@src()), .style = &style.overview_step_ring });
    }
    try glyph_box.close(context);
    const status = if (is_placed) "Placed" else if ((try positions.openClients(window.session, context.arena())).len == 0) "No thumbnails yet: start your EVE clients, then drag one" else "Waiting for a thumbnail to be dragged\u{2026}";
    try context.e(Text{ .selectable = false, .key = .src(@src()), .content = lang.text(status), .style = &style.overview_step_label });
    try row.close(context);
    try modalText(context, .src(@src()), "Or have them arranged in a grid with Thumbnail Spaces, on the Placement tab.");
}

fn tryIt(window: *Window, context: *ui.Frame) !void {
    const forward_key = window.setup.finished_key;
    if (forward_key.isEmpty()) {
        try modalText(context, .src(@src()), "This group has no Cycle Forward key yet. Set one on the Hotkey Groups tab.");
    } else {
        try modalText(context, .src(@src()), "Switch to one of the group's clients and press:");
        try hotkey.showCombo(context, .src(@src()), forward_key.slice()[0]);
        try modalText(context, .src(@src()), "Each press brings the group's next character forward.");
    }
    if (window.session.isDirty()) try modalText(context, .src(@src()), "Your changes aren't saved yet, so the key does nothing until you save. A hotkey bound twice stops the save: see the status line.");
    try modalText(context, .src(@src()), "The Overview tab shows anything left to set up.");
}

fn members(window: *Window, context: *ui.Frame, draft: *Draft) !void {
    if (draft.characters.items.len == 0) {
        try modalText(context, .src(@src()), "No characters in this group yet. Add one below, or every open client with Add Open Clients.");
        return;
    }
    var removed_index: ?usize = null;
    for (draft.characters.items, 0..) |character_name, index| {
        // Copied, since its × frees the original before this frame is painted.
        const name = try context.arena().dupe(u8, character_name);
        const key = MEMBER_KEY.indexed(index);
        const row = Rect{ .key = key, .style = &style.setup_member_row };
        _ = try row.open(context);
        const portrait = window.host.portraits.image(context.arena(), key.indexed(1), name, &style.roster_portrait) orelse
            window.images.image(.default_portrait, key.indexed(2), &style.roster_portrait);
        if (portrait) |image| try context.e(image);
        try context.e(Text{ .selectable = false, .key = key.indexed(3), .content = name, .style = &style.setup_member_name });
        if (try widgets.crossButton(context, key.indexed(4), try lang.format(context.arena(), "Remove {name}", .{ .name = name }))) removed_index = index;
        try row.close(context);
    }
    if (removed_index) |index| {
        window.allocator.free(draft.characters.orderedRemove(index));
        context.requestRedraw();
    }
}

fn addMemberRow(window: *Window, context: *ui.Frame, draft: *Draft) !void {
    const row = Rect{ .key = .src(@src()), .style = &style.inline_row };
    _ = try row.open(context);
    const is_focused = context.ui().focused(ADD_MEMBER_KEY.hash());
    try context.e(TextInput{ .key = ADD_MEMBER_KEY, .buf = &draft.new_member, .allocator = window.allocator, .style = &style.text_input, .placeholder = lang.text("Add character name\u{2026}") });
    const is_add_clicked = try widgets.glyphButton(context, .src(@src()), .add, "Add", &style.add_button, false);
    if (is_add_clicked or (is_focused and context.ui().input.containsKey(.enter))) {
        const name = std.mem.trim(u8, draft.new_member.items, " ");
        if (name.len > 0) try addMember(window, context, draft, name);
        draft.new_member.clearRetainingCapacity();
    }
    if (try window.widgets.addOpenClientsButton(context, .src(@src()), &style.plain_button)) {
        const names = positions.clientsNotIn(window.session, &window.status, context.arena(), draft.characters.items) orelse &.{};
        for (names) |name| try addMember(window, context, draft, name);
    }
    try row.close(context);
}

/// Open clients' names under the add box.
fn suggestClients(window: *Window, context: *ui.Frame, draft: *Draft) !void {
    const picked = try window.suggest.openClients(window.session, context, ADD_MEMBER_KEY, draft.new_member.items, draft.characters.items) orelse return;
    draft.new_member.clearRetainingCapacity();
    try draft.new_member.appendSlice(window.allocator, picked);
}

/// Copies `name`.
fn addMember(window: *Window, context: *ui.Frame, draft: *Draft, name: []const u8) !void {
    const owned = try window.allocator.dupe(u8, name);
    errdefer window.allocator.free(owned);
    try draft.characters.append(window.allocator, owned);
    // The list above was drawn before the add row, so it shows the name from the next frame.
    context.requestRedraw();
}

fn actions(window: *Window, context: *ui.Frame) !void {
    const state = &window.setup;
    const row = Rect{ .key = ACTIONS_KEY, .style = &style.modal_actions };
    _ = try row.open(context);
    if (state.step.number()) |number| {
        try context.e(Text{ .selectable = false, .key = .src(@src()), .content = try positionText(context, number), .style = &style.modal_text_inline });
    }
    try context.e(Rect{ .key = .src(@src()), .style = &.{ .width = .grow() } });
    switch (state.step) {
        .welcome, .log_monitoring, .hotkey_group, .placement => {
            if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Skip Setup"), .style = &style.plain_button })).clicked) {
                state.is_open = false;
                context.requestRedraw();
            }
            if (state.step != .welcome and (try context.interact(Button{ .key = .src(@src()), .label = lang.text("Back"), .style = &style.outline_button })).clicked) {
                state.step = switch (state.step) {
                    .placement => .hotkey_group,
                    .hotkey_group => .log_monitoring,
                    .welcome, .log_monitoring, .try_it => .welcome,
                };
                context.requestRedraw();
            }
            const is_finishing = state.step == .placement;
            // Without a key, the page after has nothing to try.
            const forward_label = if (!is_finishing) "Next" else if (state.draft.forward_key.isEmpty()) "Save" else "Save and Try It";
            if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text(forward_label), .style = &style.primary_button })).clicked) {
                if (is_finishing) {
                    finish(window);
                    state.step = .try_it;
                } else {
                    state.step = switch (state.step) {
                        .welcome => .log_monitoring,
                        .log_monitoring => .hotkey_group,
                        .hotkey_group, .placement, .try_it => .placement,
                    };
                }
                context.requestRedraw();
            }
        },
        .try_it => if ((try context.interact(Button{ .key = .src(@src()), .label = lang.text("Close"), .style = &style.primary_button })).clicked) {
            state.is_open = false;
            context.requestRedraw();
        },
    }
    try row.close(context);
}

/// Writes the draft into the settings and saves them, so Try It's key works.
fn finish(window: *Window) void {
    const state = &window.setup;
    const draft = &state.draft;
    window.session.global().child("chatlog").set("enabled", draft.is_log_monitoring_on);
    const thumbnail = window.session.profile().child("thumbnail");
    thumbnail.child("system_name_text").set("shown", draft.shows_system_name);
    const combat_text = thumbnail.child("combat_text");
    combat_text.child("incoming").set("shown", draft.shows_incoming_dps);
    combat_text.child("outgoing").set("shown", draft.shows_outgoing_dps);
    thumbnail.child("mining_text").set("shown", draft.shows_mining);
    thumbnail.child("bounty_text").set("shown", draft.shows_bounty);
    state.finished_key = draft.forward_key;
    if (draft.hasGroup()) {
        if (window.session.profile().append("hotkey_groups", .{})) |group| {
            group.set("name", std.mem.trim(u8, draft.name.items, " "));
            group.setStrings("characters", draft.characters.items);
            group.set("forward_key", draft.forward_key);
            group.set("backward_key", draft.backward_key);
            window.kept.hotkey_groups.selected.index = group.index;
            slog.info("Setup added a hotkey group with {d} character(s)", .{draft.characters.items.len});
        }
    }
    if (window.session.isDirty()) window.host.postCommand(.save);
}

fn modalText(context: *ui.Frame, key: ui.Key, content: []const u8) !void {
    try context.e(Text{ .selectable = false, .key = key, .content = lang.text(content), .style = &style.modal_text });
}

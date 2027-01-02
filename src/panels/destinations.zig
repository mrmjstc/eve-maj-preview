//! The panels' Eve Stars state: who can be sent a destination, the account's Ansiblex gates and avoid list, the routes shown, a spread over a constellation, and how each call turned out; main thread only.
const std = @import("std");
const evestars = @import("../map/evestars.zig");
const evestars_feed = @import("../map/evestars_feed.zig");
const constellation_split = @import("../map/constellation_split.zig");
const universe = @import("../map/universe.zig");
const roster_mod = @import("../clients/roster.zig");
const log = @import("../log.zig");

const Notice = evestars.Notice;
const Roster = roster_mod.Roster;
const SystemIndex = universe.SystemIndex;
const slog = log.Scoped("destinations");

/// While the menu stays open: soon enough for a login to show, well inside the lookups rate limit.
pub const TARGETS_STALE_MS: u64 = 5 * std.time.ms_per_s;
/// While the map shows, so a menu seldom opens on a list much out of date.
pub const TARGETS_SHOWN_STALE_MS: u64 = 30 * std.time.ms_per_s;
const NOTICE_MS: u64 = 6 * std.time.ms_per_s;
const FAILURE_NOTICE_MS: u64 = 20 * std.time.ms_per_s;
/// Past the send's own timeout, so its reply is what clears the message.
const SENDING_NOTICE_MS: u64 = 130 * std.time.ms_per_s;
/// Eve Stars reads the gates from the game hourly.
const BRIDGES_STALE_MS: u64 = 30 * std.time.ms_per_min;
/// While Eve Stars is still loading them, or a call failed.
const BRIDGES_RETRY_MS: u64 = 30 * std.time.ms_per_s;
/// While the map shows; the site can change the list too.
pub const AVOID_STALE_MS: u64 = std.time.ms_per_min;
/// Before a menu that can change it, so the change starts from the list as it stands.
pub const AVOID_MENU_STALE_MS: u64 = TARGETS_STALE_MS;

/// What every call that plans or sets a route takes.
pub const RouteRequest = struct {
    allocator: std.mem.Allocator,
    /// Borrowed for the call.
    token: []const u8,
    /// Borrowed for the call.
    options: *const evestars.RouteOptions,
    /// Who a plan is for, and whose route shows after a send, else the first one set; borrowed for the call, and may be empty.
    character_name: []const u8,
    now_ms: u64,
};

/// What a send that sets somebody does to the routes shown.
const RouteChange = union(enum) {
    /// For a route sent from the card, which goes on listing the others.
    none,
    /// To the route of the character with this name, or of the first one set when they weren't sent.
    replace: evestars.Text,
};

/// Characters spread over a sov timer's constellation, sent one system at a time, as Eve Stars sets one destination per call.
const Spread = struct {
    plan: constellation_split.Plan,
    /// Copied, as the request's is borrowed for one call.
    options: evestars.RouteOptions,
    timer_system: SystemIndex,
    /// Into plan.legs: the next to send.
    next_leg_index: usize = 0,
    /// A leg's send is on its way.
    is_sending: bool = false,
    set_count: usize = 0,
    sent_count: usize = 0,
    is_missing_ansiblex: bool = false,

    fn constellationName(self: *const Spread) []const u8 {
        return universe.constellationName(universe.systemInfo(self.timer_system).constellation);
    }

    fn isDone(self: *const Spread) bool {
        return self.next_leg_index == self.plan.leg_count;
    }

    /// Every leg's result in one line, and the Ansiblex warning; only nobody set counts as failing.
    fn summary(self: *const Spread) Notice {
        var notice: Notice = .{ .is_failure = self.set_count == 0 };
        notice.add(.print("{s}: set for {d} of {d} over {d} {s}", .{
            self.constellationName(),
            self.set_count,
            self.sent_count,
            self.plan.leg_count,
            if (self.plan.leg_count == 1) "system" else "systems",
        }));
        if (self.is_missing_ansiblex) notice.add(evestars.missingAnsiblexText());
        return notice;
    }
};

pub const Destinations = struct {
    feed: evestars_feed.EveStarsFeed = .{},
    targets: evestars.Targets = .{},
    /// Set as `targets` arrive, until App numbers their characters for Hide Character Names.
    has_unnumbered_targets: bool = false,
    /// Null until the first ask, and kept on a failure so a failing call isn't repeated at once; in ms since boot.
    targets_asked_ms: ?u64 = null,
    /// Null while there's nothing to report.
    notice: ?Notice = null,
    /// When `notice` goes, in ms since boot.
    notice_end_ms: u64 = 0,
    /// The newest Ansiblex gates; empty until the first answer.
    bridges: evestars.Bridges = .{},
    /// When the gates are next asked for, in ms since boot; 0 asks at once.
    bridges_due_ms: u64 = 0,
    /// The account's saved avoid list; empty until the first answer.
    avoid: evestars.AvoidList = .{},
    /// When the list was last asked for, in ms since boot; null asks at once.
    avoid_asked_ms: ?u64 = null,
    /// Raised by each change started, so a read begun before one is dropped.
    avoid_change_count: u32 = 0,
    /// avoid_change_count when the newest read started.
    avoid_read_change_count: u32 = 0,
    /// The ways to the system Show Route was asked for, or the one last set as a destination; null while none is shown.
    routes: ?evestars.Routes = null,
    /// For the send under way.
    route_change: RouteChange = .none,
    /// Who the plan under way is for.
    planned_traveler: evestars.Text = .{},
    /// Null while no spread is under way.
    spread: ?Spread = null,
    /// Raised by anything shown changing, for the render signature.
    revision: u32 = 0,

    pub fn deinit(self: *Destinations) void {
        self.feed.deinit();
    }

    /// Whether answers or timed changes are still to come.
    pub fn isWaiting(self: *const Destinations) bool {
        return self.feed.isBusy() or self.notice != null or self.spread != null;
    }

    /// Takes any replies, and moves a spread on.
    pub fn pump(self: *Destinations, allocator: std.mem.Allocator, token: []const u8, now_ms: u64) void {
        self.poll(now_ms);
        self.continueSpread(allocator, token, now_ms);
    }

    /// Asks for the characters once they're older than `max_age_ms`; the menu shows the newest known until the answer comes.
    pub fn refreshTargets(self: *Destinations, allocator: std.mem.Allocator, token: []const u8, max_age_ms: u64, now_ms: u64) void {
        if (self.targets_asked_ms) |asked_ms| {
            if (now_ms -| asked_ms < max_age_ms) return;
        }
        self.targets_asked_ms = now_ms;
        self.feed.startCharacters(allocator, token);
    }

    /// Asks for the Ansiblex gates while the map shows them, and for the characters until Eve Stars has loaded the gates, as that starts the load.
    pub fn refreshBridges(self: *Destinations, allocator: std.mem.Allocator, token: []const u8, now_ms: u64) void {
        if (now_ms < self.bridges_due_ms or self.feed.bridges.isBusy()) return;
        self.bridges_due_ms = now_ms + BRIDGES_STALE_MS;
        if (!self.bridges.is_ready) self.refreshTargets(allocator, token, TARGETS_STALE_MS, now_ms);
        self.feed.startBridges(allocator, token);
    }

    /// Asks for the avoid list once it's older than `max_age_ms`, unless a change is under way.
    pub fn refreshAvoid(self: *Destinations, allocator: std.mem.Allocator, token: []const u8, max_age_ms: u64, now_ms: u64) void {
        if (self.avoid_asked_ms) |asked_ms| {
            if (now_ms -| asked_ms < max_age_ms) return;
        }
        if (self.feed.avoid_change.isBusy() or !self.feed.startAvoid(allocator, token)) return;
        self.avoid_asked_ms = now_ms;
        self.avoid_read_change_count = self.avoid_change_count;
    }

    /// Adds `system` to the account's avoid list or takes it off, showing it before Eve Stars answers; one avoided only within an area says so instead.
    pub fn toggleAvoid(self: *Destinations, allocator: std.mem.Allocator, token: []const u8, system: SystemIndex, now_ms: u64) void {
        const name = universe.systemName(system);
        if (self.avoid.avoidanceOf(system) == .in_area) {
            self.showInfo(.print("{s} is avoided as part of {s}: change that on Eve Stars", .{ name, self.avoid.areaName(system) orelse "an area" }), now_ms);
            return;
        }
        const changed = self.avoid.toggled(system) catch |err| {
            slog.warn("Failed to avoid '{s}': {}", .{ name, err });
            self.showFailureText(.print("The avoid list is full", .{}), now_ms);
            return;
        };
        const has_started = self.feed.startAvoidChange(allocator, token, &changed) catch |err| {
            slog.err("Failed to change whether routes avoid '{s}': {}", .{ name, err });
            self.showFailureText(.print("Couldn't change the avoid list", .{}), now_ms);
            return;
        };
        if (!has_started) {
            self.showFailureText(.print("The avoid list is still being changed: try again shortly", .{}), now_ms);
            return;
        }
        self.avoid_change_count +%= 1;
        self.avoid = changed;
        switch (changed.avoidanceOf(system)) {
            .none => self.showInfo(.print("Routes no longer avoid {s}", .{name}), now_ms),
            .listed => self.showInfo(.print("Routes avoid {s}", .{name}), now_ms),
            .in_area => self.showInfo(.print("{s} is still avoided as part of {s}", .{ name, changed.areaName(system) orelse "an area" }), now_ms),
        }
    }

    /// Asks Eve Stars for the ways from `from` to `to`, which replace any shown once they come.
    pub fn planRoute(self: *Destinations, request: RouteRequest, from: SystemIndex, to: SystemIndex) void {
        const now_ms = request.now_ms;
        if (from == to) {
            self.showInfo(.print("Already in {s}", .{universe.systemName(to)}), now_ms);
            return;
        }
        const has_started = self.feed.startPlan(request.allocator, request.token, universe.systemInfo(from).id, universe.systemInfo(to).id, request.options) catch |err| blk: {
            slog.err("Failed to plan a route to '{s}': {}", .{ universe.systemName(to), err });
            break :blk false;
        };
        if (!has_started) {
            self.showFailureText(.print("A route is still being planned: try again shortly", .{}), now_ms);
            return;
        }
        self.planned_traveler = .print("{s}", .{request.character_name});
        self.showWaiting(.print("Planning {s} to {s}", .{ universe.systemName(from), universe.systemName(to) }), now_ms);
    }

    pub fn clearRoute(self: *Destinations) void {
        self.routes = null;
        self.revision +%= 1;
    }

    /// Per tick: clears the routes shown once the character they're for is where they lead.
    pub fn clearOnArrival(self: *Destinations, roster: *const Roster) void {
        const routes = if (self.routes) |*shown| shown else return;
        const traveler = roster.byName(routes.traveler.slice()) orelse return;
        if (traveler.system == routes.to) self.clearRoute();
    }

    /// Sets the shown route at `route_index` for the request's character, sending an alternative through the system it goes via.
    pub fn sendRoute(self: *Destinations, request: RouteRequest, route_index: usize) void {
        const routes = if (self.routes) |*shown| shown else return;
        if (route_index >= routes.count) return;
        const target = self.characterNamed(request.character_name) orelse {
            self.showFailureText(.print("{s} isn't online on your Eve Stars account", .{request.character_name}), request.now_ms);
            return;
        };
        var pinned = request.options.*;
        pinned.via_id = if (routes.routes[route_index].via) |via| universe.systemInfo(via).id else null;
        var pinned_request = request;
        pinned_request.options = &pinned;
        self.sendTarget(pinned_request, target, routes.to, .none);
    }

    /// Sets `system` as the destination of `target` and shows the way there, or says why it can't be.
    pub fn send(self: *Destinations, request: RouteRequest, target: *const evestars.Target, system: SystemIndex) void {
        self.sendTarget(request, target, system, .{ .replace = .print("{s}", .{request.character_name}) });
    }

    /// Sets `system` as the destination of every character that can take it, by id rather than `all`, which would count the offline ones too.
    pub fn sendToAll(self: *Destinations, request: RouteRequest, system: SystemIndex) void {
        var character_ids: [evestars.MAX_TARGETS]u64 = undefined;
        var character_count: usize = 0;
        for (self.targets.slice()) |*target| {
            if (target.sendableCharacter() == null) continue;
            character_ids[character_count] = target.id;
            character_count += 1;
        }
        if (character_count == 0) {
            self.showFailureText(.print("No characters can take a route", .{}), request.now_ms);
            return;
        }
        self.startSend(request, system, character_ids[0..character_count], .{ .replace = .print("{s}", .{request.character_name}) }, .print("Setting {s} for {d} {s}", .{ universe.systemName(system), character_count, characterNoun(character_count) }));
    }

    /// Spreads every character that can take a route over `timer_system`'s constellation.
    pub fn spreadToAll(self: *Destinations, request: RouteRequest, timer_system: SystemIndex) void {
        var characters: [evestars.MAX_TARGETS]constellation_split.Character = undefined;
        var character_count: usize = 0;
        for (self.targets.slice()) |*target| {
            const character = target.sendableCharacter() orelse continue;
            characters[character_count] = .{ .id = target.id, .location = character.location };
            character_count += 1;
        }
        self.startSpread(request, timer_system, characters[0..character_count]);
    }

    /// Spreads `target`'s characters that can take a route over `timer_system`'s constellation, or says why it can't; nothing for a character.
    pub fn spreadGroup(self: *Destinations, request: RouteRequest, target: *const evestars.Target, timer_system: SystemIndex) void {
        const group = switch (target.kind) {
            .group => |*group| group,
            .character => return,
        };
        if (!target.can_send) {
            self.showFailureText(.print("{s}: {s}", .{ target.name.slice(), target.why.slice() }), request.now_ms);
            return;
        }
        var characters: [evestars.MAX_TARGETS]constellation_split.Character = undefined;
        var character_count: usize = 0;
        var members = group.members.iterator(.{});
        while (members.next()) |index| {
            if (index >= self.targets.count) continue;
            const member = &self.targets.items[index];
            const character = member.sendableCharacter() orelse continue;
            characters[character_count] = .{ .id = member.id, .location = character.location };
            character_count += 1;
        }
        self.startSpread(request, timer_system, characters[0..character_count]);
    }

    pub fn showInfo(self: *Destinations, text: evestars.Text, now_ms: u64) void {
        var notice: Notice = .{};
        notice.add(text);
        self.show(notice, NOTICE_MS, now_ms);
    }

    pub fn showFailureText(self: *Destinations, text: evestars.Text, now_ms: u64) void {
        var notice: Notice = .{ .is_failure = true };
        notice.add(text);
        self.show(notice, FAILURE_NOTICE_MS, now_ms);
    }

    /// Takes any replies and drops an expired notice.
    fn poll(self: *Destinations, now_ms: u64) void {
        if (self.feed.characters.take()) |reply| {
            switch (reply) {
                .answer => |targets| {
                    self.targets = targets;
                    self.has_unnumbered_targets = true;
                },
                .failure => |failure| self.showFailure(failure, now_ms),
            }
            self.revision +%= 1;
        }
        if (self.feed.bridges.take()) |reply| {
            switch (reply) {
                .answer => |bridges| {
                    self.bridges = bridges;
                    if (!bridges.is_ready) self.bridges_due_ms = now_ms + BRIDGES_RETRY_MS;
                    self.revision +%= 1;
                },
                // The feed logged it; the map keeps the gates it had.
                .failure => self.bridges_due_ms = now_ms + BRIDGES_RETRY_MS,
            }
        }
        if (self.feed.avoid.take()) |reply| {
            switch (reply) {
                .answer => |list| if (self.avoid_read_change_count == self.avoid_change_count and !self.feed.avoid_change.isBusy()) {
                    self.avoid = list;
                    self.revision +%= 1;
                },
                // The feed logged it; the map keeps the list it had.
                .failure => {},
            }
        }
        if (self.feed.avoid_change.take()) |reply| {
            switch (reply) {
                .answer => |list| self.avoid = list,
                .failure => |failure| {
                    self.showFailure(failure, now_ms);
                    // Reads back what the account holds, undoing the change already shown.
                    self.avoid_asked_ms = null;
                },
            }
            self.revision +%= 1;
        }
        if (self.feed.plan.take()) |reply| {
            switch (reply) {
                .answer => |answer| {
                    var routes = answer;
                    routes.traveler = self.planned_traveler;
                    if (routes.count == 0) {
                        self.routes = null;
                        self.showFailureText(.print("Eve Stars found no route to {s}", .{universe.systemName(routes.to)}), now_ms);
                    } else if (routes.is_missing_ansiblex) {
                        self.routes = routes;
                        self.showInfo(.print("Ansiblex gates weren't loaded, so the routes go without them", .{}), now_ms);
                    } else {
                        self.routes = routes;
                        self.notice = null;
                    }
                },
                .failure => |failure| self.showFailure(failure, now_ms),
            }
            self.revision +%= 1;
        }
        if (self.feed.send.take()) |reply| {
            if (self.spread) |*running| {
                self.takeSpreadReply(running, reply, now_ms);
            } else switch (reply) {
                .answer => |*outcome| {
                    self.showSentRoute(outcome);
                    self.showResult(outcome.notice(), now_ms);
                },
                .failure => |failure| self.showFailure(failure, now_ms),
            }
        }
        if (self.notice != null and now_ms >= self.notice_end_ms) {
            self.notice = null;
            self.revision +%= 1;
        }
    }

    /// Sends a running spread's next system once the last one has answered.
    fn continueSpread(self: *Destinations, allocator: std.mem.Allocator, token: []const u8, now_ms: u64) void {
        const running = if (self.spread) |*shown| shown else return;
        if (running.is_sending or running.isDone()) return;
        const leg = running.plan.slice()[running.next_leg_index];
        const system_name = universe.systemName(leg.system);
        const has_started = self.feed.startSend(allocator, token, universe.systemInfo(leg.system).id, running.plan.characterIds(leg), &running.options) catch |err| blk: {
            slog.err("Failed to set '{s}' as a destination while spreading over '{s}': {}", .{ system_name, running.constellationName(), err });
            break :blk false;
        };
        if (!has_started) {
            // Stopped at once, rather than retried every pump against a call that won't start.
            self.showFailureText(.print("Stopped spreading over {s} before {s}", .{ running.constellationName(), system_name }), now_ms);
            self.spread = null;
            return;
        }
        running.is_sending = true;
        running.next_leg_index += 1;
    }

    /// Sends the first system; continueSpread sends the rest as each answers.
    fn startSpread(self: *Destinations, request: RouteRequest, timer_system: SystemIndex, characters: []const constellation_split.Character) void {
        const now_ms = request.now_ms;
        if (characters.len == 0) {
            self.showFailureText(.print("No characters can take a route", .{}), now_ms);
            return;
        }
        if (self.isSending()) {
            self.showFailureText(.print("A destination is still being set: try again shortly", .{}), now_ms);
            return;
        }
        self.spread = .{ .plan = constellation_split.spread(timer_system, characters), .options = request.options.*, .timer_system = timer_system };
        self.continueSpread(request.allocator, request.token, now_ms);
        // continueSpread has said why it couldn't start.
        const running = if (self.spread) |*shown| shown else return;
        self.showWaiting(.print("Spreading {d} {s} over {s}", .{ characters.len, characterNoun(characters.len), running.constellationName() }), now_ms);
    }

    /// Counts a spread's leg in, and ends the spread after its last leg or a failed one.
    fn takeSpreadReply(self: *Destinations, running: *Spread, reply: evestars_feed.Reply(evestars.SendOutcome), now_ms: u64) void {
        running.is_sending = false;
        switch (reply) {
            .answer => |outcome| {
                running.set_count += outcome.set_count;
                running.sent_count += outcome.sent_count;
                running.is_missing_ansiblex = running.is_missing_ansiblex or outcome.is_missing_ansiblex;
                if (!running.isDone()) return;
                self.showResult(running.summary(), now_ms);
            },
            .failure => |failure| {
                var notice: Notice = .{ .is_failure = true };
                notice.add(failure.text);
                notice.add(.print("Stopped after {d} of {d} systems in {s}", .{ running.next_leg_index - 1, running.plan.leg_count, running.constellationName() }));
                self.show(notice, FAILURE_NOTICE_MS, now_ms);
            },
        }
        self.spread = null;
    }

    /// A send or a spread is under way, and a second would race it in the characters' clients.
    fn isSending(self: *const Destinations) bool {
        return self.feed.send.isBusy() or self.spread != null;
    }

    fn sendTarget(self: *Destinations, request: RouteRequest, target: *const evestars.Target, system: SystemIndex, route_change: RouteChange) void {
        if (!target.can_send) {
            self.showFailureText(.print("{s}: {s}", .{ target.name.slice(), target.why.slice() }), request.now_ms);
            return;
        }
        self.startSend(request, system, &.{target.id}, route_change, .print("Setting {s} for {s}", .{ universe.systemName(system), target.name.slice() }));
    }

    /// `sending_text` shows until the reply does.
    fn startSend(self: *Destinations, request: RouteRequest, system: SystemIndex, target_ids: []const u64, route_change: RouteChange, sending_text: evestars.Text) void {
        const now_ms = request.now_ms;
        if (self.refusesWhileSpreading(now_ms)) return;
        const has_started = self.feed.startSend(request.allocator, request.token, universe.systemInfo(system).id, target_ids, request.options) catch |err| blk: {
            slog.err("Failed to set '{s}' as a destination: {}", .{ universe.systemName(system), err });
            break :blk false;
        };
        if (!has_started) {
            self.showFailureText(.print("A destination is still being set: try again shortly", .{}), now_ms);
            return;
        }
        self.route_change = route_change;
        self.showWaiting(sending_text, now_ms);
    }

    /// Keeps the routes shown when nobody was set on a new one; the caller's notice raises the revision.
    fn showSentRoute(self: *Destinations, outcome: *const evestars.SendOutcome) void {
        switch (self.route_change) {
            .none => {},
            .replace => |name| if (outcome.shownRoutes(name.slice())) |routes| {
                self.routes = routes;
            },
        }
    }

    /// Kept out of startSend, so a test can call it without linking curl, which the feed's thread needs.
    fn refusesWhileSpreading(self: *Destinations, now_ms: u64) bool {
        if (self.spread == null) return false;
        self.showFailureText(.print("Characters are still being spread: try again shortly", .{}), now_ms);
        return true;
    }

    /// Searched linearly, as an account has only a few dozen.
    fn characterNamed(self: *const Destinations, name: []const u8) ?*const evestars.Target {
        for (self.targets.slice()) |*target| {
            if (target.kind == .character and std.ascii.eqlIgnoreCase(target.name.slice(), name)) return target;
        }
        return null;
    }

    /// While the feed works on it; the reply's own notice takes its place.
    fn showWaiting(self: *Destinations, text: evestars.Text, now_ms: u64) void {
        var notice: Notice = .{};
        notice.add(text);
        self.show(notice, SENDING_NOTICE_MS, now_ms);
    }

    /// Up for longer when it failed, so it can be read.
    fn showResult(self: *Destinations, notice: Notice, now_ms: u64) void {
        self.show(notice, if (notice.is_failure) FAILURE_NOTICE_MS else NOTICE_MS, now_ms);
    }

    fn showFailure(self: *Destinations, failure: evestars.Failure, now_ms: u64) void {
        self.showFailureText(failure.text, now_ms);
    }

    fn show(self: *Destinations, notice: Notice, duration_ms: u64, now_ms: u64) void {
        self.notice = notice;
        self.notice_end_ms = now_ms + duration_ms;
        self.revision +%= 1;
    }
};

fn characterNoun(count: usize) []const u8 {
    return if (count == 1) "character" else "characters";
}

const testing = std.testing;

/// `call` is one of the feed's calls; takes the place of its thread.
fn deliver(call: anytype, reply: @FieldType(@TypeOf(call.*).Delivery, "reply")) !void {
    const delivery = try testing.allocator.create(@TypeOf(call.*).Delivery);
    delivery.* = .{ .allocator = testing.allocator, .reply = reply };
    const run = try call.job.beginHere(testing.allocator);
    defer run.end();
    run.deliver(delivery);
}

fn avoidingJita() !evestars.AvoidList {
    const empty: evestars.AvoidList = .{};
    return empty.toggled(universe.findSystem("Jita").?);
}

/// Two legs, with the first already sent, as continueSpread leaves them.
fn testSpread() Spread {
    var plan: constellation_split.Plan = .{ .leg_count = 2 };
    plan.legs[0] = .{ .system = universe.findSystem("Jita").?, .start = 0, .end = 1 };
    plan.legs[1] = .{ .system = universe.findSystem("Perimeter").?, .start = 1, .end = 2 };
    return .{ .plan = plan, .options = .{ .preference = .shorter, .uses_ansiblex = false }, .timer_system = universe.findSystem("Jita").?, .next_leg_index = 1, .is_sending = true };
}

fn testOutcome(set_count: usize) evestars.SendOutcome {
    return .{ .to_name = .print("Jita", .{}), .set_count = set_count, .sent_count = 1 };
}

/// Jita to Perimeter, for one character.
fn testRoutedOutcome() evestars.SendOutcome {
    const jita = universe.findSystem("Jita").?;
    const perimeter = universe.findSystem("Perimeter").?;
    var outcome = testOutcome(1);
    outcome.to = perimeter;
    outcome.routes[0] = .{ .character_name = .print("Alpha", .{}), .route = .{ .system_count = 2, .jumps = 1 } };
    outcome.routes[0].route.systems[0..2].* = .{ jita, perimeter };
    outcome.route_count = 1;
    return outcome;
}

/// Alpha and Beta, neither anywhere yet.
fn testRoster() Roster {
    var roster: Roster = .init(testing.allocator);
    roster.sync(&.{
        .{ .window = .fromInt(1), .is_eve_client = true, .character_name = "Alpha", .process_id = 0, .logged_in_at = .{ .ms = 1 } },
        .{ .window = .fromInt(2), .is_eve_client = true, .character_name = "Beta", .process_id = 0, .logged_in_at = .{ .ms = 1 } },
    });
    return roster;
}

/// Two ways to Amarr are shown for Alpha, with a send under way.
fn testShowingRoutes(route_change: RouteChange) Destinations {
    return .{
        .routes = .{ .from = universe.findSystem("Jita").?, .to = universe.findSystem("Amarr").?, .traveler = .print("Alpha", .{}), .count = 2 },
        .route_change = route_change,
    };
}

test "an avoid list read with no change since it began replaces the list shown" {
    var destinations: Destinations = .{};
    defer destinations.deinit();
    try deliver(&destinations.feed.avoid, .{ .answer = try avoidingJita() });
    destinations.poll(0);
    try testing.expectEqual(1, destinations.avoid.count);
    try testing.expectEqual(1, destinations.revision);
}

test "an avoid list read begun before a change is dropped" {
    var destinations: Destinations = .{};
    defer destinations.deinit();
    destinations.avoid_change_count = 1;
    try deliver(&destinations.feed.avoid, .{ .answer = try avoidingJita() });
    destinations.poll(0);
    try testing.expectEqual(0, destinations.avoid.count);
    try testing.expectEqual(0, destinations.revision);
}

test "an avoid list read is dropped while a change is still on its way" {
    var destinations: Destinations = .{};
    defer destinations.deinit();
    const change = try destinations.feed.avoid_change.job.beginHere(testing.allocator);
    defer change.end();
    try deliver(&destinations.feed.avoid, .{ .answer = try avoidingJita() });
    destinations.poll(0);
    try testing.expectEqual(0, destinations.avoid.count);
}

test "an avoid change's answer replaces the list shown" {
    var destinations: Destinations = .{};
    defer destinations.deinit();
    try deliver(&destinations.feed.avoid_change, .{ .answer = try avoidingJita() });
    destinations.poll(0);
    try testing.expectEqual(1, destinations.avoid.count);
}

test "a failed avoid change says why and reads the list again" {
    var destinations: Destinations = .{ .avoid_asked_ms = 500 };
    defer destinations.deinit();
    try deliver(&destinations.feed.avoid_change, .{ .failure = .unreachedService() });
    destinations.poll(1000);
    try testing.expect(destinations.avoid_asked_ms == null);
    const notice = destinations.notice orelse return error.TestExpectedNotice;
    try testing.expect(notice.is_failure);
    try testing.expectEqual(1000 + FAILURE_NOTICE_MS, destinations.notice_end_ms);
}

test "gates Eve Stars hasn't loaded yet are asked for again soon" {
    var destinations: Destinations = .{};
    defer destinations.deinit();
    try deliver(&destinations.feed.bridges, .{ .answer = .{ .is_ready = false } });
    destinations.poll(1000);
    try testing.expectEqual(1000 + BRIDGES_RETRY_MS, destinations.bridges_due_ms);
}

test "loaded gates leave the next ask where refreshBridges set it" {
    var destinations: Destinations = .{ .bridges_due_ms = 1000 + BRIDGES_STALE_MS };
    defer destinations.deinit();
    try deliver(&destinations.feed.bridges, .{ .answer = .{ .is_ready = true } });
    destinations.poll(1000);
    try testing.expectEqual(1000 + BRIDGES_STALE_MS, destinations.bridges_due_ms);
    try testing.expect(destinations.bridges.is_ready);
}

test "a failed gates call is retried soon and keeps the gates shown" {
    var destinations: Destinations = .{ .bridges = .{ .is_ready = true } };
    defer destinations.deinit();
    try deliver(&destinations.feed.bridges, .{ .failure = .unreachedService() });
    destinations.poll(1000);
    try testing.expectEqual(1000 + BRIDGES_RETRY_MS, destinations.bridges_due_ms);
    try testing.expect(destinations.bridges.is_ready);
    try testing.expect(destinations.notice == null);
}

test "a plan with no routes clears the routes shown and says so" {
    const jita = universe.findSystem("Jita").?;
    const amarr = universe.findSystem("Amarr").?;
    var destinations: Destinations = .{ .routes = .{ .from = jita, .to = amarr, .count = 1 } };
    defer destinations.deinit();
    try deliver(&destinations.feed.plan, .{ .answer = .{ .from = jita, .to = amarr } });
    destinations.poll(0);
    try testing.expect(destinations.routes == null);
    const notice = destinations.notice orelse return error.TestExpectedNotice;
    try testing.expect(notice.is_failure);
}

test "setting a destination shows its route in place of those shown" {
    var destinations = testShowingRoutes(.{ .replace = .{} });
    defer destinations.deinit();
    try deliver(&destinations.feed.send, .{ .answer = testRoutedOutcome() });
    destinations.poll(0);
    const routes = destinations.routes orelse return error.TestExpectedRoutes;
    try testing.expectEqual(universe.findSystem("Perimeter").?, routes.to);
    try testing.expectEqual(1, routes.count);
}

test "a route sent from the card leaves the others listed" {
    var destinations = testShowingRoutes(.none);
    defer destinations.deinit();
    try deliver(&destinations.feed.send, .{ .answer = testRoutedOutcome() });
    destinations.poll(0);
    const routes = destinations.routes orelse return error.TestExpectedRoutes;
    try testing.expectEqual(universe.findSystem("Amarr").?, routes.to);
}

test "a send that sets nobody keeps the routes shown" {
    var destinations = testShowingRoutes(.{ .replace = .{} });
    defer destinations.deinit();
    try deliver(&destinations.feed.send, .{ .answer = testOutcome(0) });
    destinations.poll(0);
    const routes = destinations.routes orelse return error.TestExpectedRoutes;
    try testing.expectEqual(universe.findSystem("Amarr").?, routes.to);
}

test "a route clears once its own character arrives" {
    var destinations = testShowingRoutes(.none);
    defer destinations.deinit();
    var roster = testRoster();
    defer roster.deinit();
    try roster.updateSystem(.fromInt(1), "Jita", 0, null);
    try roster.updateSystem(.fromInt(2), "Amarr", 0, null);
    destinations.clearOnArrival(&roster);
    try testing.expect(destinations.routes != null);
    try roster.updateSystem(.fromInt(1), "Amarr", 0, null);
    destinations.clearOnArrival(&roster);
    try testing.expectEqual(null, destinations.routes);
    try testing.expectEqual(1, destinations.revision);
}

test "a planned route is for the character it was asked for" {
    var destinations: Destinations = .{ .planned_traveler = .print("Alpha", .{}) };
    defer destinations.deinit();
    try deliver(&destinations.feed.plan, .{ .answer = .{ .from = universe.findSystem("Jita").?, .to = universe.findSystem("Amarr").?, .count = 1 } });
    destinations.poll(0);
    const routes = destinations.routes orelse return error.TestExpectedRoutes;
    try testing.expectEqualStrings("Alpha", routes.traveler.slice());
}

test "a notice goes once its time is up" {
    var destinations: Destinations = .{};
    defer destinations.deinit();
    destinations.showInfo(.print("Routes avoid Jita", .{}), 0);
    destinations.poll(NOTICE_MS - 1);
    try testing.expect(destinations.notice != null);
    destinations.poll(NOTICE_MS);
    try testing.expect(destinations.notice == null);
}

test "a spread's leg is counted in, and the next waits for continueSpread" {
    var destinations: Destinations = .{ .spread = testSpread() };
    defer destinations.deinit();
    try deliver(&destinations.feed.send, .{ .answer = testOutcome(1) });
    destinations.poll(0);
    const running = destinations.spread orelse return error.TestExpectedSpread;
    try testing.expect(!running.is_sending);
    try testing.expectEqual(1, running.set_count);
    try testing.expect(destinations.isWaiting());
}

test "a spread's last leg sums up every leg in one notice" {
    var spread = testSpread();
    spread.next_leg_index = 2;
    spread.set_count = 1;
    spread.sent_count = 1;
    var destinations: Destinations = .{ .spread = spread };
    defer destinations.deinit();
    try deliver(&destinations.feed.send, .{ .answer = testOutcome(0) });
    destinations.poll(0);
    try testing.expect(destinations.spread == null);
    const notice = destinations.notice orelse return error.TestExpectedNotice;
    try testing.expect(!notice.is_failure);
    try testing.expectEqualStrings("Kimotoro: set for 1 of 2 over 2 systems", notice.line(0));
}

test "a failed leg stops the spread and says how far it got" {
    var destinations: Destinations = .{ .spread = testSpread() };
    defer destinations.deinit();
    try deliver(&destinations.feed.send, .{ .failure = .unreachedService() });
    destinations.poll(0);
    try testing.expect(destinations.spread == null);
    const notice = destinations.notice orelse return error.TestExpectedNotice;
    try testing.expect(notice.is_failure);
    try testing.expectEqualStrings("Stopped after 0 of 2 systems in Kimotoro", notice.line(1));
}

test "a send is refused while a spread is under way" {
    var destinations: Destinations = .{ .spread = testSpread() };
    defer destinations.deinit();
    try testing.expect(destinations.refusesWhileSpreading(0));
    const notice = destinations.notice orelse return error.TestExpectedNotice;
    try testing.expect(notice.is_failure);
}

test "a send isn't refused while no spread is under way" {
    var destinations: Destinations = .{};
    defer destinations.deinit();
    try testing.expect(!destinations.refusesWhileSpreading(0));
    try testing.expect(destinations.notice == null);
}

test "characters arriving are left for App to number" {
    var destinations: Destinations = .{};
    defer destinations.deinit();
    try deliver(&destinations.feed.characters, .{ .answer = .{} });
    destinations.poll(0);
    try testing.expect(destinations.has_unnumbered_targets);
}

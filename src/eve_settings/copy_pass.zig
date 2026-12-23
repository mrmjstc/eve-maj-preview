//! One pass over the copy rules, on a background thread: finds what changed, copies it to every file that's free, and reports what's left and why.
const std = @import("std");
const background = @import("../util/background.zig");
const character_accounts = @import("character_accounts.zig");
const copy_memory = @import("copy_memory.zig");
const copy_plan = @import("copy_plan.zig");
const copy_source = @import("copy_source.zig");
const dated_backup = @import("dated_backup.zig");
const layout = @import("layout.zig");
const layout_copy = @import("layout_copy.zig");
const marshal = @import("marshal.zig");
const running_clients = @import("running_clients.zig");
const settings_file = @import("settings_file.zig");
const settings_profiles = @import("settings_profiles.zig");
const setup_layouts = @import("setup_layouts.zig");
const log = @import("../log.zig");

const AccountId = running_clients.AccountId;
const AccountMap = character_accounts.AccountMap;
pub const BackupSet = layout_copy.BackupSet;
const CharacterId = running_clients.CharacterId;
const Copied = copy_memory.Copied;
const Owner = settings_file.Owner;
const Stamp = dated_backup.Stamp;
const slog = log.Scoped("layout_copy");

pub const PassJob = background.Job(Report, destroyReport);

/// What a pass does besides the copies that are due.
pub const Task = union(enum) {
    check,
    /// The rule with this ID, whether or not its source changed.
    copy: u32,
    restore: Restore,
};

pub const Restore = struct {
    profile_dir: []const u8,
    set: BackupSet,
};

/// What a pass works from; it owns the arena, and so everything else.
pub const Order = struct {
    arena: std.heap.ArenaAllocator,
    io: std.Io,
    /// The process's, which nothing changes.
    environ_map: *const std.process.Environ.Map,
    task: Task,
    rules: []const copy_plan.Rule,
    accounts: AccountMap,
    setup: setup_layouts.Current,
};

/// Files left alone, and why.
pub const Skipped = struct {
    in_use: std.array_hash_map.Auto(Owner, void) = .empty,
    /// The process IDs of the clients using them.
    clients: std.array_hash_map.Auto(u32, void) = .empty,
    /// Read-only, as Lock EVE Settings makes them.
    locked: std.array_hash_map.Auto(Owner, void) = .empty,
    /// Logged.
    failed: std.array_hash_map.Auto(Owner, void) = .empty,

    pub fn count(self: *const Skipped) usize {
        return self.in_use.count() + self.locked.count() + self.failed.count();
    }
};

/// How a rule stands after a pass.
pub const RuleReport = struct {
    id: u32,
    /// False while the source has no settings in any EVE settings profile.
    has_source: bool = false,
    is_source_account_unknown: bool = false,
    has_source_failed: bool = false,
    /// The process IDs of the clients that may still change the source.
    source_clients: std.array_hash_map.Auto(u32, void) = .empty,
    /// Files that are due.
    skipped: Skipped = .{},
    unknown_accounts: []const CharacterId = &.{},
    unknown_left_out: []const CharacterId = &.{},
    missing: []const CharacterId = &.{},
    /// Files an earlier rule has.
    covered_count: usize = 0,
    /// Files copied to before, or found to match already.
    settled_count: usize = 0,
    /// The newest of its files' copies; null before the first.
    copied_at: ?Stamp = null,
};

/// What the pass's own Task did, or for a check, what it copied by itself.
pub const Outcome = struct {
    task: std.meta.Tag(Task),
    written_count: usize = 0,
    /// Sources given back the window layout they had on the monitors connected now.
    switched_count: usize = 0,
    /// For a copy: files that needed none, or got it; 0 if its source couldn't be read.
    settled_count: usize = 0,
    skipped: Skipped = .{},
};

pub const Report = struct {
    allocator: std.mem.Allocator,
    /// Holds the rest.
    arena: std.heap.ArenaAllocator,
    rules: []const RuleReport = &.{},
    outcome: Outcome,

    pub fn destroy(self: *Report) void {
        const allocator = self.allocator;
        self.arena.deinit();
        allocator.destroy(self);
    }

    pub fn ruleById(self: *const Report, id: u32) ?*const RuleReport {
        for (self.rules) |*rule| {
            if (rule.id == id) return rule;
        }
        return null;
    }
};

const Pass = struct {
    /// Freed with the order, unlike `report_arena`.
    arena: std.mem.Allocator,
    report_arena: std.mem.Allocator,
    order: *const Order,
    folders: []const copy_plan.Folder,
    plans: []const copy_plan.RulePlan,
    clients: *running_clients.Snapshot,
    memory: *copy_memory.Memory,
    /// The report's.
    outcome: *Outcome,
    /// One for the whole pass, so what it changed is restored together.
    taken_at: Stamp,
    covered: std.array_hash_map.String(void) = .empty,
    /// Indices of those with new automatic backups.
    folders_backed_up: std.array_hash_map.Auto(usize, void) = .empty,

    fn copyDue(self: *Pass) ![]const RuleReport {
        const reports = try self.report_arena.alloc(RuleReport, self.plans.len);
        for (self.order.rules, self.plans, reports) |*rule, *plan, *report| {
            report.* = .{
                .id = rule.id,
                .has_source = plan.source_folder_index != null,
                .is_source_account_unknown = plan.is_source_account_unknown,
                .unknown_accounts = try self.report_arena.dupe(CharacterId, plan.unknown_accounts.items),
                .unknown_left_out = try self.report_arena.dupe(CharacterId, plan.unknown_left_out.items),
                .missing = try self.report_arena.dupe(CharacterId, plan.missing.items),
                .covered_count = plan.covered_count,
            };
            for (plan.coverages.items) |*coverage| {
                if (coverage.part == .windows) self.followSetup(plan, coverage.source, rule.source, report) catch |err| {
                    slog.err("Failed to switch a source's window layout with the monitors: {}", .{err});
                    report.has_source_failed = true;
                };
                self.copyCoverage(rule, plan.source_folder_index.?, coverage, report) catch |err| {
                    slog.err("Failed to copy a rule's {s}: {}", .{ @tagName(coverage.part), err });
                    report.has_source_failed = true;
                };
            }
            if (self.isAskedFor(rule)) {
                self.outcome.skipped = report.skipped;
                self.outcome.settled_count = if (report.has_source_failed) 0 else report.settled_count;
            }
        }
        self.memory.forgetUncovered(&self.covered);
        for (self.folders_backed_up.keys()) |folder_index| layout_copy.pruneBackups(self.arena, self.order.io, self.folders[folder_index].path);
        if (self.outcome.task == .check and self.outcome.written_count > 0) slog.info("Copied EVE settings to {d} file(s)", .{self.outcome.written_count});
        return reports;
    }

    fn isAskedFor(self: *const Pass, rule: *const copy_plan.Rule) bool {
        return switch (self.order.task) {
            .copy => |id| id == rule.id,
            .check, .restore => false,
        };
    }

    /// Keeps the source's window layout for the monitors it was made on, and puts back the one it had on those connected now.
    fn followSetup(self: *Pass, plan: *const copy_plan.RulePlan, owner: Owner, source_character: CharacterId, report: *RuleReport) !void {
        const folder_index = plan.source_folder_index orelse return;
        const folder = &self.folders[folder_index];
        const key = try setup_layouts.sourceKey(self.arena, folder.server, source_character);
        const setup = switch (self.order.setup) {
            .off => return self.memory.forgetLayout(key),
            .unknown => return,
            .known => |setup| if (plan.keeps_source_layout) setup else return self.memory.forgetLayout(key),
        };
        const io = self.order.io;
        const path = try owner.path(self.arena, folder.path);
        var source = switch (try self.finder().find(.windows, owner, path, false)) {
            .known => |source| source,
            // copyCoverage reports it.
            .in_use, .missing => return,
        };
        const has_kept = try setup_layouts.isKept(self.arena, io, key, setup);
        const step = setup_layouts.decide(self.memory.layouts.get(key), source.fingerprint, setup, has_kept);
        if (step.keep_for) |made_on| {
            const settings = source.load(self.arena, io) catch |err| switch (err) {
                // EVE saved it just now, so the next pass finds it.
                error.SourceChanged => return,
                else => return err,
            };
            try setup_layouts.keep(self.arena, io, key, made_on, settings);
            try self.memory.setLayout(key, .{ .setup = made_on, .fingerprint = source.fingerprint });
            slog.info("Kept a changed window layout for monitor setup {x:0>16}", .{made_on.value});
        }
        if (step.next == .done or try self.noteSourceClients(report, owner)) return;
        const kept = if (step.next == .restore) try setup_layouts.read(self.arena, io, key, setup) else null;
        const fingerprint = if (kept) |kept_layout| try self.switchLayout(&source, kept_layout, folder_index, owner, report) orelse return else source.fingerprint;
        try self.memory.setLayout(key, .{ .setup = setup, .fingerprint = fingerprint });
        // Before the copies, as a run cut short among them would take the layout for the old monitors'.
        self.memory.save(io);
    }

    /// Puts `kept` in the source's file and returns the fingerprint it then has, or null if the file was left alone.
    fn switchLayout(self: *Pass, source: *copy_source.Source, kept: marshal.Dict, folder_index: usize, owner: Owner, report: *RuleReport) !?layout.Fingerprint {
        const settings = source.load(self.arena, self.order.io) catch |err| switch (err) {
            error.SourceChanged => return null,
            else => return err,
        };
        switch (try layout_copy.copyInto(self.arena, self.order.io, .windows, kept, source.path, .{ .taken_at = self.taken_at, .kind = .automatic })) {
            .written => {
                self.outcome.switched_count += 1;
                try self.folders_backed_up.put(self.arena, folder_index, {});
                slog.info("Put back the window layout of the monitors connected now", .{});
            },
            .unchanged => {},
            .locked => {
                try report.skipped.locked.put(self.report_arena, owner, {});
                return null;
            },
            .missing => return null,
        }
        // What the kept layout lacks stayed as it was in the file.
        return try layout.fingerprint(self.arena, .windows, try layout.copy(self.arena, .windows, kept, settings));
    }

    fn copyCoverage(self: *Pass, rule: *const copy_plan.Rule, source_folder_index: usize, coverage: *const copy_plan.Coverage, report: *RuleReport) !void {
        const is_asked_for = self.isAskedFor(rule);
        var newest_copy: u64 = if (report.copied_at) |stamp| stamp.order() else 0;
        const paths = try self.arena.alloc([]const u8, coverage.targets.items.len);
        for (coverage.targets.items, paths) |target, *path| {
            path.* = try target.owner.path(self.arena, self.folders[target.folder_index].path);
            try self.covered.put(self.arena, path.*, {});
        }

        const source_path = try coverage.source.path(self.arena, self.folders[source_folder_index].path);
        var found = try self.finder().find(coverage.part, coverage.source, source_path, is_asked_for);
        switch (found) {
            .known => |*source| for (coverage.targets.items, paths) |target, path| {
                const copied = self.memory.copied.get(path);
                if (!is_asked_for and !Copied.isDueFor(copied, source.fingerprint, rule.is_automatic)) {
                    if (copied) |previous| {
                        if (previous.state == .failed) try report.skipped.failed.put(self.report_arena, target.owner, {});
                    }
                    continue;
                }
                const was_asked_for = is_asked_for or (if (copied) |previous| previous.state == .asked_for else false);
                const is_ready = !try self.noteClients(&report.skipped, target.owner);
                if (!is_ready) {
                    if (is_asked_for) try self.memory.ask(path);
                    continue;
                }
                const settings = source.load(self.arena, self.order.io) catch |err| switch (err) {
                    // EVE saved it just now, so the next pass finds it.
                    error.SourceChanged => break,
                    else => return err,
                };
                const kind: dated_backup.Kind = if (was_asked_for) .user else .automatic;
                const outcome = layout_copy.copyInto(self.arena, self.order.io, coverage.part, settings, path, .{ .taken_at = self.taken_at, .kind = kind }) catch |err| {
                    slog.err("Failed to copy to '{s}': {}", .{ path, err });
                    try report.skipped.failed.put(self.report_arena, target.owner, {});
                    try self.memory.setCopied(path, .{ .state = .failed, .fingerprint = source.fingerprint, .copied_at = if (copied) |previous| previous.copied_at else 0 });
                    continue;
                };
                switch (outcome) {
                    .written, .unchanged => {
                        if (outcome == .written) {
                            self.outcome.written_count += 1;
                            if (kind == .automatic) try self.folders_backed_up.put(self.arena, target.folder_index, {});
                        }
                        const previous_copy = if (copied) |previous| previous.copied_at else 0;
                        try self.memory.setCopied(path, .{ .state = .copied, .fingerprint = source.fingerprint, .copied_at = if (outcome == .written) self.taken_at.order() else previous_copy });
                    },
                    .locked => try report.skipped.locked.put(self.report_arena, target.owner, {}),
                    // Deleted since the folder was read.
                    .missing => {},
                }
            },
            .in_use => _ = try self.noteSourceClients(report, coverage.source),
            .missing => report.has_source_failed = true,
        }
        for (paths) |path| {
            const copied = self.memory.copied.get(path) orelse continue;
            newest_copy = @max(newest_copy, copied.copied_at);
            if (copied.state == .copied) report.settled_count += 1;
        }
        if (newest_copy != 0) report.copied_at = .fromOrder(newest_copy);
    }

    /// Puts the files back, and leaves them so until the source they'd be copied from changes.
    fn restore(self: *Pass, request: *const Restore) !void {
        const skipped = &self.outcome.skipped;
        var restored: std.ArrayList(Owner) = .empty;
        for (try layout_copy.backupsIn(self.arena, self.order.io, request.profile_dir, request.set)) |*backup| {
            if (try self.noteClients(skipped, backup.owner)) continue;
            const path = try backup.owner.path(self.arena, request.profile_dir);
            const outcome = layout_copy.restoreFile(self.arena, self.order.io, request.profile_dir, backup, path) catch |err| {
                slog.err("Failed to restore '{s}': {}", .{ path, err });
                try skipped.failed.put(self.report_arena, backup.owner, {});
                continue;
            };
            switch (outcome) {
                .written, .unchanged => {
                    self.outcome.written_count += 1;
                    try restored.append(self.arena, backup.owner);
                },
                .locked => try skipped.locked.put(self.report_arena, backup.owner, {}),
                .missing => {},
            }
        }
        // Only once all are back, as one may be another's source.
        for (restored.items) |owner| try self.settle(request.profile_dir, owner, try owner.path(self.arena, request.profile_dir));
    }

    /// Counts the file at `path` as already given what its rule's source holds now.
    fn settle(self: *Pass, profile_dir: []const u8, owner: Owner, path: []const u8) !void {
        for (self.plans) |*plan| {
            for (plan.coverages.items) |*coverage| {
                const is_covered = for (coverage.targets.items) |target| {
                    if (std.meta.eql(target.owner, owner) and std.mem.eql(u8, self.folders[target.folder_index].path, profile_dir)) break true;
                } else false;
                if (!is_covered) continue;
                const source_path = try coverage.source.path(self.arena, self.folders[plan.source_folder_index.?].path);
                const fingerprint = switch (try self.finder().find(coverage.part, coverage.source, source_path, false)) {
                    .known => |source| source.fingerprint,
                    // What its client is about to save is a change of its own.
                    .in_use, .missing => if (self.memory.sources.get(source_path)) |seen| seen.fingerprint else return,
                };
                const copied_at = if (self.memory.copied.get(path)) |previous| previous.copied_at else 0;
                return self.memory.setCopied(path, .{ .state = .copied, .fingerprint = fingerprint, .copied_at = copied_at });
            }
        }
    }

    fn finder(self: *const Pass) copy_source.Finder {
        return .{ .arena = self.arena, .io = self.order.io, .memory = self.memory, .clients = self.clients, .accounts = &self.order.accounts };
    }

    /// Whether a running client may write `owner`'s file, noting it and each that may.
    fn noteClients(self: *Pass, skipped: *Skipped, owner: Owner) !bool {
        var is_in_use = false;
        for (try self.clients.get()) |*client| {
            if (!owner.mayBeWrittenBy(client, &self.order.accounts)) continue;
            is_in_use = true;
            try skipped.clients.put(self.report_arena, client.process_id, {});
        }
        if (is_in_use) try skipped.in_use.put(self.report_arena, owner, {});
        return is_in_use;
    }

    /// Whether a running client may write `source`'s file, noting each that may.
    fn noteSourceClients(self: *Pass, report: *RuleReport, source: Owner) !bool {
        var is_in_use = false;
        for (try self.clients.get()) |*client| {
            if (!source.mayBeWrittenBy(client, &self.order.accounts)) continue;
            is_in_use = true;
            try report.source_clients.put(self.report_arena, client.process_id, {});
        }
        return is_in_use;
    }
};

/// A PassJob's work; owns `order`.
pub fn run(job: PassJob.Run, order: Order) void {
    var owned = order;
    defer owned.arena.deinit();
    const report = makeReport(job.allocator(), &owned) catch |err| {
        slog.err("Failed to copy EVE settings: {}", .{err});
        job.fail();
        return;
    };
    job.deliver(report);
}

/// The caller destroys the result.
pub fn makeReport(allocator: std.mem.Allocator, order: *Order) !*Report {
    const report = try allocator.create(Report);
    report.* = .{ .allocator = allocator, .arena = .init(allocator), .outcome = .{ .task = order.task } };
    errdefer report.destroy();
    const arena = order.arena.allocator();
    var clients: running_clients.Snapshot = .{ .arena = arena };
    var memory: copy_memory.Memory = .load(arena, order.io);
    const folders = try findFolders(arena, order.io, order.environ_map);
    var pass: Pass = .{
        .arena = arena,
        .report_arena = report.arena.allocator(),
        .order = order,
        .folders = folders,
        .plans = try copy_plan.make(arena, order.rules, folders, &order.accounts),
        .clients = &clients,
        .memory = &memory,
        .outcome = &report.outcome,
        .taken_at = try .now(),
    };
    // Kept even if the pass fails partway, or what it did copy would be copied again.
    defer memory.save(order.io);
    switch (order.task) {
        .check, .copy => {},
        .restore => |restore| try pass.restore(&restore),
    }
    report.rules = try pass.copyDue();
    return report;
}

/// Every EVE settings profile and the files in it, in `arena`.
pub fn findFolders(arena: std.mem.Allocator, io: std.Io, environ_map: *const std.process.Environ.Map) ![]const copy_plan.Folder {
    const profiles = try settings_profiles.scanProfiles(arena, io, environ_map);
    var folders: std.ArrayList(copy_plan.Folder) = .empty;
    for (profiles) |profile| {
        const path = std.Io.Dir.path.dirname(profile.path) orelse continue;
        const folder = readFolder(arena, io, path, &profile) catch |err| {
            slog.warn("Failed to list the EVE settings in '{s}': {}", .{ path, err });
            continue;
        };
        try folders.append(arena, folder);
    }
    return folders.items;
}

/// In `arena`, borrowing `path` and the strings of `profile`.
fn readFolder(arena: std.mem.Allocator, io: std.Io, path: []const u8, profile: *const settings_profiles.Profile) !copy_plan.Folder {
    var characters: std.ArrayList(copy_plan.CharacterFile) = .empty;
    var accounts: std.ArrayList(AccountId) = .empty;
    var dir = try std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const owner = Owner.parse(entry.name) orelse continue;
        switch (owner) {
            .character => |character| {
                const stat = try dir.statFile(io, entry.name, .{});
                try characters.append(arena, .{ .character = character, .modified_at = stat.mtime.nanoseconds });
            },
            .account => |account| try accounts.append(arena, account),
        }
    }
    return .{ .path = path, .label = profile.label, .server = profile.server, .characters = characters.items, .accounts = accounts.items };
}

fn destroyReport(_: std.mem.Allocator, report: *Report) void {
    report.destroy();
}

//! Fetches ESI's sov campaigns on their own, fast enough for a running timer's scores, on a background thread, and hands each to the main thread.
const std = @import("std");
const http_client = @import("../platform/http_client.zig");
const campaigns_mod = @import("campaigns.zig");
const background = @import("../util/background.zig");
const log = @import("../log.zig");

const Campaigns = campaigns_mod.Campaigns;
const slog = log.Scoped("map");

const CAMPAIGNS_URL = "https://esi.evetech.net/latest/sovereignty/campaigns/?datasource=tranquility";
/// ESI renews the reply every 5 s, and its sovereignty group allows a full reply every 3 s; this spends about a third of that.
const LIVE_INTERVAL_MS: u64 = 10 * std.time.ms_per_s;
const RETRY_INTERVAL_MS: u64 = std.time.ms_per_min;

const FetchJob = background.Job(Campaigns, destroyCampaigns);

pub const CampaignsFeed = struct {
    /// Main thread only.
    next_fetch_ms: u64 = 0,
    job: FetchJob = .{},

    /// A fetch still going frees what it fetches.
    pub fn deinit(self: *CampaignsFeed) void {
        self.job.deinit();
    }

    /// Per tick while a running timer shows: starts a fetch once one is due.
    pub fn poll(self: *CampaignsFeed, allocator: std.mem.Allocator, now_ms: u64) void {
        if (self.job.takeFailure()) self.next_fetch_ms = now_ms + RETRY_INTERVAL_MS;
        if (now_ms < self.next_fetch_ms or self.job.isBusy()) return;
        self.next_fetch_ms = now_ms + LIVE_INTERVAL_MS;
        self.job.start(allocator, fetchThread, .{}) catch |err| {
            slog.err("Failed to fetch sov campaigns: {}", .{err});
        };
    }

    /// The caller owns the result, and frees it with the allocator poll was given.
    pub fn take(self: *CampaignsFeed) ?*Campaigns {
        return self.job.take();
    }
};

fn destroyCampaigns(allocator: std.mem.Allocator, campaigns: *Campaigns) void {
    allocator.destroy(campaigns);
}

fn fetchThread(run: FetchJob.Run) void {
    const campaigns = fetchCampaigns(run.allocator()) catch |err| {
        slog.warn("Failed to fetch sov campaigns: {}", .{err});
        run.fail();
        return;
    };
    run.deliver(campaigns);
}

/// Caller destroys the result.
fn fetchCampaigns(allocator: std.mem.Allocator) !*Campaigns {
    var session: http_client.Session = try .init();
    defer session.deinit();
    const body = try session.fetch(allocator, CAMPAIGNS_URL, .{});
    defer allocator.free(body);
    const campaigns = try allocator.create(Campaigns);
    errdefer allocator.destroy(campaigns);
    campaigns.* = try .parse(allocator, body);
    return campaigns;
}

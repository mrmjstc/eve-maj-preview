//! The types and defaults settings share; enum tags are saved in profiles by their wire.jsonTag names, so renaming one breaks existing profiles.
const std = @import("std");
const fonts = @import("../platform/fonts.zig");

/// Kept with the other setting types, though defined where platform/ can use it.
pub const FontWeight = fonts.Weight;
/// Every font setting's default: the dialog's bundled face, so all text matches it.
pub const DEFAULT_FONT = fonts.UI_FACE;
/// Every font setting's default size: the dialog's body text size.
pub const DEFAULT_FONT_SIZE: i32 = 12;

pub const BorderStyle = enum {
    solid,
    dashed,
    dotted,
    double,
    diagonal_hatch,
    dash_dot,
    corner_brackets,
};

/// The overlay on characters excluded from hotkey cycling.
pub const ExclusionOverlayStyle = enum {
    x,
    diagonal_slash,
    diagonal_hatch,
    checkerboard,
    solid_tint,
    circle_slash,
    none,
};

/// The overlay on characters given a check mark.
pub const CheckMarkOverlayStyle = enum {
    check,
    circle_check,
    corner_check,
    solid_tint,
    none,
};

/// For restoring and minimizing clients.
pub const AnimationStyle = enum {
    no_animation,
    original_animation,
};

pub const ClickTrigger = enum {
    mouse_down,
    mouse_up,
};

/// The cursor shown over a thumbnail or the client list; `default` leaves the window's own arrow in place.
pub const HoverCursor = enum {
    default,
    hand,
    crosshair,
    move,
    help,
};

pub const TextPosition = enum {
    top_left,
    top_center,
    top_right,
    left_center,
    center,
    right_center,
    bottom_left,
    bottom_center,
    bottom_right,
};

/// What the Map Panel's markers show.
pub const MapMetric = enum { security, ship_kills, pod_kills, npc_kills, npc_delta, jumps, sovereignty, adm, faction_warfare };
/// How far from the nearest client the Intel Panel lists reports.
pub const IntelRange = enum { one_jump, five_jumps, ten_jumps, all };
/// How routes sent from the Map Panel are planned, as the game's autopilot words it.
pub const RoutePreference = enum { shorter, safer, less_secure };
/// How far back the map's kills and jumps reach; longer than an hour needs an Eve Stars token.
pub const TrafficSpan = enum { hour, day, week };

/// A character's own choice of live or blank thumbnail.
pub const PreviewOverride = enum {
    default,
    live,
    blank,

    /// Default follows `is_profile_live`, the profile's own show_live_preview.
    pub fn showsLive(self: PreviewOverride, is_profile_live: bool) bool {
        return switch (self) {
            .default => is_profile_live,
            .live => true,
            .blank => false,
        };
    }
};

/// In the order the Appearance tab offers them.
pub const ViewMode = enum {
    thumbnails,
    client_list,
    thumbnails_and_list,
    nothing,

    pub fn showsThumbnails(self: ViewMode) bool {
        return switch (self) {
            .thumbnails, .thumbnails_and_list => true,
            .client_list, .nothing => false,
        };
    }

    pub fn showsClientList(self: ViewMode) bool {
        return switch (self) {
            .client_list, .thumbnails_and_list => true,
            .thumbnails, .nothing => false,
        };
    }
};

/// How the panels look, in the order the configuration window offers them.
pub const PanelTheme = enum {
    /// Like EVE's own windows.
    eve,
    /// Like the configuration window.
    eve_maj,
};

/// In the order the panel menu and the configuration window offer them.
pub const ListViewOrder = enum {
    configured_characters,
    alphabetical,
    tracked,
};

pub const ListIndicatorStyle = enum {
    dot,
    square,
    none,
};

/// How thumbnails get their position: dragged by hand, or filled into thumbnail spaces.
pub const PlacementMode = enum {
    manual,
    thumbnail_spaces,
};

/// A thumbnail space's fill order: configured character list, or grouped by hotkey group membership.
pub const RegionFitOrder = enum {
    characters,
    hotkey_groups,
};

/// A thumbnail space's fill direction.
pub const RegionFitDirection = enum {
    RowFirst_LTR_TTB,
    RowFirst_RTL_TTB,
    RowFirst_LTR_BTT,
    RowFirst_RTL_BTT,
    ColumnFirst_TTB_LTR,
    ColumnFirst_TTB_RTL,
    ColumnFirst_BTT_LTR,
    ColumnFirst_BTT_RTL,

    /// Its underscores separate the axes rather than words.
    pub const saves_tags_verbatim = true;
};

/// Which releases the update check offers; Dev adds the prereleases made between releases.
pub const UpdateChannel = enum { stable, dev };

/// The app's language, in the configuration window and on-screen hints; each has its own file in src/lang/.
pub const Language = enum {
    en,
    de,
    es,
    fr,
    pl,
    pt,
    ru,

    /// ISO 639-1 codes, which are lowercase.
    pub const saves_tags_verbatim = true;
};

/// How old fetched ore prices get before they're fetched again in the background.
pub const OrePriceRefresh = enum {
    never,
    one_day,
    seven_days,
    thirty_days,

    /// Null for Never.
    pub fn maxAgeSeconds(self: OrePriceRefresh) ?i64 {
        return switch (self) {
            .never => null,
            .one_day => std.time.s_per_day,
            .seven_days => 7 * std.time.s_per_day,
            .thirty_days => 30 * std.time.s_per_day,
        };
    }
};

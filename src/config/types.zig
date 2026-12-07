//! The types and defaults settings share; enum tag names are saved in profiles, so renaming a tag breaks existing profiles.
const std = @import("std");
const fonts = @import("../platform/fonts.zig");

/// Kept with the other setting types, though defined where platform/ can use it.
pub const FontWeight = fonts.FontWeight;
/// Every font setting's default: the dialog's bundled face, so all text matches it.
pub const DEFAULT_FONT = fonts.UI_FACE;
/// Every font setting's default size, the dialog's body text's.
pub const DEFAULT_FONT_SIZE: i32 = 12;

pub const BorderStyle = enum {
    Solid,
    Dashed,
    Dotted,
    Double,
    DiagonalHatch,
    DashDot,
    CornerBrackets,
};

/// The overlay on characters excluded from hotkey cycling.
pub const ExclusionOverlayStyle = enum {
    X,
    DiagonalSlash,
    DiagonalHatch,
    Checkerboard,
    SolidTint,
    CircleSlash,
    None,
};

/// The overlay on characters given a check mark.
pub const CheckMarkOverlayStyle = enum {
    Check,
    CircleCheck,
    CornerCheck,
    SolidTint,
    None,
};

/// For restoring and minimizing clients.
pub const AnimationStyle = enum {
    NoAnimation,
    OriginalAnimation,
};

pub const ClickTrigger = enum {
    MouseDown,
    MouseUp,
};

/// System cursor shown while hovering a thumbnail; `Default` leaves the window class's arrow in place.
pub const HoverCursor = enum {
    Default,
    Hand,
    Crosshair,
    Move,
    Help,
};

pub const TextPosition = enum {
    TopLeft,
    TopCenter,
    TopRight,
    LeftCenter,
    Center,
    RightCenter,
    BottomLeft,
    BottomCenter,
    BottomRight,
};

/// What the Map Panel's markers show; saved into profiles by name.
pub const MapMetric = enum { Security, ShipKills, PodKills, NpcKills, NpcDelta, Jumps, Sovereignty, FactionWarfare };
/// How far from the nearest client the Intel Panel lists reports; saved into profiles by name.
pub const IntelRange = enum { OneJump, FiveJumps, TenJumps, All };
/// How routes sent from the Map Panel are planned, as the game's autopilot words it; saved into profiles by name.
pub const RoutePreference = enum { Shorter, Safer, LessSecure };
/// How far back the map's kills and jumps reach, past Hour with an Eve Stars token; saved into profiles by name.
pub const TrafficSpan = enum { Hour, Day, Week };

/// A character's own choice of live or blank thumbnail; saved into profiles by name.
pub const PreviewOverride = enum {
    Default,
    Live,
    Blank,

    /// Default follows `is_profile_live`, the profile's own show_live_preview.
    pub fn showsLive(self: PreviewOverride, is_profile_live: bool) bool {
        return switch (self) {
            .Default => is_profile_live,
            .Live => true,
            .Blank => false,
        };
    }
};

/// In the order the Display tab offers them.
pub const ViewMode = enum {
    Thumbnails,
    ClientList,
    /// The list follows the thumbnails' colours and auto-hide rather than its own.
    ThumbnailsAndList,
    Nothing,

    pub fn showsThumbnails(self: ViewMode) bool {
        return switch (self) {
            .Thumbnails, .ThumbnailsAndList => true,
            .ClientList, .Nothing => false,
        };
    }

    pub fn showsClientList(self: ViewMode) bool {
        return switch (self) {
            .ClientList, .ThumbnailsAndList => true,
            .Thumbnails, .Nothing => false,
        };
    }
};

/// In the order the panel menu and the configuration window offer them.
pub const ListViewOrder = enum {
    ConfiguredCharacters,
    Alphabetical,
    Tracked,
};

pub const ListIndicatorStyle = enum {
    Dot,
    Square,
    None,
};

/// How thumbnails get their position: dragged by hand, or filled into thumbnail spaces.
pub const PlacementMode = enum {
    Manual,
    ThumbnailSpaces,
};

/// A thumbnail space's fill order: configured character list, or grouped by hotkey group membership.
pub const RegionFitOrder = enum {
    Characters,
    HotkeyGroups,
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
pub const UpdateChannel = enum { Stable, Dev };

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

/// How old fetched ore prices get before they're fetched again in the background; saved by name.
pub const OrePriceRefresh = enum {
    Never,
    OneDay,
    SevenDays,
    ThirtyDays,

    /// Null for Never.
    pub fn maxAgeSeconds(self: OrePriceRefresh) ?i64 {
        return switch (self) {
            .Never => null,
            .OneDay => std.time.s_per_day,
            .SevenDays => 7 * std.time.s_per_day,
            .ThirtyDays => 30 * std.time.s_per_day,
        };
    }
};

const std = @import("std");

pub const Platform = enum { windows, linux };

pub const Source = enum { steam, manual, heroic };

pub const Steam = struct {
    app_id: []const u8,
    root: []const u8,
    steamapps: []const u8,
    compat_tool: ?[]const u8 = null,
};

pub const Store = enum { epic, gog, amazon, sideload };

pub const HeroicRunner = struct {
    kind: Kind,
    bin: []const u8,

    pub const Kind = enum { proton, wine };
};

pub const Heroic = struct {
    store: Store,
    app_id: []const u8,
    root: []const u8,
    prefix: []const u8 = "",
    runner: ?HeroicRunner = null,
};

pub const Game = struct {
    id: []const u8,
    name: []const u8,
    source: Source,
    platform: Platform,
    install_dir: []const u8,
    exe: ?[]const u8 = null,
    args: []const u8 = "",
    workdir: ?[]const u8 = null,
    art: ?[]const u8 = null,
    env: []const []const u8 = &.{},
    steam: ?Steam = null,
    heroic: ?Heroic = null,

    pub fn origin(g: Game) []const u8 {
        if (g.heroic) |h| return switch (h.store) {
            .epic => "Epic, through Heroic",
            .gog => "GOG, through Heroic",
            .amazon => "Amazon, through Heroic",
            .sideload => "Heroic",
        };
        return if (g.source == .steam) "Steam" else "your library";
    }

    pub fn lessThan(_: void, a: Game, b: Game) bool {
        return std.ascii.lessThanIgnoreCase(a.name, b.name);
    }
};

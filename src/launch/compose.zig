const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Environ = std.process.Environ;
const game_mod = @import("../library/game.zig");
const Game = game_mod.Game;
const Platform = game_mod.Platform;
const steam = @import("../library/steam.zig");
const heroic = @import("../library/heroic.zig");
const legendary = @import("legendary.zig");
const proton = @import("../runner/proton.zig");
const paths = @import("../paths.zig");
const choices_mod = @import("../config/choices.zig");
const Choices = choices_mod.Choices;
const plan = @import("plan.zig");
const gamescope = @import("gamescope.zig");
const display = @import("display.zig");
const anticheat = @import("../hooks/anticheat.zig");
const inject_env = @import("../inject/env.zig");
const optiscaler = @import("../hooks/optiscaler.zig");
const settings_mod = @import("../config/settings.zig");
const steam_overlay = @import("steam_overlay.zig");
const translators = @import("../runner/translators.zig");
const steam_runtime = @import("../runner/steam_runtime.zig");
const jobs = @import("../jobs.zig");
const stop = @import("stop.zig");
const localfs = @import("../hooks/localfs.zig");
const preload_mod = @import("../hooks/preload.zig");
const venus = @import("../hooks/venus.zig");
const ea_app = @import("ea_app.zig");

const hud_var = "DXVK_HUD";
const hud_value = "fps,frametimes";

pub const Error = error{
    NoExecutable,
    NoProton,
    NoSteam,
    NoGamescope,
    OptiScalerUnavailable,
    NativeGameOnWine,
};

pub const Outcome = struct {
    input: plan.Input,
    setup: ?plan.Input = null,
    runner_name: []const u8,
};

pub const Overrides = struct {
    output: ?gamescope.Mode = null,
    extra_args: []const []const u8 = &.{},
    inject_dlls: []const []const u8 = &.{},
    overlay: bool = false,
    optiscaler_dir: ?[]const u8 = null,
    dry_run: bool = false,
    job: ?jobs.Job = null,
};

pub fn overlayDirs(arena: Allocator, env: *const Environ.Map, game_id: []const u8) !struct { upper: []const u8, work: []const u8 } {
    const data = try paths.dir(arena, env, .data);
    const base = try std.fs.path.join(arena, &.{ data, "overlay", try choices_mod.slug(arena, game_id) });
    return .{
        .upper = try std.fs.path.join(arena, &.{ base, "upper" }),
        .work = try std.fs.path.join(arena, &.{ base, "work" }),
    };
}

pub fn stopMatch(arena: Allocator, env: *const Environ.Map, game_id: []const u8) !stop.Match {
    const dirs = try overlayDirs(arena, env, game_id);
    return stop.match(arena, game_id, dirs.upper);
}

pub fn resetOptiScaler(arena: Allocator, io: Io, env: *const Environ.Map, game: Game) !bool {
    const exe = game.exe orelse return error.NoExecutable;
    const exe_rel = try optiscaler.targetWithin(arena, io, game.install_dir, exe) orelse return error.ExeOutsideInstall;
    const dirs = try overlayDirs(arena, env, game.id);
    return optiscaler.resetSettings(arena, io, dirs.upper, exe_rel);
}

fn hooks(arena: Allocator, io: Io, env: *const Environ.Map, game: Game, runner: plan.Runner, over: Overrides) !struct { inject: ?plan.Inject, overlay: ?plan.Overlay } {
    if (over.inject_dlls.len == 0 and !over.overlay) return .{ .inject = null, .overlay = null };
    if (anticheat.detect(io, game.install_dir)) |marker| {
        std.log.err("{s} ships {s}", .{ game.name, marker });
        return error.AntiCheat;
    }
    const self_dir = try std.process.executableDirPathAlloc(io, arena);

    var inject: ?plan.Inject = null;
    if (over.inject_dlls.len > 0) {
        if (runner == .native) return error.InjectNeedsWine;
        const injector = try std.fs.path.join(arena, &.{ self_dir, inject_env.exe_name });
        Io.Dir.cwd().access(io, injector, .{}) catch return error.NoInjector;
        const dlls = try arena.alloc([]const u8, over.inject_dlls.len);
        for (over.inject_dlls, dlls) |given, *dll| {
            dll.* = Io.Dir.cwd().realPathFileAlloc(io, given, arena) catch return error.DllNotFound;
        }
        inject = .{ .injector = injector, .dlls = dlls };
    }

    var ovl: ?plan.Overlay = null;
    if (over.overlay) {
        const dirs = try overlayDirs(arena, env, game.id);
        const exe_rel = try optiscaler.targetWithin(arena, io, game.install_dir, game.exe.?);
        if (over.optiscaler_dir != null and exe_rel == null) return error.ExeOutsideInstall;
        if (!over.dry_run) {
            if ((try stop.holders(arena, io, dirs.upper)).len > 0) return error.OverlayInUse;
            try Io.Dir.cwd().createDirPath(io, dirs.upper);
            try Io.Dir.cwd().createDirPath(io, dirs.work);
            if (over.optiscaler_dir) |release| try optiscaler.stage(arena, io, release, dirs.upper, exe_rel.?);
        }
        ovl = .{
            .veneer = try std.process.executablePathAlloc(io, arena),
            .lower = game.install_dir,
            .upper = dirs.upper,
            .work = dirs.work,
        };
    }
    return .{ .inject = inject, .overlay = ovl };
}

pub const RunnerKind = union(enum) {
    auto,
    native,
    wine: []const u8,
    named: []const u8,
};

pub fn runnerKind(runner: []const u8) RunnerKind {
    if (runner.len == 0 or std.mem.eql(u8, runner, "auto")) return .auto;
    if (std.mem.eql(u8, runner, "native")) return .native;
    if (std.mem.indexOfScalar(u8, runner, '/') != null) return .{ .wine = runner };
    return .{ .named = runner };
}

pub fn runsNatively(kind: RunnerKind, platform: Platform) bool {
    return switch (kind) {
        .native => true,
        .auto => platform == .linux,
        .wine, .named => false,
    };
}

pub fn compose(
    arena: Allocator,
    io: Io,
    env: *const Environ.Map,
    game: Game,
    choices: Choices,
    over: Overrides,
) !Outcome {
    const exe = game.exe orelse return error.NoExecutable;
    const home = env.get("HOME") orelse "/";
    const heroic_tool = heroicTool(io, game);
    var kind = runnerKind(choices.runner);
    if (kind == .auto and game.platform == .windows) if (heroic_tool) |t| if (t.kind == .wine) {
        kind = .{ .wine = t.bin };
    };

    var runner: plan.Runner = undefined;
    var runner_name: []const u8 = undefined;
    var native_dlls: []const []const u8 = &.{};
    if (runsNatively(kind, game.platform)) {
        if (game.platform == .windows) return error.NativeGameOnWine;
        runner = .{ .native = .{ .runtime = try steamRuntime(arena, io, game) } };
        runner_name = "native";
    } else switch (kind) {
        .wine => |binary| {
            const prefix = try prefixFor(arena, io, env, game, .wine, over.dry_run);
            runner = .{ .wine = .{ .binary = binary, .prefix = prefix } };
            runner_name = binary;
            if (heroicPrefix(game, .wine) == null or try translators.mayInstallInto(arena, io, prefix)) {
                native_dlls = translators.setUp(arena, arena, io, env, binary, prefix, over.dry_run, over.job) catch |err| blk: {
                    std.log.warn("DirectX games may fall back to WineD3D: {s}", .{translators.explain(err) orelse @errorName(err)});
                    break :blk &.{};
                };
            }
        },
        else => {
            const locations = try steam.locate(arena, io, home);
            const tools = try proton.discover(arena, io, locations, try heroic.protonDirs(arena, env));
            const wanted: ?[]const u8 = switch (kind) {
                .named => |n| n,
                else => if (game.steam) |s| s.compat_tool else null,
            };
            const from_heroic: ?proton.Tool = if (kind == .auto and heroic_tool != null) proton.fromScript(heroic_tool.?.bin) else null;
            const tool = from_heroic orelse proton.forGame(tools, wanted) orelse
                return if (locations.len == 0) error.NoSteam else error.NoProton;
            if (kind == .auto and heroic_tool == null) if (game.heroic) |h| if (h.runner) |r| {
                std.log.warn("{s}, which Heroic uses for this game, is missing; using {s}", .{ r.bin, tool.name });
            };
            if (kind == .named and !std.mem.eql(u8, tool.name, kind.named) and
                !(tool.internal != null and std.mem.eql(u8, tool.internal.?, kind.named)))
            {
                std.log.warn("no Proton named '{s}'; using {s}", .{ kind.named, tool.name });
            }
            runner_name = tool.name;
            const runtime: ?plan.Runtime = switch (try steam_runtime.forTool(arena, io, locations, tool.dir, plan.proton_verb)) {
                .none => null,
                .missing => |id| blk: {
                    std.log.warn("{s} needs the Steam Linux Runtime (app {s}), which is not installed; running Proton without it. Install it from Steam's Tools library", .{ tool.name, id });
                    break :blk null;
                },
                .found => |rt| .{ .dir = rt.dir, .argv = rt.argv },
            };
            runner = .{ .proton = if (game.steam) |s| .{
                .script = tool.script,
                .compat_data = try std.fs.path.join(arena, &.{ s.steamapps, "compatdata", s.app_id }),
                .steam_root = s.root,
                .install_path = game.install_dir,
                .library = s.steamapps,
                .shader_cache = try std.fs.path.join(arena, &.{ s.steamapps, "shadercache", s.app_id }),
                .runtime = runtime,
            } else .{
                .script = tool.script,
                .compat_data = try prefixFor(arena, io, env, game, .proton, over.dry_run),
                .steam_root = if (locations.len > 0) locations[0].root else try std.fs.path.join(arena, &.{ home, ".steam", "steam" }),
                .install_path = if (game.heroic != null) game.install_dir else null,
                .runtime = runtime,
            } };
        },
    }

    var effective = over;
    if (choices.upscaling == .optiscaler) {
        if (runner == .native) return error.OptiScalerNeedsWine;
        const s = settings_mod.load(arena, io, env) catch settings_mod.Settings{};
        if (s.optiscaler_dir.len == 0) return error.OptiScalerNotSet;
        if (!optiscaler.looksLikeRelease(io, s.optiscaler_dir)) return error.OptiScalerMissing;
        effective.overlay = true;
        effective.optiscaler_dir = s.optiscaler_dir;
    }

    var wrappers: []const []const u8 = &.{};
    if (choices.usesGamescope()) {
        const caps = gamescope.probe(arena, io);
        if (!caps.present) return error.NoGamescope;
        wrappers = try gamescope.argv(arena, .{
            .output = over.output orelse display.size(try display.outputs(arena, io), display.parseMode(choices.resolution)),
            .render_scale = choices.gamescopeScale(),
            .filter = switch (choices.upscaling) {
                .fsr => .fsr,
                .nis => .nis,
                else => .linear,
            },
            .hdr = choices.hdr,
            .extra = try plan.splitArgs(arena, choices.gamescope_args),
        }, caps);
    }

    var args: std.ArrayList([]const u8) = .empty;
    try args.appendSlice(arena, try plan.splitArgs(arena, game.args));
    try args.appendSlice(arena, try plan.splitArgs(arena, choices.args));
    try args.appendSlice(arena, over.extra_args);
    var epic: legendary.Launch = .{};
    if (game.heroic) |h| if (h.store == .epic) {
        jobs.step(over.job, .launching, "signing in to Epic");
        epic = try legendary.launch(arena, io, env, h.root, h.app_id, over.dry_run);
        try args.appendSlice(arena, epic.args);
    };

    var vars: std.ArrayList(plan.EnvVar) = .empty;
    try vars.append(arena, .{ .name = stop.env_name, .value = game.id });
    var overridden: std.ArrayList([]const u8) = .empty;
    try overridden.appendSlice(arena, native_dlls);
    if (effective.optiscaler_dir != null) try overridden.append(arena, optiscaler.proxy_dll);
    if (try translators.nativeOverride(arena, overridden.items)) |value| try vars.append(arena, .{ .name = "WINEDLLOVERRIDES", .value = value });
    const prefix = prefixDir(runner);
    const self_dir = try std.process.executableDirPathAlloc(io, arena);
    var preload = env.get("LD_PRELOAD");
    var shimmed = false;
    if (prefix) |dir| {
        if (try localfs.onNetwork(arena, dir)) {
            const libs = try localfs.libraries(arena, io, self_dir);
            if (libs.len == 0) {
                std.log.warn("the Wine prefix {s} is on a network filesystem, and {s} is missing from beside veneer, so Windows programs will see drive C: as a network drive", .{ dir, localfs.lib_name });
            } else {
                preload = try preload_mod.merge(arena, libs, preload);
                shimmed = true;
            }
        }
    }
    const venus_hooks = try venus.forLaunch(arena, io, env, choices.env, choices.vulkan_thunk, self_dir, over.dry_run);
    if (venus_hooks.libs.len > 0) {
        preload = try preload_mod.merge(arena, venus_hooks.libs, preload);
        shimmed = true;
    }
    try vars.appendSlice(arena, venus_hooks.vars);
    const overlay_vars: []const plan.EnvVar = if (game.steam) |s| try steam_overlay.vars(arena, io, s.root, s.app_id, preload) else &.{};
    try vars.appendSlice(arena, overlay_vars);
    if (shimmed and overlay_vars.len == 0) try vars.append(arena, .{ .name = "LD_PRELOAD", .value = preload.? });
    if (runner == .proton) if (game.heroic) |h| try vars.appendSlice(arena, &.{
        .{ .name = "STEAM_COMPAT_APP_ID", .value = "0" },
        .{ .name = "SteamAppId", .value = "0" },
        .{ .name = "SteamGameId", .value = try std.fmt.allocPrint(arena, "heroic-{s}", .{h.app_id}) },
    });
    const player_env = try std.mem.concat(arena, []const u8, &.{ game.env, choices.env });
    if (choices.hud and !venus.taken(env, player_env, hud_var)) try vars.append(arena, .{ .name = hud_var, .value = hud_value });
    for (player_env) |assignment| {
        const v = plan.parseEnvAssignment(assignment) orelse {
            std.log.warn("ignoring '{s}': not NAME=value", .{assignment});
            continue;
        };
        try vars.append(arena, v);
    }

    const h = try hooks(arena, io, env, game, runner, effective);

    const input: plan.Input = .{
        .inject = h.inject,
        .overlay = h.overlay,
        .exe = exe,
        .args = args.items,
        .workdir = game.workdir orelse epic.workdir orelse std.fs.path.dirname(exe) orelse game.install_dir,
        .app_id = if (game.steam) |s| s.app_id else null,
        .runner = runner,
        .wrappers = wrappers,
        .env = vars.items,
        .secret = epic.secret,
    };
    var setup: ?plan.Input = null;
    if (prefix) |dir| {
        if (try ea_app.pending(arena, io, exe, game.install_dir, try systemReg(arena, runner, dir))) |installer| {
            var s = input;
            s.exe = installer.exe;
            s.args = try plan.splitArgs(arena, installer.args);
            s.workdir = std.fs.path.dirname(installer.exe) orelse game.install_dir;
            s.wrappers = &.{};
            s.overlay = null;
            s.inject = null;
            setup = s;
        }
    }
    return .{ .runner_name = runner_name, .input = input, .setup = setup };
}

fn systemReg(arena: Allocator, runner: plan.Runner, prefix: []const u8) ![]const u8 {
    return switch (runner) {
        .proton => std.fs.path.join(arena, &.{ prefix, "pfx", "system.reg" }),
        else => std.fs.path.join(arena, &.{ prefix, "system.reg" }),
    };
}

fn prefixDir(runner: plan.Runner) ?[]const u8 {
    return switch (runner) {
        .proton => |p| p.compat_data,
        .wine => |w| w.prefix,
        .native => null,
    };
}

fn heroicTool(io: Io, game: Game) ?game_mod.HeroicRunner {
    const h = game.heroic orelse return null;
    const runner = h.runner orelse return null;
    Io.Dir.cwd().access(io, runner.bin, .{}) catch return null;
    return runner;
}

pub fn heroicPrefix(game: Game, kind: game_mod.HeroicRunner.Kind) ?[]const u8 {
    const h = game.heroic orelse return null;
    if (h.prefix.len == 0) return null;
    if (h.runner) |r| if (r.kind != kind) return null;
    return h.prefix;
}

fn prefixFor(arena: Allocator, io: Io, env: *const Environ.Map, game: Game, kind: game_mod.HeroicRunner.Kind, dry_run: bool) ![]const u8 {
    const prefix = heroicPrefix(game, kind) orelse return ownPrefix(arena, io, env, game, dry_run);
    if (!dry_run) try Io.Dir.cwd().createDirPath(io, prefix);
    return prefix;
}

fn ownPrefix(arena: Allocator, io: Io, env: *const Environ.Map, game: Game, dry_run: bool) ![]const u8 {
    const data = try paths.dir(arena, env, .data);
    const prefix = try std.fs.path.join(arena, &.{ data, "prefixes", try choices_mod.slug(arena, game.id) });
    if (!dry_run) try Io.Dir.cwd().createDirPath(io, prefix);
    return prefix;
}

fn steamRuntime(arena: Allocator, io: Io, game: Game) !?[]const u8 {
    const s = game.steam orelse return null;
    const script = try std.fs.path.join(arena, &.{ s.root, "ubuntu12_32", "steam-runtime", "run.sh" });
    Io.Dir.cwd().access(io, script, .{}) catch return null;
    return script;
}

pub fn explain(err: anyerror) ?[]const u8 {
    return switch (err) {
        error.NoExecutable => "Veneer does not know this game's executable (its store names none for this platform)",
        error.NoProton => "no Proton is installed: install Proton Experimental from Steam, or pick a Wine binary",
        error.NoSteam => "no Proton and no Steam install found: install Proton from Steam or Heroic, or pick a Wine binary",
        error.NoGamescope => "gamescope is not on PATH: install it with your package manager, or choose the normal display",
        error.OptiScalerNeedsWine => "OptiScaler is a Windows DLL: it works only for Windows games under Proton or Wine",
        error.OptiScalerNotSet => "choose an extracted OptiScaler release first (`veneer optiscaler <folder>`, or the button on the game page)",
        error.OptiScalerMissing => "the OptiScaler folder has no OptiScaler.dll; choose the folder you extracted the release into",
        error.ExeOutsideInstall => "the game's executable is outside its install directory, so OptiScaler cannot be layered beside it",
        error.NativeGameOnWine => "this is a Windows game: it cannot run natively",
        error.SteamNotStarted => "Steam did not start; start it yourself, then try again",
        error.OverlayInUse => "an earlier launch of this game is still running and holds its overlay: press Stop leftover processes (or run `veneer stop <game>`), then try again",
        error.AntiCheat => "the game ships anti-cheat, so Veneer will not inject into it or layer files over it",
        error.NoInjector => "veneer-inject.exe is missing from beside the veneer binary; rebuild with `zig build`",
        error.InjectNeedsWine => "DLL injection works only for Windows games under Proton or Wine",
        error.DllNotFound => "a DLL to inject does not exist",
        error.EaSetupFailed => "the EA app installer did not finish, and this game starts through the EA app; its log is the game's log with .ea-setup in its name",
        else => null,
    };
}

const testing = std.testing;

test "the runner choice reads as auto, native, a Wine path, or a tool name" {
    try testing.expect(runnerKind("auto") == .auto);
    try testing.expect(runnerKind("") == .auto);
    try testing.expect(runnerKind("native") == .native);
    try testing.expectEqualStrings("/opt/wine/bin/wine", runnerKind("/opt/wine/bin/wine").wine);
    try testing.expectEqualStrings("GE-Proton9-20", runnerKind("GE-Proton9-20").named);
}

test "a Heroic prefix serves only the kind of runner that Heroic keeps there" {
    var game: Game = .{
        .id = "gog:1",
        .name = "G",
        .source = .heroic,
        .platform = .windows,
        .install_dir = "/g",
        .heroic = .{ .store = .gog, .app_id = "1", .root = "/h", .prefix = "/p", .runner = .{ .kind = .proton, .bin = "/t/proton" } },
    };
    try testing.expectEqualStrings("/p", heroicPrefix(game, .proton).?);
    try testing.expect(heroicPrefix(game, .wine) == null);
    game.heroic.?.runner = null;
    try testing.expectEqualStrings("/p", heroicPrefix(game, .wine).?);
    game.heroic = null;
    try testing.expect(heroicPrefix(game, .proton) == null);
}

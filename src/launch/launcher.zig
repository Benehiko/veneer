const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Environ = std.process.Environ;
const game_mod = @import("../library/game.zig");
const Game = game_mod.Game;
const Platform = game_mod.Platform;
const exe_mod = @import("../library/exe.zig");
const paths = @import("../paths.zig");
const choices_mod = @import("../config/choices.zig");
const Choices = choices_mod.Choices;
const facts_mod = @import("../compat/facts.zig");
const rules = @import("../compat/rules.zig");
const compose = @import("compose.zig");
const plan = @import("plan.zig");
const execute = @import("execute.zig");
const steam_client = @import("steam_client.zig");
const jobs = @import("../jobs.zig");

pub fn featuresFor(c: Choices, over: compose.Overrides, platform: Platform) rules.Features {
    var f: rules.Features = .empty;
    if (!compose.runsNatively(compose.runnerKind(c.runner), platform)) f.insert(.wine);
    if (c.usesGamescope()) f.insert(.gamescope);
    if (c.usesGamescope() and c.hdr) f.insert(.hdr);
    if (c.upscaling == .optiscaler) {
        f.insert(.optiscaler);
        f.insert(.overlay);
    }
    if (c.hud and c.vulkan_thunk) f.insert(.hud_thunk);
    if (over.overlay) f.insert(.overlay);
    if (over.inject_dlls.len > 0) f.insert(.inject);
    return f;
}

pub fn thunkFits(io: Io, game: Game) bool {
    const path = game.exe orelse return true;
    return !exe_mod.is32BitFile(io, path);
}

pub fn fit(io: Io, game: Game, c: Choices) Choices {
    if (!c.vulkan_thunk or thunkFits(io, game)) return c;
    std.log.info("{s} is a 32-bit program, and FEX has no 32-bit Vulkan thunk, so Veneer leaves vulkan-thunk off", .{game.name});
    var out = c;
    out.vulkan_thunk = false;
    return out;
}

pub fn checks(arena: Allocator, facts: facts_mod.Facts, table: []const rules.Rule, c: Choices, over: compose.Overrides, platform: Platform) Allocator.Error![]const rules.Verdict {
    return rules.evaluate(arena, table, facts, featuresFor(c, over, platform));
}

pub const Prepared = struct {
    plan: plan.Plan,
    setup: ?plan.Plan = null,
    runner_name: []const u8,
};

pub fn prepare(arena: Allocator, io: Io, env: *const Environ.Map, game: Game, c: Choices, over: compose.Overrides) !Prepared {
    const outcome = try compose.compose(arena, io, env, game, c, over);
    return .{
        .plan = try plan.build(arena, outcome.input),
        .setup = if (outcome.setup) |s| try plan.build(arena, s) else null,
        .runner_name = outcome.runner_name,
    };
}

pub fn logDir(arena: Allocator, env: *const Environ.Map) ![]const u8 {
    const state = try paths.dir(arena, env, .state);
    return std.fs.path.join(arena, &.{ state, "logs" });
}

pub fn logPath(arena: Allocator, env: *const Environ.Map, game_id: []const u8) ![]const u8 {
    const name = try std.fmt.allocPrint(arena, "{s}.log", .{try choices_mod.slug(arena, game_id)});
    return std.fs.path.join(arena, &.{ try logDir(arena, env), name });
}

pub fn setupLogPath(arena: Allocator, log_path: []const u8) Allocator.Error![]const u8 {
    const stem = if (std.mem.endsWith(u8, log_path, ".log")) log_path[0 .. log_path.len - ".log".len] else log_path;
    return std.fmt.allocPrint(arena, "{s}.ea-setup.log", .{stem});
}

pub fn start(gpa: Allocator, io: Io, env: *const Environ.Map, game: Game, prepared: Prepared, log_path: []const u8, job: ?jobs.Job) !std.process.Child.Term {
    if (game.steam) |s| {
        if (env.get("HOME")) |home| try steam_client.ensureRunning(io, home, s.root);
    }
    if (prepared.setup) |setup| {
        const setup_log = try setupLogPath(gpa, log_path);
        defer gpa.free(setup_log);
        const term = try execute.run(gpa, io, env, setup, setup_log);
        const ok = switch (term) {
            .exited => |code| code == 0,
            else => false,
        };
        if (!ok) return error.EaSetupFailed;
        jobs.step(job, .running, prepared.runner_name);
    }
    return execute.run(gpa, io, env, prepared.plan, log_path);
}

const testing = std.testing;

test "the EA setup log sits beside the game's log" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings("/l/steam-1.ea-setup.log", try setupLogPath(arena.allocator(), "/l/steam-1.log"));
}

test "features follow the choices and the one-off hooks" {
    const plain = featuresFor(.{}, .{}, .linux);
    try testing.expectEqual(@as(usize, 0), plain.count());
    const fsr = featuresFor(.{ .upscaling = .fsr, .hdr = true }, .{}, .linux);
    try testing.expect(fsr.contains(.gamescope) and fsr.contains(.hdr));
    const hdr_alone = featuresFor(.{ .hdr = true }, .{}, .linux);
    try testing.expect(!hdr_alone.contains(.hdr));
    const opti = featuresFor(.{ .upscaling = .optiscaler }, .{}, .windows);
    try testing.expect(opti.contains(.optiscaler) and opti.contains(.overlay) and !opti.contains(.inject));
    const injected = featuresFor(.{}, .{ .inject_dlls = &.{"/x.dll"} }, .windows);
    try testing.expect(injected.contains(.inject));
    try testing.expect(featuresFor(.{ .hud = true, .vulkan_thunk = true }, .{}, .windows).contains(.hud_thunk));
    try testing.expect(!featuresFor(.{ .hud = true }, .{}, .windows).contains(.hud_thunk));
    try testing.expect(!featuresFor(.{ .vulkan_thunk = true }, .{}, .windows).contains(.hud_thunk));
}

test "Wine checks apply when the game runs through Proton or Wine, not natively" {
    try testing.expect(featuresFor(.{}, .{}, .windows).contains(.wine));
    try testing.expect(!featuresFor(.{}, .{}, .linux).contains(.wine));
    try testing.expect(featuresFor(.{ .runner = "GE-Proton11-11" }, .{}, .linux).contains(.wine));
    try testing.expect(!featuresFor(.{ .runner = "native" }, .{}, .linux).contains(.wine));
}

test "the Vulkan thunk stays on only for games that are not 32-bit programs" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var header: [0x46]u8 = @splat(0);
    @memcpy(header[0..2], "MZ");
    std.mem.writeInt(u32, header[0x3c..0x40], 0x40, .little);
    @memcpy(header[0x40..0x44], "PE\x00\x00");
    std.mem.writeInt(u16, header[0x44..0x46], 0x014c, .little);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "old.exe", .data = &header });
    std.mem.writeInt(u16, header[0x44..0x46], 0x8664, .little);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "new.exe", .data = &header });
    const dir = try tmp.dir.realPathFileAlloc(testing.io, ".", a);
    const game = Game{ .id = "x", .name = "X", .source = .manual, .platform = .windows, .install_dir = dir };
    const on = Choices{ .vulkan_thunk = true, .hud = true };

    var old = game;
    old.exe = try std.fs.path.join(a, &.{ dir, "old.exe" });
    var new = game;
    new.exe = try std.fs.path.join(a, &.{ dir, "new.exe" });
    try testing.expect(!fit(testing.io, old, on).vulkan_thunk);
    try testing.expect(fit(testing.io, old, on).hud);
    try testing.expect(fit(testing.io, new, on).vulkan_thunk);
    try testing.expect(fit(testing.io, game, on).vulkan_thunk);
}

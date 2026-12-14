const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Environ = std.process.Environ;
const heroic = @import("../library/heroic.zig");

const heroic_bins = [_][]const u8{
    "/opt/Heroic",
    "/var/lib/flatpak/app/com.heroicgameslauncher.hgl/current/active/files/bin/heroic",
};
const user_flatpak = ".local/share/flatpak/app/com.heroicgameslauncher.hgl/current/active/files/bin/heroic";

const unpacked = "resources/app.asar.unpacked/build/bin";

const arch_dirs = switch (@import("builtin").cpu.arch) {
    .aarch64 => [_][]const u8{"arm64/linux"},
    else => [_][]const u8{ "x64/linux", "linux" },
};

const password_flag = "-AUTH_PASSWORD=";

pub const Launch = struct {
    args: []const []const u8 = &.{},
    workdir: ?[]const u8 = null,
    secret: ?[]const u8 = null,
};

pub fn parse(arena: Allocator, text: []const u8) !Launch {
    const doc = std.json.parseFromSliceLeaky(std.json.Value, arena, text, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.BadLegendaryOutput,
    };
    if (heroic.field(doc, "egl_parameters") == null) return error.BadLegendaryOutput;
    var out: Launch = .{ .workdir = heroic.string(doc, "working_directory") };
    var args: std.ArrayList([]const u8) = .empty;
    for ([_][]const u8{ "user_parameters", "egl_parameters" }) |key| {
        for (heroic.items(doc, key)) |v| {
            if (v != .string) return error.BadLegendaryOutput;
            try args.append(arena, v.string);
            if (std.mem.startsWith(u8, v.string, password_flag) and v.string.len > password_flag.len) {
                out.secret = v.string[password_flag.len..];
            }
        }
    }
    out.args = args.items;
    return out;
}

fn onPath(arena: Allocator, io: Io, env: *const Environ.Map, name: []const u8) Allocator.Error!?[]const u8 {
    var dirs = std.mem.splitScalar(u8, env.get("PATH") orelse return null, ':');
    while (dirs.next()) |dir| {
        if (!std.fs.path.isAbsolute(dir)) continue;
        const full = try std.fs.path.join(arena, &.{ dir, name });
        Io.Dir.cwd().access(io, full, .{ .execute = true }) catch continue;
        return full;
    }
    return null;
}

pub fn find(arena: Allocator, io: Io, env: *const Environ.Map, root: []const u8) Allocator.Error!?[]const u8 {
    const config = heroic.readJson(arena, io, try std.fs.path.join(arena, &.{ root, "config.json" }));
    if (heroic.string(heroic.field(config, "defaultSettings"), "altLegendaryBin")) |bin| {
        if (Io.Dir.cwd().access(io, bin, .{ .execute = true })) |_| return bin else |_| {}
    }
    var installs: std.ArrayList([]const u8) = .empty;
    if (try onPath(arena, io, env, "heroic")) |link| {
        if (Io.Dir.cwd().realPathFileAlloc(io, link, arena)) |real| {
            try installs.append(arena, std.fs.path.dirname(real) orelse "/");
        } else |_| {}
    }
    try installs.appendSlice(arena, &heroic_bins);
    if (env.get("HOME")) |home| try installs.append(arena, try std.fs.path.join(arena, &.{ home, user_flatpak }));
    for (installs.items) |dir| {
        for (arch_dirs) |arch| {
            const bin = try std.fs.path.join(arena, &.{ dir, unpacked, arch, "legendary" });
            if (Io.Dir.cwd().access(io, bin, .{ .execute = true })) |_| return bin else |_| {}
        }
    }
    return onPath(arena, io, env, "legendary");
}

fn ask(arena: Allocator, io: Io, env: *const Environ.Map, bin: []const u8, app_id: []const u8, offline: bool) !Launch {
    const argv = [_][]const u8{ bin, "launch", app_id, "--json", "--skip-version-check", "--offline" };
    const result = std.process.run(arena, io, .{
        .argv = if (offline) &argv else argv[0 .. argv.len - 1],
        .environ_map = env,
        .stdout_limit = .limited(1 << 20),
        .stderr_limit = .limited(1 << 20),
    }) catch return error.LegendaryFailed;
    switch (result.term) {
        .exited => |code| if (code != 0) return error.LegendaryFailed,
        else => return error.LegendaryFailed,
    }
    return parse(arena, result.stdout);
}

pub fn launch(arena: Allocator, io: Io, env: *const Environ.Map, root: []const u8, app_id: []const u8, dry_run: bool) !Launch {
    const bin = try find(arena, io, env, root) orelse {
        std.log.warn("no Legendary found beside Heroic or on PATH, so the game starts without its Epic sign-in", .{});
        return .{};
    };
    var child_env = try env.clone(arena);
    try child_env.put("LEGENDARY_CONFIG_PATH", try std.fs.path.join(arena, &.{ root, "legendaryConfig", "legendary" }));
    if (!dry_run) {
        if (ask(arena, io, &child_env, bin, app_id, false)) |l| return l else |err| {
            if (err == error.OutOfMemory) return err;
            std.log.warn("could not sign in to Epic ({s}); starting the game offline. If this persists, sign in again in Heroic", .{@errorName(err)});
        }
    }
    return ask(arena, io, &child_env, bin, app_id, true) catch |err| {
        if (err == error.OutOfMemory) return err;
        std.log.warn("Legendary gave no launch arguments ({s}), so the game starts without its Epic sign-in", .{@errorName(err)});
        return .{};
    };
}

const testing = std.testing;

test "the player's and Epic's arguments are kept in order, and the sign-in code is marked secret" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const l = try parse(a,
        \\{"game_parameters": ["-g"], "egl_parameters": ["-AUTH_LOGIN=unused", "-AUTH_PASSWORD=c0de", "-epicapp=X"],
        \\ "working_directory": "/g/x", "user_parameters": ["-u"]}
    );
    try testing.expectEqual(@as(usize, 4), l.args.len);
    try testing.expectEqualStrings("-u", l.args[0]);
    try testing.expectEqualStrings("c0de", l.secret.?);
    try testing.expectEqualStrings("/g/x", l.workdir.?);
    const offline = try parse(a, "{\"egl_parameters\": [\"-AUTH_PASSWORD=\"]}");
    try testing.expect(offline.secret == null);
    try testing.expectError(error.BadLegendaryOutput, parse(a, "Login failed"));
    try testing.expectError(error.BadLegendaryOutput, parse(a, "{}"));
}

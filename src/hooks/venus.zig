const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Environ = std.process.Environ;
const plan = @import("../launch/plan.zig");
const paths = @import("../paths.zig");
const preload = @import("preload.zig");

pub const lib_name = "libveneer-venus.so";

const arch_dirs = [_][]const u8{ "i386", "x86_64", "aarch64" };

pub const thunk_guest_lib = "/usr/share/fex-emu/GuestThunks/libvulkan-guest.so";

pub const thunk_config =
    \\{"Config": {}, "ThunksDB": {"Vulkan": 1}}
    \\
;

pub const async_pipelines: plan.EnvVar = .{ .name = "DXVK_CONFIG", .value = "dxvk.enableAsyncPipelines = True" };

const thunk_config_name = "fex-vulkan-thunk.json";

pub const Hooks = struct {
    libs: []const []const u8 = &.{},
    vars: []const plan.EnvVar = &.{},
};

pub fn forLaunch(
    arena: Allocator,
    io: Io,
    env: *const Environ.Map,
    player_env: []const []const u8,
    thunk: bool,
    self_dir: []const u8,
    dry_run: bool,
) !Hooks {
    if (!virtioGpu(io, "/sys/class/drm")) {
        if (thunk) std.log.warn("vulkan-thunk is on, but this is not a Venus guest, so Veneer leaves FEX's Vulkan thunk off", .{});
        return .{};
    }
    const libs = try preload.libraries(arena, io, self_dir, lib_name, &arch_dirs);
    if (libs.len == 0) std.log.warn("this is a Venus guest, but {s} is missing from beside veneer, so Vulkan calls will queue on the driver's lock", .{lib_name});

    var config: ?[]const u8 = null;
    if (thunk) {
        if (builtin.cpu.arch != .aarch64) {
            std.log.warn("vulkan-thunk is on, but FEX's Vulkan thunk exists only on arm64 guests", .{});
        } else if (Io.Dir.cwd().access(io, thunk_guest_lib, .{})) |_| {
            const dir = try paths.dir(arena, env, .data);
            config = try std.fs.path.join(arena, &.{ dir, thunk_config_name });
            if (!dry_run) try writeConfig(io, dir, config.?);
        } else |_| {
            std.log.warn("vulkan-thunk is on, but {s} is missing; install FEX's thunks", .{thunk_guest_lib});
        }
    }
    const vars = try std.mem.concat(arena, plan.EnvVar, &.{
        try untaken(arena, env, player_env, &.{async_pipelines}),
        try thunkVars(arena, env, player_env, config),
    });
    return .{ .libs = libs, .vars = vars };
}

pub fn thunkVars(
    arena: Allocator,
    env: *const Environ.Map,
    player_env: []const []const u8,
    config: ?[]const u8,
) Allocator.Error![]const plan.EnvVar {
    const path = config orelse return &.{};
    const wanted = [_]plan.EnvVar{
        .{ .name = "FEX_APP_CONFIG", .value = path },
        .{ .name = "VKD3D_FEATURE_LEVEL", .value = "12_1" },
        .{ .name = "VKD3D_SHADER_MODEL", .value = "6_6" },
    };
    if (taken(env, player_env, wanted[0].name)) return &.{};
    return untaken(arena, env, player_env, &wanted);
}

fn untaken(
    arena: Allocator,
    env: *const Environ.Map,
    player_env: []const []const u8,
    wanted: []const plan.EnvVar,
) Allocator.Error![]const plan.EnvVar {
    var out: std.ArrayList(plan.EnvVar) = .empty;
    for (wanted) |v| {
        if (!taken(env, player_env, v.name)) try out.append(arena, v);
    }
    return out.items;
}

pub fn taken(env: *const Environ.Map, player_env: []const []const u8, name: []const u8) bool {
    if (env.get(name) != null) return true;
    for (player_env) |assignment| {
        const v = plan.parseEnvAssignment(assignment) orelse continue;
        if (std.mem.eql(u8, v.name, name)) return true;
    }
    return false;
}

fn writeConfig(io: Io, dir: []const u8, path: []const u8) !void {
    var buf: [256]u8 = undefined;
    if (Io.Dir.cwd().readFile(io, path, &buf)) |have| {
        if (std.mem.eql(u8, have, thunk_config)) return;
    } else |_| {}
    try Io.Dir.cwd().createDirPath(io, dir);
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = thunk_config });
}

pub fn thunkAvailable(io: Io) bool {
    if (builtin.cpu.arch != .aarch64 or !virtioGpu(io, "/sys/class/drm")) return false;
    Io.Dir.cwd().access(io, thunk_guest_lib, .{}) catch return false;
    return true;
}

pub fn virtioGpu(io: Io, drm_dir: []const u8) bool {
    var dir = Io.Dir.cwd().openDir(io, drm_dir, .{ .iterate = true }) catch return false;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |entry| {
        if (!std.mem.startsWith(u8, entry.name, "renderD")) continue;
        var path_buf: [256]u8 = undefined;
        const device = std.fmt.bufPrint(&path_buf, "{s}/device", .{entry.name}) catch continue;
        var dev = dir.openDir(io, device, .{ .iterate = true }) catch continue;
        defer dev.close(io);
        if (driverIs(io, dev, "driver", "virtio_gpu")) return true;
        var children = dev.iterate();
        while (children.next(io) catch null) |child| {
            if (!std.mem.startsWith(u8, child.name, "virtio")) continue;
            var link_buf: [256]u8 = undefined;
            const link = std.fmt.bufPrint(&link_buf, "{s}/driver", .{child.name}) catch continue;
            if (driverIs(io, dev, link, "virtio_gpu")) return true;
        }
    }
    return false;
}

fn driverIs(io: Io, dir: Io.Dir, link: []const u8, name: []const u8) bool {
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const len = dir.readLink(io, link, &buf) catch return false;
    return std.mem.eql(u8, std.fs.path.basename(buf[0..len]), name);
}

const testing = std.testing;

test "a render node whose virtio device runs virtio_gpu is a Venus guest" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.createDirPath(testing.io, "pci/renderD128/device/virtio2");
    try tmp.dir.symLink(testing.io, "../../../bus/pci/drivers/virtio-pci", "pci/renderD128/device/driver", .{});
    try tmp.dir.symLink(testing.io, "../../../../bus/virtio/drivers/virtio_gpu", "pci/renderD128/device/virtio2/driver", .{});
    try tmp.dir.createDirPath(testing.io, "mmio/renderD128/device");
    try tmp.dir.symLink(testing.io, "../../../bus/virtio/drivers/virtio_gpu", "mmio/renderD128/device/driver", .{});
    try tmp.dir.createDirPath(testing.io, "amd/renderD128/device");
    try tmp.dir.createDirPath(testing.io, "amd/card0/device/virtio0");
    try tmp.dir.symLink(testing.io, "../../../bus/pci/drivers/amdgpu", "amd/renderD128/device/driver", .{});
    try tmp.dir.symLink(testing.io, "../../../../bus/virtio/drivers/virtio_gpu", "amd/card0/device/virtio0/driver", .{});
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", a);

    try testing.expect(virtioGpu(testing.io, try std.fs.path.join(a, &.{ root, "pci" })));
    try testing.expect(virtioGpu(testing.io, try std.fs.path.join(a, &.{ root, "mmio" })));
    try testing.expect(!virtioGpu(testing.io, try std.fs.path.join(a, &.{ root, "amd" })));
    try testing.expect(!virtioGpu(testing.io, try std.fs.path.join(a, &.{ root, "missing" })));
}

test "background pipelines yield to the player's own DXVK settings" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var env = Environ.Map.init(a);

    const on = try untaken(a, &env, &.{}, &.{async_pipelines});
    try testing.expectEqual(@as(usize, 1), on.len);
    try testing.expectEqual(@as(usize, 0), (try untaken(a, &env, &.{"DXVK_CONFIG=dxgi.maxFrameRate = 30"}, &.{async_pipelines})).len);

    try env.put("DXVK_CONFIG", "");
    try testing.expectEqual(@as(usize, 0), (try untaken(a, &env, &.{}, &.{async_pipelines})).len);
}

test "the thunk variables yield to the player's own" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var env = Environ.Map.init(a);

    try testing.expectEqual(@as(usize, 0), (try thunkVars(a, &env, &.{}, null)).len);

    const all = try thunkVars(a, &env, &.{}, "/d/fex.json");
    try testing.expectEqual(@as(usize, 3), all.len);
    try testing.expectEqualStrings("/d/fex.json", all[0].value);

    const kept = try thunkVars(a, &env, &.{"VKD3D_FEATURE_LEVEL=12_0"}, "/d/fex.json");
    try testing.expectEqual(@as(usize, 2), kept.len);
    for (kept) |v| try testing.expect(!std.mem.eql(u8, v.name, "VKD3D_FEATURE_LEVEL"));

    try env.put("FEX_APP_CONFIG", "/mine.json");
    try testing.expectEqual(@as(usize, 0), (try thunkVars(a, &env, &.{}, "/d/fex.json")).len);
}

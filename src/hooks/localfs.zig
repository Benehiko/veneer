const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const linux = std.os.linux;
const fs_type = @import("../localfs/fs_type.zig");
const preload_mod = @import("preload.zig");

pub const lib_name = "libveneer-localfs.so";

const arch_dirs = [_][]const u8{ "i386", "x86_64" };

pub fn libraries(arena: Allocator, io: Io, self_dir: []const u8) Allocator.Error![]const []const u8 {
    return preload_mod.libraries(arena, io, self_dir, lib_name, &arch_dirs);
}

pub fn onNetwork(arena: Allocator, path: []const u8) Allocator.Error!bool {
    var at: ?[]const u8 = path;
    while (at) |p| : (at = std.fs.path.dirname(p)) {
        const f_type = typeOf(try arena.dupeSentinel(u8, p, 0)) orelse continue;
        return fs_type.isNetwork(f_type);
    }
    return false;
}

fn typeOf(path: [:0]const u8) ?usize {
    var buf: [16]usize align(8) = undefined;
    const rc = linux.syscall2(.statfs, @intFromPtr(path.ptr), @intFromPtr(&buf));
    if (linux.errno(rc) != .SUCCESS) return null;
    return buf[0];
}

const testing = std.testing;

test {
    _ = fs_type;
}

test "a path that does not exist yet is judged by its nearest existing parent" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", a);
    const parent = typeOf(try a.dupeSentinel(u8, root, 0)).?;
    const missing = try std.fs.path.join(a, &.{ root, "compatdata", "42" });
    try testing.expectEqual(fs_type.isNetwork(parent), try onNetwork(a, missing));
}

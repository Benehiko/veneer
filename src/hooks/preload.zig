const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub fn libraries(arena: Allocator, io: Io, self_dir: []const u8, name: []const u8, arch_dirs: []const []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (arch_dirs) |arch| {
        const full = try std.fs.path.resolve(arena, &.{ self_dir, "..", "lib", "veneer", arch, name });
        Io.Dir.cwd().access(io, full, .{}) catch continue;
        try out.append(arena, full);
    }
    return out.items;
}

pub fn merge(arena: Allocator, libs: []const []const u8, existing: ?[]const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (libs) |lib| {
        if (out.items.len > 0) try out.append(arena, ':');
        try out.appendSlice(arena, lib);
    }
    if (existing) |e| {
        var it = std.mem.tokenizeAny(u8, e, ": ");
        next: while (it.next()) |lib| {
            for (libs) |ours| {
                if (std.mem.eql(u8, std.fs.path.basename(lib), std.fs.path.basename(ours))) continue :next;
            }
            if (out.items.len > 0) try out.append(arena, ':');
            try out.appendSlice(arena, lib);
        }
    }
    return out.items;
}

const testing = std.testing;

test "our libraries go first, once, before the player's" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const libs = [_][]const u8{ "/v/lib/veneer/i386/libveneer-localfs.so", "/v/lib/veneer/x86_64/libveneer-localfs.so" };

    try testing.expectEqualStrings(libs[0] ++ ":" ++ libs[1], try merge(a, &libs, null));
    try testing.expectEqualStrings(
        libs[0] ++ ":" ++ libs[1] ++ ":/usr/lib/libmangohud.so",
        try merge(a, &libs, "/old/x86_64/libveneer-localfs.so /usr/lib/libmangohud.so"),
    );
}

test "a second merge keeps both shims and drops neither" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const localfs = [_][]const u8{"/v/lib/veneer/x86_64/libveneer-localfs.so"};
    const venus = [_][]const u8{ "/v/lib/veneer/x86_64/libveneer-venus.so", "/v/lib/veneer/aarch64/libveneer-venus.so" };

    const once = try merge(a, &localfs, "/usr/lib/libmangohud.so");
    try testing.expectEqualStrings(
        venus[0] ++ ":" ++ venus[1] ++ ":" ++ localfs[0] ++ ":/usr/lib/libmangohud.so",
        try merge(a, &venus, once),
    );
}

test "only the architecture directories that hold the library are listed" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.createDirPath(testing.io, "bin");
    try tmp.dir.createDirPath(testing.io, "lib/veneer/aarch64");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib/veneer/aarch64/libx.so", .data = "" });
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", a);
    const bin = try std.fs.path.join(a, &.{ root, "bin" });

    const found = try libraries(a, testing.io, bin, "libx.so", &.{ "x86_64", "aarch64" });
    try testing.expectEqual(@as(usize, 1), found.len);
    try testing.expectEqualStrings(try std.fs.path.join(a, &.{ root, "lib/veneer/aarch64/libx.so" }), found[0]);
}

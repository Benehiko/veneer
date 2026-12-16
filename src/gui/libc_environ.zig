const std = @import("std");

pub fn detach() error{OutOfMemory}!void {
    const n = std.mem.len(std.c.environ);
    const copy = try std.heap.c_allocator.allocSentinel(?[*:0]u8, n, null);
    @memcpy(copy, std.c.environ[0..n]);
    std.c.environ = copy.ptr;
}

extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
extern "c" fn unsetenv(name: [*:0]const u8) c_int;

test "unsetenv after detach leaves the earlier environment array whole" {
    try std.testing.expectEqual(0, setenv("VENEER_DETACH_TEST", "1", 1));
    const before = std.c.environ[0..std.mem.len(std.c.environ)];
    const kept = try std.testing.allocator.dupe(?[*:0]u8, before);
    defer std.testing.allocator.free(kept);

    try detach();
    try std.testing.expectEqual(0, unsetenv("VENEER_DETACH_TEST"));

    try std.testing.expectEqualSlices(?[*:0]u8, kept, before);
    try std.testing.expect(std.c.getenv("VENEER_DETACH_TEST") == null);
}

const std = @import("std");

pub const panic = std.debug.no_panic;

const rtld_next: ?*anyopaque = @ptrFromInt(std.math.maxInt(usize));
const mutex_adaptive: c_int = 3;
const driver = "libvulkan_virtio";

const Attr = extern struct {
    bytes: [16]u8 align(8) = @splat(0),
};

const DlInfo = extern struct {
    fname: ?[*:0]const u8,
    fbase: ?*anyopaque,
    sname: ?[*:0]const u8,
    saddr: ?*anyopaque,
};

extern "c" fn dladdr(addr: *const anyopaque, info: *DlInfo) c_int;
extern "c" fn pthread_mutexattr_init(attr: *Attr) c_int;
extern "c" fn pthread_mutexattr_destroy(attr: *Attr) c_int;
extern "c" fn pthread_mutexattr_settype(attr: *Attr, kind: c_int) c_int;

const InitFn = *const fn (*anyopaque, ?*const anyopaque) callconv(.c) c_int;

var real_init: ?*anyopaque = null;

fn resolve() ?InitFn {
    if (@atomicLoad(?*anyopaque, &real_init, .acquire)) |p| return @ptrCast(@alignCast(p));
    const p = std.c.dlsym(rtld_next, "pthread_mutex_init") orelse return null;
    @atomicStore(?*anyopaque, &real_init, p, .release);
    return @ptrCast(@alignCast(p));
}

fn fromDriver(addr: usize) bool {
    var info: DlInfo = undefined;
    if (dladdr(@ptrFromInt(addr), &info) == 0) return false;
    const name = std.mem.span(info.fname orelse return false);
    return std.mem.indexOf(u8, std.fs.path.basename(name), driver) != null;
}

export fn pthread_mutex_init(mutex: *anyopaque, attr: ?*const anyopaque) c_int {
    const init = resolve() orelse return @intCast(@backingInt(std.c.E.NOSYS));
    if (attr != null or !fromDriver(@returnAddress())) return init(mutex, attr);
    var adaptive: Attr = .{};
    if (pthread_mutexattr_init(&adaptive) != 0) return init(mutex, null);
    defer _ = pthread_mutexattr_destroy(&adaptive);
    if (pthread_mutexattr_settype(&adaptive, mutex_adaptive) != 0) return init(mutex, null);
    return init(mutex, &adaptive);
}

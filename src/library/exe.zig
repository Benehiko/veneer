const std = @import("std");
const Io = std.Io;
const Platform = @import("game.zig").Platform;

pub fn classify(header: []const u8) ?Platform {
    if (std.mem.startsWith(u8, header, "MZ")) return .windows;
    if (std.mem.startsWith(u8, header, "\x7fELF")) return .linux;
    if (std.mem.startsWith(u8, header, "#!")) return .linux;
    return null;
}

pub fn classifyFile(io: Io, path: []const u8) ?Platform {
    var buf: [4]u8 = undefined;
    const header = Io.Dir.cwd().readFile(io, path, &buf) catch return null;
    return classify(header);
}

pub fn is32Bit(header: []const u8) bool {
    if (!std.mem.startsWith(u8, header, "MZ") or header.len < 0x40) return false;
    const pe = std.mem.readInt(u32, header[0x3c..0x40], .little);
    if (pe > header.len -| 6) return false;
    if (!std.mem.eql(u8, header[pe..][0..4], "PE\x00\x00")) return false;
    return std.mem.readInt(u16, header[pe + 4 ..][0..2], .little) == 0x014c;
}

pub fn is32BitFile(io: Io, path: []const u8) bool {
    var buf: [4096]u8 = undefined;
    const header = Io.Dir.cwd().readFile(io, path, &buf) catch return false;
    return is32Bit(header);
}

const testing = std.testing;

test "the header, not the file name, decides the platform" {
    try testing.expectEqual(Platform.windows, classify("MZ\x90\x00").?);
    try testing.expectEqual(Platform.linux, classify("\x7fELF").?);
    try testing.expectEqual(Platform.linux, classify("#!/bin/sh").?);
    try testing.expect(classify("PK\x03\x04") == null);
    try testing.expect(classify("M") == null);
}

fn peHeader(comptime machine: u16) [0x46]u8 {
    var h: [0x46]u8 = @splat(0);
    h[0] = 'M';
    h[1] = 'Z';
    std.mem.writeInt(u32, h[0x3c..0x40], 0x40, .little);
    @memcpy(h[0x40..0x44], "PE\x00\x00");
    std.mem.writeInt(u16, h[0x44..0x46], machine, .little);
    return h;
}

test "the PE machine field, not the MZ stub, marks a 32-bit program" {
    try testing.expect(is32Bit(&peHeader(0x014c)));
    try testing.expect(!is32Bit(&peHeader(0x8664)));
    const h = peHeader(0x014c);
    try testing.expect(!is32Bit(h[0..0x44]));
    try testing.expect(!is32Bit("MZ\x90\x00"));
    var bad_offset = h;
    std.mem.writeInt(u32, bad_offset[0x3c..0x40], 0xffff_fff0, .little);
    try testing.expect(!is32Bit(&bad_offset));
}

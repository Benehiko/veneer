const std = @import("std");
const Io = std.Io;

pub const pid_file = ".steam/steam.pid";
pub const connection_log = "logs/connection_log.txt";
pub const start_timeout_s = 90;
pub const sign_in_timeout_s = 180;
pub const reconnect_timeout_s = 60;
pub const settle_s = 5;

pub fn parsePid(text: []const u8) ?u32 {
    const pid = std.fmt.parseInt(u32, std.mem.trim(u8, text, " \t\r\n"), 10) catch return null;
    return if (pid == 0) null else pid;
}

pub fn isSteamComm(comm: []const u8) bool {
    const name = std.mem.trim(u8, comm, " \t\r\n");
    return std.mem.eql(u8, name, "steam") or std.mem.eql(u8, name, "steamwebhelper");
}

pub fn running(io: Io, home: []const u8) bool {
    var path_buf: [std.fs.max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrint(&path_buf, "{s}/{s}", .{ home, pid_file }) catch return false;
    var buf: [32]u8 = undefined;
    const pid = parsePid(Io.Dir.cwd().readFile(io, path, &buf) catch return false) orelse return false;
    const comm_path = std.fmt.bufPrint(&path_buf, "/proc/{d}/comm", .{pid}) catch return false;
    var comm_buf: [64]u8 = undefined;
    return isSteamComm(Io.Dir.cwd().readFile(io, comm_path, &comm_buf) catch return false);
}

pub fn lineState(line: []const u8) ?[]const u8 {
    if (line.len == 0 or line[0] != '[') return null;
    const stamp_end = std.mem.indexOfScalar(u8, line, ']') orelse return null;
    const rest = line[stamp_end + 1 ..];
    if (!std.mem.startsWith(u8, rest, " [")) return null;
    const state = rest[2..];
    const comma = std.mem.indexOfScalar(u8, state, ',') orelse return null;
    if (std.mem.indexOfScalar(u8, state[0..comma], ']') != null) return null;
    return state[0..comma];
}

pub fn signedIn(log: []const u8) ?bool {
    var it = std.mem.splitBackwardsScalar(u8, log, '\n');
    while (it.next()) |line| {
        const state = lineState(std.mem.trimEnd(u8, line, "\r")) orelse continue;
        return std.mem.eql(u8, state, "Logged On");
    }
    return null;
}

pub fn logPath(buf: []u8, steam_root: []const u8) ![]const u8 {
    return std.fmt.bufPrint(buf, "{s}/{s}", .{ std.mem.trimEnd(u8, steam_root, "/"), connection_log });
}

fn readLog(io: Io, path: []const u8, arena: std.mem.Allocator) ?[]const u8 {
    return Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(64 << 20)) catch null;
}

fn signedInSince(io: Io, path: []const u8, from: usize) ?bool {
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const log = readLog(io, path, arena_state.allocator()) orelse return null;
    return signedIn(if (from <= log.len) log[from..] else log);
}

fn logSize(io: Io, path: []const u8) usize {
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const log = readLog(io, path, arena_state.allocator()) orelse return 0;
    return log.len;
}

pub fn ready(io: Io, home: []const u8, steam_root: []const u8) bool {
    if (!running(io, home)) return false;
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const path = logPath(&buf, steam_root) catch return true;
    return signedInSince(io, path, 0) orelse true;
}

fn waitForSignIn(io: Io, path: []const u8, from: usize, timeout_s: u32) !bool {
    var waited: u32 = 0;
    while (waited < timeout_s) : (waited += 1) {
        if (signedInSince(io, path, from) orelse false) return true;
        try io.sleep(.fromSeconds(1), .awake);
    }
    std.log.warn("Steam has not signed in after {d} s; starting the game anyway, and it may report you as signed out", .{timeout_s});
    return false;
}

pub fn ensureRunning(io: Io, home: []const u8, steam_root: []const u8) !void {
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const log_path = try logPath(&buf, steam_root);
    if (running(io, home)) {
        if (signedInSince(io, log_path, 0) orelse true) return;
        std.log.info("waiting for Steam to sign in again", .{});
        _ = try waitForSignIn(io, log_path, 0, reconnect_timeout_s);
        return;
    }
    const mark = logSize(io, log_path);
    std.log.info("starting Steam: Steam games need the client for their DRM", .{});
    _ = std.process.spawn(io, .{
        .argv = &.{ "steam", "-silent" },
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
    }) catch return error.SteamNotStarted;
    var waited: u32 = 0;
    while (!running(io, home)) : (waited += 1) {
        if (waited >= start_timeout_s) return error.SteamNotStarted;
        try io.sleep(.fromSeconds(1), .awake);
    }
    std.log.info("waiting for Steam to finish updating and sign in", .{});
    if (try waitForSignIn(io, log_path, mark, sign_in_timeout_s)) try io.sleep(.fromSeconds(settle_s), .awake);
}

pub const proton_experimental_app_id = "1493710";

pub fn installUrl(buf: []u8, app_id: []const u8) ![]const u8 {
    return std.fmt.bufPrint(buf, "steam://install/{s}", .{app_id});
}

pub fn requestInstall(io: Io, app_id: []const u8) !void {
    var buf: [64]u8 = undefined;
    _ = std.process.spawn(io, .{
        .argv = &.{ "steam", try installUrl(&buf, app_id) },
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
    }) catch return error.SteamNotStarted;
}

const testing = std.testing;

test "an install request is a steam:// URL for the app" {
    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings("steam://install/1493710", try installUrl(&buf, proton_experimental_app_id));
}

test "the pid file holds one positive number" {
    try testing.expectEqual(@as(u32, 4242), parsePid("4242\n").?);
    try testing.expect(parsePid("") == null);
    try testing.expect(parsePid("0") == null);
    try testing.expect(parsePid("steam") == null);
}

test "a connection log line names Steam's state in its second bracket" {
    try testing.expectEqualStrings("Logged On", lineState("[2026-12-20 14:53:52] [Logged On, 4, 23] [U:1:2] RecvMsgClientLogOnResponse() : processing complete").?);
    try testing.expectEqualStrings("Connecting", lineState("[2026-12-20 15:25:28] [Connecting, 4, 0] [U:1:2] PingWebSocketCM() starting...").?);
    try testing.expect(lineState("") == null);
    try testing.expect(lineState("Logged On, 4") == null);
    try testing.expect(lineState("[2026-12-20 14:53:52] plain text, no state") == null);
    try testing.expect(lineState("[2026-12-20 14:53:52] [U:1:2] x, y") == null);
}

test "Steam is signed in when the last state in the log is Logged On" {
    const before =
        \\[2026-12-20 13:10:01] [Logged On, 4, 9] [U:1:2] RecvMsgClientLogOnResponse() : processing complete
        \\
    ;
    const session =
        \\[2026-12-20 14:53:44] [Logged Off, 4, 0] [U:1:2] StartAutoReconnect() will start in 2.0 seconds
        \\[2026-12-20 14:53:46] [Connecting, 4, 0] [U:1:2] Connect() starting connection
        \\[2026-12-20 14:53:51] [Logging On, 4, 23] [U:1:2] Logging on [U:1:2]
        \\
    ;
    const signed_in = "[2026-12-20 14:53:52] [Logged On, 4, 23] [U:1:2] RecvMsgClientLogOnResponse() : processing complete\r\n";

    try testing.expect(signedIn(before).?);
    try testing.expect(!signedIn(before ++ session).?);
    try testing.expect(signedIn(before ++ session ++ signed_in).?);
    try testing.expect(signedIn((before ++ session)[before.len..]) == false);
    try testing.expect(signedIn("") == null);
}

test "only Steam's own process names count as Steam" {
    try testing.expect(isSteamComm("steam\n"));
    try testing.expect(!isSteamComm("bash\n"));
    try testing.expect(!isSteamComm("steamy"));
}

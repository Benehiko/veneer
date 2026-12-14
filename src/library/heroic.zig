const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Environ = std.process.Environ;
const Value = std.json.Value;
const exe_mod = @import("exe.zig");
const steam = @import("steam.zig");
const game_mod = @import("game.zig");
const Game = game_mod.Game;
const Platform = game_mod.Platform;
const Store = game_mod.Store;

const flatpak_config = ".var/app/com.heroicgameslauncher.hgl/config";

pub fn roots(arena: Allocator, env: *const Environ.Map) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    const home = env.get("HOME");
    const xdg: ?[]const u8 = if (env.get("XDG_CONFIG_HOME")) |v| (if (std.fs.path.isAbsolute(v)) v else null) else null;
    if (xdg) |config| {
        try out.append(arena, try std.fs.path.join(arena, &.{ config, "heroic" }));
    } else if (home) |h| {
        try out.append(arena, try std.fs.path.join(arena, &.{ h, ".config", "heroic" }));
    }
    if (home) |h| try out.append(arena, try std.fs.path.join(arena, &.{ h, flatpak_config, "heroic" }));
    return out.items;
}

pub fn protonDirs(arena: Allocator, env: *const Environ.Map) Allocator.Error![]const []const u8 {
    const all = try roots(arena, env);
    const out = try arena.alloc([]const u8, all.len);
    for (all, out) |root, *dir| dir.* = try std.fs.path.join(arena, &.{ root, "tools", "proton" });
    return out;
}

pub fn readJson(arena: Allocator, io: Io, path: []const u8) ?Value {
    const text = Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(64 << 20)) catch return null;
    return std.json.parseFromSliceLeaky(Value, arena, text, .{}) catch null;
}

pub fn field(v: ?Value, key: []const u8) ?Value {
    const value = v orelse return null;
    if (value != .object) return null;
    const found = value.object.get(key) orelse return null;
    return if (found == .null) null else found;
}

pub fn string(v: ?Value, key: []const u8) ?[]const u8 {
    const found = field(v, key) orelse return null;
    return if (found == .string and found.string.len > 0) found.string else null;
}

pub fn items(v: ?Value, key: []const u8) []const Value {
    const found = field(v, key) orelse return &.{};
    return if (found == .array) found.array.items else &.{};
}

fn flag(v: ?Value, key: []const u8) bool {
    const found = field(v, key) orelse return false;
    return found == .bool and found.bool;
}

pub const Entry = struct {
    store: Store,
    app_id: []const u8,
    title: ?[]const u8 = null,
    install_dir: []const u8,
    exe: ?[]const u8 = null,
    args: []const u8 = "",
    platform: Platform = .windows,
};

fn platformOf(v: Value) ?Platform {
    const name = string(v, "platform") orelse return .windows;
    if (std.ascii.startsWithIgnoreCase(name, "win")) return .windows;
    if (std.ascii.eqlIgnoreCase(name, "linux")) return .linux;
    return null;
}

pub fn epicEntries(arena: Allocator, installed: ?Value) Allocator.Error![]const Entry {
    const all = installed orelse return &.{};
    if (all != .object) return &.{};
    var out: std.ArrayList(Entry) = .empty;
    for (all.object.keys(), all.object.values()) |app_id, v| {
        if (flag(v, "is_dlc")) continue;
        try out.append(arena, .{
            .store = .epic,
            .app_id = app_id,
            .title = string(v, "title"),
            .install_dir = string(v, "install_path") orelse continue,
            .exe = string(v, "executable"),
            .args = string(v, "launch_parameters") orelse "",
            .platform = platformOf(v) orelse continue,
        });
    }
    return out.items;
}

pub fn gogEntries(arena: Allocator, installed: ?Value) Allocator.Error![]const Entry {
    var out: std.ArrayList(Entry) = .empty;
    for (items(installed, "installed")) |v| {
        if (flag(v, "is_dlc")) continue;
        try out.append(arena, .{
            .store = .gog,
            .app_id = string(v, "appName") orelse continue,
            .install_dir = string(v, "install_path") orelse continue,
            .platform = platformOf(v) orelse continue,
        });
    }
    return out.items;
}

pub fn amazonEntries(arena: Allocator, installed: ?Value) Allocator.Error![]const Entry {
    const all = installed orelse return &.{};
    if (all != .array) return &.{};
    var out: std.ArrayList(Entry) = .empty;
    for (all.array.items) |v| {
        try out.append(arena, .{
            .store = .amazon,
            .app_id = string(v, "id") orelse continue,
            .install_dir = string(v, "path") orelse continue,
        });
    }
    return out.items;
}

pub fn sideloadEntries(arena: Allocator, library: ?Value) Allocator.Error![]const Entry {
    var out: std.ArrayList(Entry) = .empty;
    for (items(library, "games")) |v| {
        const install = field(v, "install") orelse continue;
        const exe = string(install, "executable") orelse continue;
        if (!std.fs.path.isAbsolute(exe)) continue;
        try out.append(arena, .{
            .store = .sideload,
            .app_id = string(v, "app_name") orelse continue,
            .title = string(v, "title"),
            .install_dir = string(install, "install_path") orelse std.fs.path.dirname(exe) orelse continue,
            .exe = exe,
            .platform = platformOf(install) orelse continue,
        });
    }
    return out.items;
}

pub const Task = struct {
    path: []const u8,
    args: []const u8 = "",
    workdir: ?[]const u8 = null,
};

pub fn gogTask(info: ?Value) ?Task {
    var first: ?Value = null;
    const chosen = for (items(info, "playTasks")) |task| {
        if (string(task, "path") == null) continue;
        if (flag(task, "isPrimary")) break task;
        if (first == null) first = task;
    } else first orelse return null;
    return .{
        .path = string(chosen, "path").?,
        .args = string(chosen, "arguments") orelse "",
        .workdir = string(chosen, "workingDir"),
    };
}

pub fn amazonTask(arena: Allocator, fuel: ?Value) Allocator.Error!?Task {
    const main = field(fuel, "Main");
    var args: std.ArrayList([]const u8) = .empty;
    for (items(main, "Args")) |a| {
        if (a == .string) try args.append(arena, a.string);
    }
    return .{
        .path = string(main, "Command") orelse return null,
        .args = try joinArgs(arena, args.items),
        .workdir = string(main, "WorkingSubdirOverride"),
    };
}

fn joinArgs(arena: Allocator, args: []const []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (args, 0..) |arg, i| {
        if (i > 0) try out.append(arena, ' ');
        try out.append(arena, '"');
        for (arg) |c| {
            if (c == '"' or c == '\\') try out.append(arena, '\\');
            try out.append(arena, c);
        }
        try out.append(arena, '"');
    }
    return out.items;
}

pub const Settings = struct {
    prefix: []const u8 = "",
    runner: ?game_mod.HeroicRunner = null,
    target_exe: ?[]const u8 = null,
    args: []const u8 = "",
    env: []const []const u8 = &.{},
};

pub fn settings(arena: Allocator, home: []const u8, config: ?Value, game_config: ?Value, app_id: []const u8) Allocator.Error!Settings {
    const own = field(game_config, app_id);
    const defaults = field(config, "defaultSettings");
    const version = field(own, "wineVersion") orelse field(defaults, "wineVersion");
    const prefix = string(own, "winePrefix") orelse string(defaults, "winePrefix") orelse "";

    var runner: ?game_mod.HeroicRunner = null;
    if (string(version, "bin")) |bin| {
        if (std.meta.stringToEnum(game_mod.HeroicRunner.Kind, string(version, "type") orelse "")) |kind| {
            runner = .{ .kind = kind, .bin = try expandHome(arena, home, bin) };
        }
    }
    var env: std.ArrayList([]const u8) = .empty;
    const options = if (field(own, "enviromentOptions") != null) own else defaults;
    for (items(options, "enviromentOptions")) |v| {
        const key = string(v, "key") orelse continue;
        try env.append(arena, try std.fmt.allocPrint(arena, "{s}={s}", .{ key, string(v, "value") orelse "" }));
    }
    return .{
        .prefix = try expandHome(arena, home, prefix),
        .runner = runner,
        .target_exe = if (string(own, "targetExe")) |t| try expandHome(arena, home, t) else null,
        .args = string(own, "launcherArgs") orelse string(defaults, "launcherArgs") orelse "",
        .env = env.items,
    };
}

fn expandHome(arena: Allocator, home: []const u8, path: []const u8) Allocator.Error![]const u8 {
    if (!std.mem.eql(u8, path, "~") and !std.mem.startsWith(u8, path, "~/")) return path;
    return std.mem.concat(arena, u8, &.{ home, path[1..] });
}

pub fn findPath(arena: Allocator, io: Io, install_dir: []const u8, relative: []const u8) Allocator.Error![]const u8 {
    const exact = try steam.joinGamePath(arena, install_dir, relative);
    if (Io.Dir.cwd().access(io, exact, .{})) |_| return exact else |_| {}
    var at = install_dir;
    var parts = std.mem.tokenizeScalar(u8, exact[@min(install_dir.len, exact.len)..], '/');
    while (parts.next()) |part| {
        const name = try entryNamed(arena, io, at, part) orelse return exact;
        at = try std.fs.path.join(arena, &.{ at, name });
    }
    return at;
}

fn entryNamed(arena: Allocator, io: Io, dir_path: []const u8, wanted: []const u8) Allocator.Error!?[]const u8 {
    if (std.mem.eql(u8, wanted, ".") or std.mem.eql(u8, wanted, "..")) return wanted;
    var dir = Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return null;
    defer dir.close(io);
    if (dir.access(io, wanted, .{})) |_| return wanted else |_| {}
    var it = dir.iterate();
    while (it.next(io) catch null) |entry| {
        if (std.ascii.eqlIgnoreCase(entry.name, wanted)) return try arena.dupe(u8, entry.name);
    }
    return null;
}

pub fn cachedImage(arena: Allocator, root: []const u8, url: []const u8) Allocator.Error![]const u8 {
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(url, &digest, .{});
    return std.fs.path.join(arena, &.{ root, "images-cache", &std.fmt.bytesToHex(digest, .lower) });
}

const cover_query = "?h=400&resize=1&w=300";

fn artPath(arena: Allocator, io: Io, root: []const u8, app_id: []const u8, listed: ?Value) Allocator.Error!?[]const u8 {
    var candidates: std.ArrayList([]const u8) = .empty;
    const urls = [_]?[]const u8{ string(listed, "art_square"), string(listed, "art_cover") };
    if (urls[0]) |url| {
        if (std.mem.startsWith(u8, url, "file://")) try candidates.append(arena, url["file://".len..]);
        try candidates.append(arena, try cachedImage(arena, root, url));
        try candidates.append(arena, try cachedImage(arena, root, try std.mem.concat(arena, u8, &.{ url, cover_query })));
    }
    for ([_][]const u8{ "jpg", "png" }) |ext| {
        const name = try std.fmt.allocPrint(arena, "{s}.{s}", .{ app_id, ext });
        try candidates.append(arena, try std.fs.path.join(arena, &.{ root, "icons", name }));
    }
    if (urls[1]) |url| try candidates.append(arena, try cachedImage(arena, root, url));
    for (candidates.items) |path| {
        Io.Dir.cwd().access(io, path, .{}) catch continue;
        return path;
    }
    return null;
}

fn listing(library: []const Value, app_id: []const u8) ?Value {
    for (library) |v| {
        if (std.mem.eql(u8, string(v, "app_name") orelse continue, app_id)) return v;
    }
    return null;
}

pub fn scan(arena: Allocator, io: Io, env: *const Environ.Map, games: *std.ArrayList(Game)) !void {
    const home = env.get("HOME") orelse "";
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    for (try roots(arena, env)) |root| {
        const file = struct {
            fn read(a: Allocator, i: Io, base: []const u8, rel: []const u8) !?Value {
                return readJson(a, i, try std.fs.path.join(a, &.{ base, rel }));
            }
        }.read;
        const config = try file(arena, io, root, "config.json");
        const sideloaded = try file(arena, io, root, "sideload_apps/library.json");
        const sources = [_]struct { entries: []const Entry, library: []const Value }{
            .{
                .entries = try epicEntries(arena, try file(arena, io, root, "legendaryConfig/legendary/installed.json")),
                .library = items(try file(arena, io, root, "store_cache/legendary_library.json"), "library"),
            },
            .{
                .entries = try gogEntries(arena, try file(arena, io, root, "gog_store/installed.json")),
                .library = items(try file(arena, io, root, "store_cache/gog_library.json"), "games"),
            },
            .{
                .entries = try amazonEntries(arena, try file(arena, io, root, "nile_config/nile/installed.json")),
                .library = items(try file(arena, io, root, "store_cache/nile_library.json"), "library"),
            },
            .{ .entries = try sideloadEntries(arena, sideloaded), .library = items(sideloaded, "games") },
        };
        for (sources) |source| {
            for (source.entries) |entry| {
                Io.Dir.cwd().access(io, entry.install_dir, .{}) catch continue;
                const id = try std.fmt.allocPrint(arena, "{s}:{s}", .{ @tagName(entry.store), entry.app_id });
                if ((try seen.getOrPut(arena, id)).found_existing) continue;
                const game_config = try file(arena, io, root, try std.fmt.allocPrint(arena, "GamesConfig/{s}.json", .{entry.app_id}));
                const s = try settings(arena, home, config, game_config, entry.app_id);
                try games.append(arena, try toGame(arena, io, root, id, entry, s, listing(source.library, entry.app_id)));
            }
        }
    }
}

fn toGame(arena: Allocator, io: Io, root: []const u8, id: []const u8, entry: Entry, s: Settings, listed: ?Value) !Game {
    const dir = entry.install_dir;
    var title = entry.title orelse string(listed, "title");
    var task: ?Task = if (entry.exe) |e| .{ .path = e, .args = entry.args } else null;
    switch (entry.store) {
        .gog => if (entry.platform == .linux) {
            task = .{ .path = "start.sh" };
        } else {
            const name = try std.fmt.allocPrint(arena, "goggame-{s}.info", .{entry.app_id});
            const info = readJson(arena, io, try std.fs.path.join(arena, &.{ dir, name }));
            title = title orelse string(info, "name");
            task = gogTask(info);
        },
        .amazon => task = try amazonTask(arena, readJson(arena, io, try std.fs.path.join(arena, &.{ dir, "fuel.json" }))),
        .epic, .sideload => {},
    }

    var game: Game = .{
        .id = id,
        .name = title orelse std.fs.path.basename(dir),
        .source = .heroic,
        .platform = entry.platform,
        .install_dir = dir,
        .art = try artPath(arena, io, root, entry.app_id, listed),
        .env = s.env,
        .heroic = .{ .store = entry.store, .app_id = entry.app_id, .root = root, .prefix = s.prefix, .runner = s.runner },
    };
    if (task) |t| {
        game.exe = if (std.fs.path.isAbsolute(t.path) and entry.store == .sideload) t.path else try findPath(arena, io, dir, t.path);
        game.args = t.args;
        if (t.workdir) |w| game.workdir = try findPath(arena, io, dir, w);
    }
    if (s.target_exe) |exe| {
        game.exe = exe;
        game.workdir = null;
    }
    if (s.args.len > 0) {
        game.args = if (game.args.len == 0) s.args else try std.mem.join(arena, " ", &.{ game.args, s.args });
    }
    if (entry.store == .sideload) {
        if (exe_mod.classifyFile(io, game.exe.?)) |platform| game.platform = platform;
    }
    return game;
}

const testing = std.testing;

fn testJson(arena: Allocator, text: []const u8) !Value {
    return std.json.parseFromSliceLeaky(Value, arena, text, .{});
}

test "each store's list yields installed base games for Windows and Linux" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const epic = try epicEntries(a, try testJson(a,
        \\{"Calluna": {"title": "Control", "install_path": "/g/Control", "executable": "Control.exe", "launch_parameters": "-x", "platform": "Windows", "is_dlc": false},
        \\ "Extra": {"title": "DLC", "install_path": "/g/Control", "executable": "", "platform": "Windows", "is_dlc": true},
        \\ "Apple": {"title": "Mac", "install_path": "/g/Mac", "executable": "m", "platform": "Mac", "is_dlc": false}}
    ));
    try testing.expectEqual(@as(usize, 1), epic.len);
    try testing.expectEqualStrings("Calluna", epic[0].app_id);
    try testing.expectEqualStrings("-x", epic[0].args);

    const gog = try gogEntries(a, try testJson(a,
        \\{"installed": [{"platform": "windows", "executable": "", "install_path": "/g/tru", "is_dlc": false, "appName": "19"},
        \\ {"platform": "linux", "install_path": "/g/n", "appName": "20"}, {"platform": "osx", "install_path": "/g/o", "appName": "21"}]}
    ));
    try testing.expectEqual(@as(usize, 2), gog.len);
    try testing.expectEqual(Platform.linux, gog[1].platform);

    const amazon = try amazonEntries(a, try testJson(a,
        \\[{"id": "amzn1.x", "version": "1", "path": "/g/a", "size": 4}, {"id": "no path"}]
    ));
    try testing.expectEqual(@as(usize, 1), amazon.len);

    const side = try sideloadEntries(a, try testJson(a,
        \\{"games": [{"app_name": "s1", "title": "Mine", "install": {"executable": "/g/m/m.exe", "platform": "Windows"}},
        \\ {"app_name": "web", "title": "Site", "install": {"platform": "Browser"}, "browserUrl": "https://x"}]}
    ));
    try testing.expectEqual(@as(usize, 1), side.len);
    try testing.expectEqualStrings("/g/m", side[0].install_dir);

    try testing.expectEqual(@as(usize, 0), (try epicEntries(a, null)).len);
    try testing.expectEqual(@as(usize, 0), (try gogEntries(a, try testJson(a, "[]"))).len);
}

test "a GOG game starts its primary task, else its first one with a path" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const primary = gogTask(try testJson(a,
        \\{"playTasks": [{"type": "URLTask", "path": "", "url": "http://x"}, {"path": "setup.exe"},
        \\ {"path": "bin\\g.exe", "arguments": "-a", "workingDir": "bin", "isPrimary": true}]}
    )).?;
    try testing.expectEqualStrings("bin\\g.exe", primary.path);
    try testing.expectEqualStrings("bin", primary.workdir.?);
    try testing.expectEqualStrings("setup.exe", gogTask(try testJson(a, "{\"playTasks\": [{\"path\": \"\"}, {\"path\": \"setup.exe\"}]}")).?.path);
    try testing.expect(gogTask(null) == null);
}

test "Amazon arguments survive a split" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const task = (try amazonTask(a, try testJson(a,
        \\{"SchemaVersion": "2", "Main": {"Command": "g.exe", "Args": ["-p", "C:\\a b", "say \"hi\""]}}
    ))).?;
    const words = try @import("../launch/plan.zig").splitArgs(a, task.args);
    try testing.expectEqual(@as(usize, 3), words.len);
    try testing.expectEqualStrings("C:\\a b", words[1]);
    try testing.expectEqualStrings("say \"hi\"", words[2]);
    try testing.expect(try amazonTask(a, null) == null);
}

test "a game's own Heroic settings win over the defaults, and an unset runner is none" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const config = try testJson(a,
        \\{"defaultSettings": {"winePrefix": "~/shared", "wineVersion": {"bin": "", "name": "none", "type": "wine"},
        \\ "enviromentOptions": [{"key": "D", "value": "1"}]}}
    );
    const own = try testJson(a,
        \\{"app": {"winePrefix": "/p/app", "wineVersion": {"bin": "/t/veneer-proton/proton", "name": "veneer-proton", "type": "proton"},
        \\ "enviromentOptions": [{"key": "A", "value": "b=c"}], "launcherArgs": "-fast", "targetExe": "/g/alt.exe"}, "version": "v0"}
    );
    const s = try settings(a, "/home/p", config, own, "app");
    try testing.expectEqualStrings("/p/app", s.prefix);
    try testing.expectEqual(game_mod.HeroicRunner.Kind.proton, s.runner.?.kind);
    try testing.expectEqualStrings("/g/alt.exe", s.target_exe.?);
    try testing.expectEqual(@as(usize, 1), s.env.len);
    try testing.expectEqualStrings("A=b=c", s.env[0]);

    const fallback = try settings(a, "/home/p", config, try testJson(a, "{}"), "app");
    try testing.expectEqualStrings("/home/p/shared", fallback.prefix);
    try testing.expect(fallback.runner == null);
    try testing.expectEqualStrings("D=1", fallback.env[0]);
}

test "a path found in another case resolves to the name on disk" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.createDirPath(testing.io, "Game/Bin");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "Game/Bin/Run.EXE", .data = "MZ" });
    const root = try std.fs.path.join(a, &.{ try tmp.dir.realPathFileAlloc(testing.io, ".", a), "Game" });
    try testing.expect(std.mem.endsWith(u8, try findPath(a, testing.io, root, "bin\\run.exe"), "/Game/Bin/Run.EXE"));
    try testing.expect(std.mem.endsWith(u8, try findPath(a, testing.io, root, "bin\\none.exe"), "/Game/bin/none.exe"));
}

test "a scan reads Heroic's files into games" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const home = try tmp.dir.realPathFileAlloc(testing.io, ".", a);
    const write = struct {
        fn f(dir: Io.Dir, path: []const u8, data: []const u8) !void {
            try dir.createDirPath(testing.io, std.fs.path.dirname(path).?);
            try dir.writeFile(testing.io, .{ .sub_path = path, .data = data });
        }
    }.f;
    try write(tmp.dir, "tru/goggame-19.info", "{\"name\": \"Tomb Raider\", \"playTasks\": [{\"path\": \"TRU.exe\", \"isPrimary\": true}]}");
    try write(tmp.dir, "tru/tru.exe", "MZ");
    try write(tmp.dir, ".config/heroic/gog_store/installed.json", try std.fmt.allocPrint(a,
        \\{{"installed": [{{"platform": "windows", "install_path": "{s}/tru", "appName": "19"}}, {{"platform": "windows", "install_path": "{s}/gone", "appName": "20"}}]}}
    , .{ home, home }));
    try write(tmp.dir, ".config/heroic/GamesConfig/19.json", "{\"19\": {\"winePrefix\": \"/p/tru\", \"launcherArgs\": \"-w\"}}");
    try write(tmp.dir, ".config/heroic/icons/19.png", "");

    var env = Environ.Map.init(a);
    try env.put("HOME", home);
    var games: std.ArrayList(Game) = .empty;
    try scan(a, testing.io, &env, &games);
    try testing.expectEqual(@as(usize, 1), games.items.len);
    const g = games.items[0];
    try testing.expectEqualStrings("gog:19", g.id);
    try testing.expectEqualStrings("Tomb Raider", g.name);
    try testing.expect(std.mem.endsWith(u8, g.exe.?, "/tru/tru.exe"));
    try testing.expectEqualStrings("-w", g.args);
    try testing.expectEqualStrings("/p/tru", g.heroic.?.prefix);
    try testing.expect(std.mem.endsWith(u8, g.art.?, "icons/19.png"));
}

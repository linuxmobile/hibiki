//! Settings persistence and config change notifications.
const std = @import("std");
const config = @import("../domain/config.zig");
const loader = @import("../domain/config_loader.zig");

const max_config_bytes = 1024 * 1024;

pub const FileSnapshot = struct {
    size: u64,
    inode: @FieldType(std.Io.File.Stat, "inode"),
    mtime: @FieldType(std.Io.File.Stat, "mtime"),

    pub fn fromStat(stat: std.Io.File.Stat) FileSnapshot {
        return .{ .size = stat.size, .inode = stat.inode, .mtime = stat.mtime };
    }

    pub fn changed(before: FileSnapshot, after: FileSnapshot) bool {
        return before.size != after.size or
            before.inode != after.inode or
            before.mtime.nanoseconds != after.mtime.nanoseconds;
    }
};

pub const Watcher = struct {
    path: []const u8,
    snapshot: ?FileSnapshot = null,

    pub fn init(path: []const u8) Watcher {
        return .{ .path = path };
    }

    pub fn poll(self: *Watcher, io: std.Io) !bool {
        const stat = std.Io.Dir.cwd().statFile(io, self.path, .{}) catch return false;
        const current = FileSnapshot.fromStat(stat);
        const changed = if (self.snapshot) |previous| FileSnapshot.changed(previous, current) else true;
        self.snapshot = current;
        return changed;
    }
};

fn readConfigFile(
    allocator: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
) !?[]u8 {
    var file = std.Io.Dir.openFileAbsolute(io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer file.close(io);

    var contents: std.ArrayList(u8) = .empty;
    errdefer contents.deinit(allocator);
    var buffer: [4096]u8 = undefined;
    while (true) {
        const bytes_read = try std.posix.read(file.handle, &buffer);
        if (bytes_read == 0) break;
        if (contents.items.len + bytes_read > max_config_bytes) return error.ConfigTooLarge;
        try contents.appendSlice(allocator, buffer[0..bytes_read]);
    }
    return try contents.toOwnedSlice(allocator);
}

fn writeJsonScalar(writer: *std.Io.Writer, value: std.json.Value) !void {
    switch (value) {
        .string => |text| {
            try writer.writeByte('\"');
            for (text) |byte| {
                switch (byte) {
                    '\"' => try writer.writeAll("\\\""),
                    '\\' => try writer.writeAll("\\\\"),
                    '\n' => try writer.writeAll("\\n"),
                    else => try writer.writeByte(byte),
                }
            }
            try writer.writeByte('\"');
        },
        .integer => |number| try writer.print("{d}", .{number}),
        .float => |number| try writer.print("{d}", .{number}),
        .bool => |flag| try writer.writeAll(if (flag) "true" else "false"),
        else => return error.UnsupportedJsonValue,
    }
}

fn writeJsonObject(writer: *std.Io.Writer, object: std.json.ObjectMap) !void {
    var iterator = object.iterator();
    while (iterator.next()) |entry| {
        try writer.print("{s} = ", .{entry.key_ptr.*});
        try writeJsonScalar(writer, entry.value_ptr.*);
        try writer.writeByte('\n');
    }
}

pub fn jsonToToml(allocator: std.mem.Allocator, text: []const u8) ![]u8 {
    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, text, .{});
    defer parsed.deinit();
    if (parsed.value != .object) return error.InvalidJsonConfig;
    const root = parsed.value.object;

    var output: std.Io.Writer.Allocating = .init(allocator);
    errdefer output.deinit();
    const writer = &output.writer;

    var iterator = root.iterator();
    while (iterator.next()) |entry| {
        switch (entry.value_ptr.*) {
            .object => {},
            else => {
                try writer.print("{s} = ", .{entry.key_ptr.*});
                try writeJsonScalar(writer, entry.value_ptr.*);
                try writer.writeByte('\n');
            },
        }
    }

    const sections = [_][]const u8{ "bubble", "sound", "super_key_icon" };
    for (sections) |section| {
        const value = root.get(section) orelse continue;
        if (value != .object) continue;
        try writer.print("\n[{s}]\n", .{section});
        try writeJsonObject(writer, value.object);
    }

    return try output.toOwnedSlice();
}

fn legacySoundFromJson(
    allocator: std.mem.Allocator,
    root: std.json.ObjectMap,
    target: *config.SoundConfig,
) !bool {
    var legacy = root.get("audio") orelse root.get("bubble") orelse return false;
    if (legacy == .object) {
        if (legacy.object.get("audio")) |bubble_audio| legacy = bubble_audio;
    }
    if (legacy != .object) return false;

    const object = legacy.object;
    if (object.get("enabled")) |value| {
        if (value == .bool) target.enabled = value.bool;
    }
    if (object.get("volume")) |value| {
        switch (value) {
            .float => |number| target.volume = @floatCast(number),
            .integer => |number| target.volume = @floatFromInt(number),
            else => {},
        }
    }
    if (object.get("sound_pack")) |value| {
        if (value == .string and value.string.len > 0) {
            try config.replaceString(allocator, &target.sound_pack, value.string);
        }
    }
    return true;
}

fn sectionOfLine(line: []const u8) ?[]const u8 {
    if (line.len < 3 or line[0] != '[') return null;
    const end = std.mem.indexOfScalar(u8, line, ']') orelse return null;
    return std.mem.trim(u8, line[1..end], " \t");
}

pub fn migrateLegacyTomlSound(
    text: []const u8,
    target: *config.SoundConfig,
) bool {
    var section: []const u8 = "";
    var found = false;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (sectionOfLine(line)) |name| {
            section = name;
            continue;
        }
        const enabled = std.mem.startsWith(u8, line, "enabled");
        const volume = std.mem.startsWith(u8, line, "volume");
        if (!std.mem.eql(u8, section, "audio") and !std.mem.eql(u8, section, "bubble.audio")) {
            continue;
        }
        if (!enabled and !volume) continue;

        const equals = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        const value = std.mem.trim(u8, line[equals + 1 ..], " \t");
        if (enabled) {
            target.enabled = std.mem.eql(u8, value, "true");
        } else {
            target.volume = std.math.clamp(
                std.fmt.parseFloat(f32, value) catch target.volume,
                0.0,
                1.0,
            );
        }
        found = true;
    }
    return found;
}

pub const Repository = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    config_dir: []u8,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, config_dir: []const u8) !Repository {
        return .{
            .allocator = allocator,
            .io = io,
            .config_dir = try allocator.dupe(u8, config_dir),
        };
    }

    pub fn deinit(self: *Repository) void {
        self.allocator.free(self.config_dir);
    }

    fn configPath(self: *Repository, name: []const u8) ![]u8 {
        return std.fs.path.join(self.allocator, &.{ self.config_dir, name });
    }

    pub fn load(self: *Repository) !config.KeystrokeConfig {
        const toml_path = try self.configPath("config.toml");
        defer self.allocator.free(toml_path);
        if (try readConfigFile(self.allocator, self.io, toml_path)) |text| {
            defer self.allocator.free(text);
            var result = try loader.parseToml(self.allocator, text);
            errdefer result.deinit(self.allocator);
            _ = migrateLegacyTomlSound(text, &result.sound);
            return result;
        }

        const json_path = try self.configPath("config.json");
        defer self.allocator.free(json_path);
        if (try readConfigFile(self.allocator, self.io, json_path)) |text| {
            defer self.allocator.free(text);
            const toml = try jsonToToml(self.allocator, text);
            defer self.allocator.free(toml);
            var result = try loader.parseToml(self.allocator, toml);
            errdefer result.deinit(self.allocator);
            var parsed = try std.json.parseFromSlice(std.json.Value, self.allocator, text, .{});
            defer parsed.deinit();
            if (parsed.value == .object) {
                _ = try legacySoundFromJson(self.allocator, parsed.value.object, &result.sound);
            }
            return result;
        }

        return try config.KeystrokeConfig.init(self.allocator);
    }

    pub fn save(self: *Repository, value: *const config.KeystrokeConfig) !void {
        const directory_z = try self.allocator.dupeSentinel(u8, self.config_dir, 0);
        defer self.allocator.free(directory_z);
        const mkdir_result = std.os.linux.mkdir(directory_z, 0o755);
        const mkdir_err = std.os.linux.errno(mkdir_result);
        if (mkdir_err != .SUCCESS and mkdir_err != .EXIST) {
            return error.CreateConfigDirFailed;
        }

        const content = try loader.toToml(self.allocator, value.*);
        defer self.allocator.free(content);

        const path = try self.configPath("config.toml");
        defer self.allocator.free(path);
        const temporary = try std.fmt.allocPrint(self.allocator, "{s}.tmp", .{path});
        defer self.allocator.free(temporary);

        var file = try std.Io.Dir.createFileAbsolute(self.io, temporary, .{ .truncate = true });
        errdefer file.close(self.io);
        try file.writeStreamingAll(self.io, content);
        file.close(self.io);
        try std.Io.Dir.renameAbsolute(temporary, path, self.io);
    }
};

pub const ConfigService = struct {
    allocator: std.mem.Allocator,
    value: config.KeystrokeConfig,
    revision: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, value: config.KeystrokeConfig) ConfigService {
        return .{ .allocator = allocator, .value = value };
    }

    pub fn deinit(self: *ConfigService) void {
        self.value.deinit(self.allocator);
    }

    pub fn get(self: *const ConfigService) *const config.KeystrokeConfig {
        return &self.value;
    }

    pub fn update(self: *ConfigService, replacement: config.KeystrokeConfig) void {
        self.value.deinit(self.allocator);
        self.value = replacement;
        self.revision += 1;
    }

    pub fn subscriber(self: *const ConfigService) Subscriber {
        return .{ .revision = self.revision };
    }
};

pub const Subscriber = struct {
    revision: u64,

    pub fn poll(self: *Subscriber, service: *const ConfigService) bool {
        if (self.revision == service.revision) return false;
        self.revision = service.revision;
        return true;
    }
};

test "file snapshots detect size, inode and mtime changes" {
    const before = FileSnapshot{
        .size = 10,
        .inode = 1,
        .mtime = .{ .nanoseconds = 100 },
    };
    try std.testing.expect(!FileSnapshot.changed(before, before));
    try std.testing.expect(FileSnapshot.changed(before, .{
        .size = 11,
        .inode = 1,
        .mtime = .{ .nanoseconds = 100 },
    }));
    try std.testing.expect(FileSnapshot.changed(before, .{
        .size = 10,
        .inode = 2,
        .mtime = .{ .nanoseconds = 100 },
    }));
    try std.testing.expect(FileSnapshot.changed(before, .{
        .size = 10,
        .inode = 1,
        .mtime = .{ .nanoseconds = 101 },
    }));
}

test "legacy JSON is converted to config fields" {
    const text =
        \\{"display_mode":"bubble","max_keys":7,"bubble":{"font_size":2.5,"draggable":true}}
    ;
    const toml = try jsonToToml(std.testing.allocator, text);
    defer std.testing.allocator.free(toml);

    var result = try loader.parseToml(std.testing.allocator, toml);
    defer result.deinit(std.testing.allocator);
    try std.testing.expectEqual(config.DisplayMode.bubble, result.display_mode);
    try std.testing.expectEqual(@as(usize, 7), result.max_keys);
    try std.testing.expectEqual(@as(f64, 2.5), result.bubble.font_size);
    try std.testing.expect(result.bubble.draggable);
}

test "legacy sound sections migrate into the sound config" {
    const text =
        \\[audio]
        \\enabled = true
        \\volume = 0.4
    ;
    var sound = try config.SoundConfig.init(std.testing.allocator);
    defer sound.deinit(std.testing.allocator);
    try std.testing.expect(migrateLegacyTomlSound(text, &sound));
    try std.testing.expect(sound.enabled);
    try std.testing.expect(@abs(sound.volume - 0.4) < 0.0001);
}

test "config subscribers receive revision changes" {
    var initial = try config.KeystrokeConfig.init(std.testing.allocator);
    errdefer initial.deinit(std.testing.allocator);
    var replacement = try config.KeystrokeConfig.init(std.testing.allocator);
    replacement.max_keys = 12;

    var service = ConfigService.init(std.testing.allocator, initial);
    defer service.deinit();
    var observer = service.subscriber();
    try std.testing.expect(!observer.poll(&service));

    service.update(replacement);
    try std.testing.expect(observer.poll(&service));
    try std.testing.expect(!observer.poll(&service));
    try std.testing.expectEqual(@as(usize, 12), service.get().max_keys);
}

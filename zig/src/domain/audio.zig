//! Mechvibes sound-pack definitions parsed from JSON config files.
const std = @import("std");

pub const KeyDefineType = enum {
    single,
    multi,
};

pub const KeyDefine = union(enum) {
    /// Single mode: [start_time_ms, duration_ms].
    single: []u64,
    /// Multi mode: a sound filename, or null for no sound.
    multi: ?[]const u8,

    pub fn deinit(self: *KeyDefine, allocator: std.mem.Allocator) void {
        switch (self.*) {
            .single => |times| allocator.free(times),
            .multi => |filename| {
                if (filename) |name| allocator.free(name);
            },
        }
    }
};

pub const MechvibesConfig = struct {
    id: []const u8,
    name: []const u8,
    key_define_type: KeyDefineType,
    includes_numpad: bool,
    sound: []const u8,
    defines: std.StringHashMap(KeyDefine),
    path: []const u8,

    pub fn deinit(self: *MechvibesConfig, allocator: std.mem.Allocator) void {
        allocator.free(self.id);
        allocator.free(self.name);
        allocator.free(self.sound);
        allocator.free(self.path);
        var iterator = self.defines.iterator();
        while (iterator.next()) |entry| {
            allocator.free(entry.key_ptr.*);
            entry.value_ptr.deinit(allocator);
        }
        self.defines.deinit();
    }
};

fn requiredString(value: std.json.Value, key: []const u8) ![]const u8 {
    if (value != .object) return error.InvalidConfig;
    const field = value.object.get(key) orelse return error.InvalidConfig;
    if (field != .string) return error.InvalidConfig;
    return field.string;
}

fn replaceString(allocator: std.mem.Allocator, destination: *[]const u8, source: []const u8) !void {
    const copy = try allocator.dupe(u8, source);
    allocator.free(destination.*);
    destination.* = copy;
}

fn parseDefine(allocator: std.mem.Allocator, value: std.json.Value) !KeyDefine {
    if (value == .array) {
        const times = try allocator.alloc(u64, value.array.items.len);
        errdefer allocator.free(times);
        for (value.array.items, 0..) |item, index| {
            if (item != .integer or item.integer < 0) return error.InvalidDefine;
            times[index] = @intCast(item.integer);
        }
        return KeyDefine{ .single = times };
    }
    if (value == .string) {
        return KeyDefine{ .multi = try allocator.dupe(u8, value.string) };
    }
    if (value == .null) {
        return KeyDefine{ .multi = null };
    }
    return error.InvalidDefine;
}

pub fn parse(allocator: std.mem.Allocator, json: []const u8, path: []const u8) !MechvibesConfig {
    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, json, .{});
    defer parsed.deinit();

    var config = MechvibesConfig{
        .id = try allocator.dupe(u8, ""),
        .name = try allocator.dupe(u8, ""),
        .key_define_type = .single,
        .includes_numpad = false,
        .sound = try allocator.dupe(u8, ""),
        .defines = std.StringHashMap(KeyDefine).init(allocator),
        .path = try allocator.dupe(u8, path),
    };
    errdefer config.deinit(allocator);

    try replaceString(allocator, &config.id, try requiredString(parsed.value, "id"));
    try replaceString(allocator, &config.name, try requiredString(parsed.value, "name"));
    try replaceString(allocator, &config.sound, try requiredString(parsed.value, "sound"));

    const type_name = try requiredString(parsed.value, "key_define_type");
    if (std.mem.eql(u8, type_name, "single")) {
        config.key_define_type = .single;
    } else if (std.mem.eql(u8, type_name, "multi")) {
        config.key_define_type = .multi;
    } else {
        return error.InvalidConfig;
    }

    if (parsed.value != .object) return error.InvalidConfig;
    if (parsed.value.object.get("includes_numpad")) |flag| {
        if (flag == .bool) config.includes_numpad = flag.bool;
    }

    const defines = parsed.value.object.get("defines") orelse return error.InvalidConfig;
    if (defines != .object) return error.InvalidConfig;
    var iterator = defines.object.iterator();
    while (iterator.next()) |entry| {
        const key = try allocator.dupe(u8, entry.key_ptr.*);
        errdefer allocator.free(key);
        var define = try parseDefine(allocator, entry.value_ptr.*);
        errdefer define.deinit(allocator);
        try config.defines.put(key, define);
    }

    return config;
}

test "parse single-mode mechvibes config" {
    const json =
        \\{
        \\  "id": "test",
        \\  "name": "Test Pack",
        \\  "key_define_type": "single",
        \\  "includes_numpad": false,
        \\  "sound": "sound.wav",
        \\  "defines": { "1": [0, 100] }
        \\}
    ;
    var config = try parse(std.testing.allocator, json, "/packs/test/config.json");
    defer config.deinit(std.testing.allocator);

    try std.testing.expectEqualStrings("test", config.id);
    try std.testing.expectEqualStrings("Test Pack", config.name);
    try std.testing.expectEqual(KeyDefineType.single, config.key_define_type);
    try std.testing.expectEqualStrings("sound.wav", config.sound);
    try std.testing.expectEqualStrings("/packs/test/config.json", config.path);

    const define = config.defines.get("1").?;
    try std.testing.expectEqual(@as(usize, 2), define.single.len);
    try std.testing.expectEqual(@as(u64, 0), define.single[0]);
    try std.testing.expectEqual(@as(u64, 100), define.single[1]);
}

test "parse multi-mode mechvibes config" {
    const json =
        \\{
        \\  "id": "multi",
        \\  "name": "Multi Pack",
        \\  "key_define_type": "multi",
        \\  "includes_numpad": true,
        \\  "sound": "sound.ogg",
        \\  "defines": { "KEY_A": "a.wav", "KEY_B": null }
        \\}
    ;
    var config = try parse(std.testing.allocator, json, "/packs/multi/config.json");
    defer config.deinit(std.testing.allocator);

    try std.testing.expectEqual(KeyDefineType.multi, config.key_define_type);
    try std.testing.expect(config.includes_numpad);
    try std.testing.expectEqualStrings("a.wav", config.defines.get("KEY_A").?.multi.?);
    try std.testing.expect(config.defines.get("KEY_B").?.multi == null);
}

test "reject invalid key define" {
    const json =
        \\{
        \\  "id": "bad",
        \\  "name": "Bad Pack",
        \\  "key_define_type": "single",
        \\  "includes_numpad": false,
        \\  "sound": "sound.wav",
        \\  "defines": { "1": 123 }
        \\}
    ;
    try std.testing.expectError(error.InvalidDefine, parse(std.testing.allocator, json, ""));
}

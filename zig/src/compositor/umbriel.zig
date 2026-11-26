//! Umbriel JSON-line socket protocol parsing and client helpers.
const std = @import("std");
const mod = @import("mod.zig");
const socket = @import("socket.zig");

const KeyboardLayouts = mod.KeyboardLayouts;
const LayoutEvent = mod.LayoutEvent;

pub const UmbrielClient = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    socket_path: []const u8,

    pub fn init(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !UmbrielClient {
        return .{
            .io = io,
            .allocator = allocator,
            .socket_path = try allocator.dupe(u8, path),
        };
    }

    pub fn deinit(self: *UmbrielClient) void {
        self.allocator.free(self.socket_path);
    }

    pub fn fromEnvironment(
        io: std.Io,
        allocator: std.mem.Allocator,
        env: mod.DetectionEnv,
    ) !?UmbrielClient {
        const path = (try resolveSocketPath(allocator, env)) orelse return null;
        defer allocator.free(path);
        if (!socket.socketExists(io, path)) return null;
        return try init(io, allocator, path);
    }

    pub fn isAvailable(self: *const UmbrielClient) bool {
        return socket.socketExists(self.io, self.socket_path);
    }

    pub fn getKeyboardLayouts(self: *const UmbrielClient) !KeyboardLayouts {
        const client = socket.LineClient{
            .io = self.io,
            .allocator = self.allocator,
            .path = self.socket_path,
        };
        const response = try client.requestLine("{\"cmd\":\"keyboard-layouts\"}");
        defer self.allocator.free(response);
        return parseLayoutsResponse(self.allocator, response);
    }

    pub fn subscribeEvents(self: *const UmbrielClient) !socket.EventStream {
        var events = try socket.EventStream.connect(self.io, self.allocator, self.socket_path);
        errdefer events.deinit();
        try events.writeLine("{\"cmd\":\"subscribe\",\"events\":[\"keyboard_layout\"]}");
        return events;
    }
};

pub fn resolveSocketPath(allocator: std.mem.Allocator, env: mod.DetectionEnv) !?[]u8 {
    if (env.umbriel_socket) |path| {
        if (path.len > 0) return try allocator.dupe(u8, path);
    }

    const runtime_dir = env.xdg_runtime_dir orelse return null;
    const display = env.wayland_display orelse return null;
    if (runtime_dir.len == 0 or display.len == 0) return null;

    const filename = try std.fmt.allocPrint(allocator, "umbriel-{s}.sock", .{display});
    defer allocator.free(filename);
    return try std.Io.Dir.path.join(allocator, &.{ runtime_dir, filename });
}

pub fn parseLayoutsResponse(allocator: std.mem.Allocator, json: []const u8) !KeyboardLayouts {
    var parsed = std.json.parseFromSlice(std.json.Value, allocator, json, .{}) catch {
        return KeyboardLayouts.init();
    };
    defer parsed.deinit();

    if (parsed.value != .object) return KeyboardLayouts.init();
    const ok = parsed.value.object.get("ok") orelse return KeyboardLayouts.init();
    if (ok != .object) return KeyboardLayouts.init();
    return mod.layoutsFromJson(allocator, ok, "current_index");
}

pub fn parseEvent(allocator: std.mem.Allocator, line: []const u8) !?LayoutEvent {
    var parsed = std.json.parseFromSlice(std.json.Value, allocator, line, .{}) catch {
        return null;
    };
    defer parsed.deinit();

    if (parsed.value != .object) return null;
    const event_name = parsed.value.object.get("event") orelse return null;
    if (event_name != .string) return null;
    if (!std.mem.eql(u8, event_name.string, "keyboard_layout")) return null;

    const data = parsed.value.object.get("data") orelse return null;
    if (data != .object) return null;

    return LayoutEvent{
        .layouts_changed = .{
            .layouts = try mod.layoutsFromJson(allocator, data, "current_index"),
        },
    };
}

test "resolve socket path from environment" {
    const env = mod.DetectionEnv{
        .xdg_runtime_dir = "/run/user/1000",
        .wayland_display = "wayland-0",
    };
    const path = (try resolveSocketPath(std.testing.allocator, env)).?;
    defer std.testing.allocator.free(path);
    try std.testing.expectEqualStrings("/run/user/1000/umbriel-wayland-0.sock", path);
}

test "explicit socket path wins" {
    const env = mod.DetectionEnv{
        .umbriel_socket = "/tmp/umbriel.sock",
        .xdg_runtime_dir = "/run/user/1000",
        .wayland_display = "wayland-0",
    };
    const path = (try resolveSocketPath(std.testing.allocator, env)).?;
    defer std.testing.allocator.free(path);
    try std.testing.expectEqualStrings("/tmp/umbriel.sock", path);
}

test "missing socket environment" {
    try std.testing.expect((try resolveSocketPath(std.testing.allocator, .{})) == null);
}

test "parse layouts response" {
    const json = "{\"ok\":{\"names\":[\"us\",\"de\",\"fr\"],\"current_index\":1}}";
    var layouts = try parseLayoutsResponse(std.testing.allocator, json);
    defer layouts.deinit(std.testing.allocator);

    try std.testing.expectEqual(@as(usize, 3), layouts.len());
    try std.testing.expectEqualStrings("us", layouts.names.items[0]);
    try std.testing.expectEqualStrings("de", layouts.names.items[1]);
    try std.testing.expectEqualStrings("fr", layouts.names.items[2]);
    try std.testing.expectEqualStrings("de", layouts.currentName().?);
}

test "parse layouts response without keyboard" {
    var layouts = try parseLayoutsResponse(std.testing.allocator, "{\"err\":\"no keyboard\"}");
    defer layouts.deinit(std.testing.allocator);
    try std.testing.expect(layouts.isEmpty());
    try std.testing.expectEqual(@as(usize, 0), layouts.current_idx);
}

test "parse layouts changed event" {
    const line = "{\"event\":\"keyboard_layout\",\"data\":{\"names\":[\"us\",\"de\"],\"current_index\":1}}";
    var event = (try parseEvent(std.testing.allocator, line)).?;
    defer event.deinit(std.testing.allocator);

    switch (event) {
        .layouts_changed => |changed| {
            try std.testing.expectEqual(@as(usize, 2), changed.layouts.len());
            try std.testing.expectEqualStrings("de", changed.layouts.currentName().?);
        },
        else => try std.testing.expect(false),
    }
}

test "parse unrelated event" {
    const line = "{\"event\":\"workspaces\",\"data\":[]}";
    try std.testing.expect((try parseEvent(std.testing.allocator, line)) == null);
}

test "parse event without data" {
    const line = "{\"event\":\"keyboard_layout\"}";
    try std.testing.expect((try parseEvent(std.testing.allocator, line)) == null);
}

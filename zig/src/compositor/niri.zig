//! Niri JSON-line socket protocol parsing and client helpers.
const std = @import("std");
const mod = @import("mod.zig");
const socket = @import("socket.zig");

const KeyboardLayouts = mod.KeyboardLayouts;
const LayoutEvent = mod.LayoutEvent;

pub const NiriClient = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    socket_path: []const u8,

    pub fn init(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !NiriClient {
        return .{
            .io = io,
            .allocator = allocator,
            .socket_path = try allocator.dupe(u8, path),
        };
    }

    pub fn deinit(self: *NiriClient) void {
        self.allocator.free(self.socket_path);
    }

    pub fn fromEnvironment(
        io: std.Io,
        allocator: std.mem.Allocator,
        env: mod.DetectionEnv,
    ) !?NiriClient {
        const path = env.niri_socket orelse env.niri_socket_path orelse return null;
        if (!socket.socketExists(io, path)) return null;
        return try init(io, allocator, path);
    }

    pub fn isAvailable(self: *const NiriClient) bool {
        return socket.socketExists(self.io, self.socket_path);
    }

    pub fn getKeyboardLayouts(self: *const NiriClient) !KeyboardLayouts {
        const client = socket.LineClient{
            .io = self.io,
            .allocator = self.allocator,
            .path = self.socket_path,
        };
        const response = try client.requestLine("\"KeyboardLayouts\"");
        defer self.allocator.free(response);
        return parseLayoutsResponse(self.allocator, response);
    }

    pub fn subscribeEvents(self: *const NiriClient) !socket.EventStream {
        var events = try socket.EventStream.connect(self.io, self.allocator, self.socket_path);
        errdefer events.deinit();

        try events.writeLine("\"Subscribe\"");
        try events.writeLine("\"EventStream\"");

        const ack = try events.readLine();
        defer self.allocator.free(ack);
        var parsed = std.json.parseFromSlice(std.json.Value, self.allocator, ack, .{}) catch {
            return error.SubscribeFailed;
        };
        defer parsed.deinit();

        if (parsed.value != .object) return error.SubscribeFailed;
        if (parsed.value.object.get("Ok") == null and parsed.value.object.get("Handled") == null) {
            return error.SubscribeFailed;
        }
        return events;
    }
};

pub fn parseLayoutsResponse(allocator: std.mem.Allocator, json: []const u8) !KeyboardLayouts {
    var parsed = std.json.parseFromSlice(std.json.Value, allocator, json, .{}) catch {
        return KeyboardLayouts.init();
    };
    defer parsed.deinit();
    return parseLayoutsValue(allocator, parsed.value);
}

fn parseLayoutsValue(allocator: std.mem.Allocator, value: std.json.Value) !KeyboardLayouts {
    if (value != .object) return KeyboardLayouts.init();

    if (value.object.get("Ok")) |ok| {
        if (ok == .object) {
            if (ok.object.get("KeyboardLayouts")) |inner| {
                return mod.layoutsFromJson(allocator, inner, "current_idx");
            }
        }
    }
    if (value.object.get("Event")) |event| {
        if (event == .object) {
            if (event.object.get("KeyboardLayoutsChanged")) |inner| {
                return mod.layoutsFromJson(allocator, inner, "current_idx");
            }
        }
    }
    return mod.layoutsFromJson(allocator, value, "current_idx");
}

pub fn parseEvent(allocator: std.mem.Allocator, line: []const u8) !?LayoutEvent {
    var parsed = std.json.parseFromSlice(std.json.Value, allocator, line, .{}) catch {
        return null;
    };
    defer parsed.deinit();

    if (parsed.value != .object) return null;
    const event = parsed.value.object.get("Event") orelse return null;
    if (event != .object) return null;

    if (event.object.get("KeyboardLayoutSwitched")) |switched| {
        if (switched == .object) {
            if (switched.object.get("idx")) |idx| {
                if (idx == .integer and idx.integer >= 0) {
                    return LayoutEvent{
                        .layout_switched = .{
                            .name = try allocator.dupe(u8, ""),
                            .index = @intCast(idx.integer),
                        },
                    };
                }
            }
        }
    }

    if (event.object.get("KeyboardLayoutsChanged")) |changed| {
        if (changed == .object) {
            return LayoutEvent{
                .layouts_changed = .{
                    .layouts = try mod.layoutsFromJson(allocator, changed, "current_idx"),
                },
            };
        }
    }
    return null;
}

test "parse layouts response" {
    const json = "{\"Ok\":{\"KeyboardLayouts\":{\"names\":[\"English (US)\",\"German\",\"French\"],\"current_idx\":1}}}";
    var layouts = try parseLayoutsResponse(std.testing.allocator, json);
    defer layouts.deinit(std.testing.allocator);

    try std.testing.expectEqual(@as(usize, 3), layouts.len());
    try std.testing.expectEqualStrings("English (US)", layouts.names.items[0]);
    try std.testing.expectEqualStrings("German", layouts.names.items[1]);
    try std.testing.expectEqualStrings("French", layouts.names.items[2]);
    try std.testing.expectEqualStrings("German", layouts.currentName().?);
}

test "parse bare layouts object" {
    const json = "{\"names\":[\"English\",\"Deutsch\",\"Francais\"],\"current_idx\":1}";
    var layouts = try parseLayoutsResponse(std.testing.allocator, json);
    defer layouts.deinit(std.testing.allocator);

    try std.testing.expectEqual(@as(usize, 3), layouts.len());
    try std.testing.expectEqualStrings("Deutsch", layouts.currentName().?);
}

test "parse unrelated response" {
    var layouts = try parseLayoutsResponse(std.testing.allocator, "{\"Handled\":{}}");
    defer layouts.deinit(std.testing.allocator);
    try std.testing.expect(layouts.isEmpty());
}

test "parse layout switched event" {
    const line = "{\"Event\":{\"KeyboardLayoutSwitched\":{\"idx\":1}}}";
    var event = (try parseEvent(std.testing.allocator, line)).?;
    defer event.deinit(std.testing.allocator);

    switch (event) {
        .layout_switched => |switched| {
            try std.testing.expectEqual(@as(usize, 1), switched.index);
            try std.testing.expectEqualStrings("", switched.name);
        },
        else => try std.testing.expect(false),
    }
}

test "parse layouts changed event" {
    const line = "{\"Event\":{\"KeyboardLayoutsChanged\":{\"names\":[\"us\",\"de\"],\"current_idx\":1}}}";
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
    const line = "{\"Event\":{\"WindowFocused\":{\"id\":123}}}";
    try std.testing.expect((try parseEvent(std.testing.allocator, line)) == null);
}

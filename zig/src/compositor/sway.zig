//! Sway i3-IPC header and input response parsing.
const std = @import("std");
const KeyboardLayouts = @import("mod.zig").KeyboardLayouts;

pub const ipc_magic = "i3-ipc";
pub const ipc_header_size: usize = 14;
pub const ipc_get_inputs: u32 = 100;
pub const ipc_subscribe: u32 = 2;
pub const max_ipc_payload_size: u32 = 10 * 1024 * 1024;

pub const PayloadError = error{PayloadTooLarge};

fn valueAfterKey(json: []const u8, key: []const u8) ?[]const u8 {
    const key_pos = std.mem.indexOf(u8, json, key) orelse return null;
    return json[key_pos + key.len ..];
}

fn valueAfterColon(after_key: []const u8) ?[]const u8 {
    const colon_pos = std.mem.indexOfScalar(u8, after_key, ':') orelse return null;
    return after_key[colon_pos + 1 ..];
}

pub fn validatePayloadLen(len: u32) PayloadError!usize {
    if (len > max_ipc_payload_size) return error.PayloadTooLarge;
    return @intCast(len);
}

pub fn buildHeader(payload_len: u32, message_type: u32) [ipc_header_size]u8 {
    var header: [ipc_header_size]u8 = @splat(0);
    @memcpy(header[0..ipc_magic.len], ipc_magic);
    const len_bytes: *[4]u8 = @ptrCast(header[6..10].ptr);
    const type_bytes: *[4]u8 = @ptrCast(header[10..14].ptr);
    std.mem.writeInt(u32, len_bytes, payload_len, .little);
    std.mem.writeInt(u32, type_bytes, message_type, .little);
    return header;
}

pub fn extractLayoutNamesArray(allocator: std.mem.Allocator, json: []const u8) !?std.ArrayList([]const u8) {
    const after_key = valueAfterKey(json, "\"xkb_layout_names\"") orelse return null;
    const bracket_pos = std.mem.indexOfScalar(u8, after_key, '[') orelse return null;
    const after_bracket = after_key[bracket_pos + 1 ..];
    const bracket_end = std.mem.indexOfScalar(u8, after_bracket, ']') orelse return null;
    const content = after_bracket[0..bracket_end];

    var names: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (names.items) |name| allocator.free(name);
        names.deinit(allocator);
    }

    var in_string = false;
    var name_start: usize = 0;
    for (content, 0..) |byte, index| {
        if (byte != '"') continue;
        if (in_string) {
            in_string = false;
            if (index > name_start) {
                try names.append(allocator, try allocator.dupe(u8, content[name_start..index]));
            }
        } else {
            in_string = true;
            name_start = index + 1;
        }
    }

    if (names.items.len == 0) {
        names.deinit(allocator);
        return null;
    }
    return names;
}

pub fn extractActiveLayoutIndex(json: []const u8) ?usize {
    const after_key = valueAfterKey(json, "\"xkb_active_layout_index\"") orelse return null;
    const after_colon = valueAfterColon(after_key) orelse return null;
    const digits = std.mem.trimStart(u8, after_colon, " \t\r\n");
    var digit_count: usize = 0;
    while (digit_count < digits.len and std.ascii.isDigit(digits[digit_count])) : (digit_count += 1) {}
    if (digit_count == 0) return null;
    return std.fmt.parseInt(usize, digits[0..digit_count], 10) catch null;
}

pub fn extractActiveLayoutName(allocator: std.mem.Allocator, json: []const u8) !?[]const u8 {
    const after_key = valueAfterKey(json, "\"xkb_active_layout_name\"") orelse return null;
    const after_colon = valueAfterColon(after_key) orelse return null;
    const quote_start = std.mem.indexOfScalar(u8, after_colon, '"') orelse return null;
    const after_quote = after_colon[quote_start + 1 ..];
    const quote_end = std.mem.indexOfScalar(u8, after_quote, '"') orelse return null;
    const name = after_quote[0..quote_end];
    if (name.len == 0) return null;
    return try allocator.dupe(u8, name);
}

pub fn parseInputsResponse(allocator: std.mem.Allocator, json: []const u8) !KeyboardLayouts {
    var layouts = KeyboardLayouts.init();
    errdefer layouts.deinit(allocator);

    if (try extractLayoutNamesArray(allocator, json)) |extracted_names| {
        var names = extracted_names;
        defer {
            for (names.items) |name| allocator.free(name);
            names.deinit(allocator);
        }
        var seen = std.StringHashMap(void).init(allocator);
        defer seen.deinit();
        for (names.items) |name| {
            if (name.len == 0) continue;
            if (seen.contains(name)) continue;
            try seen.put(name, {});
            try layouts.names.append(allocator, try allocator.dupe(u8, name));
        }
    }

    if (extractActiveLayoutIndex(json)) |index| layouts.current_idx = index;

    if (layouts.isEmpty()) {
        if (try extractActiveLayoutName(allocator, json)) |name| {
            try layouts.names.append(allocator, name);
        }
    }

    return layouts;
}

test "build IPC header" {
    const header = buildHeader(0, ipc_get_inputs);
    try std.testing.expectEqualStrings(ipc_magic, header[0..6]);
    try std.testing.expectEqual(@as(u32, 0), std.mem.readInt(u32, @ptrCast(header[6..10].ptr), .little));
    try std.testing.expectEqual(@as(u32, 100), std.mem.readInt(u32, @ptrCast(header[10..14].ptr), .little));
}

test "parse inputs response" {
    const json =
        \\[
        \\    {
        \\        "type": "keyboard",
        \\        "xkb_layout_names": ["English (US)", "German", "French"],
        \\        "xkb_active_layout_index": 1,
        \\        "xkb_active_layout_name": "German"
        \\    }
        \\]
    ;
    var layouts = try parseInputsResponse(std.testing.allocator, json);
    defer layouts.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 3), layouts.len());
    try std.testing.expectEqualStrings("English (US)", layouts.names.items[0]);
    try std.testing.expectEqualStrings("German", layouts.names.items[1]);
    try std.testing.expectEqualStrings("French", layouts.names.items[2]);
    try std.testing.expectEqual(@as(usize, 1), layouts.current_idx);
    try std.testing.expectEqualStrings("German", layouts.currentName().?);
}

test "parse inputs response without a names array" {
    const json =
        \\[
        \\    {
        \\        "type": "keyboard",
        \\        "xkb_active_layout_name": "English (US)"
        \\    }
        \\]
    ;
    var layouts = try parseInputsResponse(std.testing.allocator, json);
    defer layouts.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), layouts.len());
    try std.testing.expectEqualStrings("English (US)", layouts.names.items[0]);
}

test "extract layout names array" {
    const json = "{\"xkb_layout_names\": [\"English\", \"Deutsch\", \"Francais\"]}";
    var names = (try extractLayoutNamesArray(std.testing.allocator, json)).?;
    defer {
        for (names.items) |name| std.testing.allocator.free(name);
        names.deinit(std.testing.allocator);
    }
    try std.testing.expectEqual(@as(usize, 3), names.items.len);
    try std.testing.expectEqualStrings("English", names.items[0]);
    try std.testing.expectEqualStrings("Deutsch", names.items[1]);
    try std.testing.expectEqualStrings("Francais", names.items[2]);
}

test "extract active layout index" {
    try std.testing.expectEqual(@as(usize, 2), extractActiveLayoutIndex("{\"xkb_active_layout_index\": 2}").?);
}

test "validate payload length" {
    try std.testing.expectEqual(@as(usize, 1024), try validatePayloadLen(1024));
    try std.testing.expectEqual(@as(usize, max_ipc_payload_size), try validatePayloadLen(max_ipc_payload_size));
    try std.testing.expectError(error.PayloadTooLarge, validatePayloadLen(max_ipc_payload_size + 1));
}

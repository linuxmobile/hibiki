//! Hyprland socket protocol parsing.
const std = @import("std");
const KeyboardLayouts = @import("mod.zig").KeyboardLayouts;

fn splitOnce(text: []const u8, separator: []const u8) ?struct { []const u8, []const u8 } {
    const separator_pos = std.mem.indexOf(u8, text, separator) orelse return null;
    return .{ text[0..separator_pos], text[separator_pos + separator.len ..] };
}

pub const HyprlandParser = struct {
    pub fn parseDevicesResponse(allocator: std.mem.Allocator, json: []const u8) !KeyboardLayouts {
        var layouts = KeyboardLayouts.init();
        errdefer layouts.deinit(allocator);
        var seen = std.StringHashMap(void).init(allocator);
        defer seen.deinit();

        var search_start: usize = 0;
        while (std.mem.indexOfPos(u8, json, search_start, "\"active_keymap\"")) |key_pos| {
            const colon_pos = std.mem.indexOfScalarPos(u8, json, key_pos, ':') orelse {
                search_start = key_pos + 1;
                continue;
            };
            const value_start = colon_pos + 1;
            const quote_start = std.mem.indexOfScalarPos(u8, json, value_start, '"') orelse {
                search_start = key_pos + 1;
                continue;
            };
            const name_start = quote_start + 1;
            const quote_end = std.mem.indexOfScalarPos(u8, json, name_start, '"') orelse {
                search_start = key_pos + 1;
                continue;
            };

            search_start = quote_end + 1;
            const name = json[name_start..quote_end];
            if (name.len == 0) continue;
            if (seen.contains(name)) continue;
            try seen.put(name, {});
            try layouts.names.append(allocator, try allocator.dupe(u8, name));
        }

        return layouts;
    }

    pub fn parseEvent(line: []const u8) ?struct { []const u8, []const u8 } {
        return splitOnce(line, ">>");
    }

    pub fn isLayoutEvent(event_name: []const u8) bool {
        return std.mem.eql(u8, event_name, "activelayout");
    }

    pub fn parseLayoutEvent(data: []const u8) ?struct { []const u8, []const u8 } {
        return splitOnce(data, ",");
    }
};

test "parse devices response" {
    const json =
        \\{
        \\    "keyboards": [
        \\        { "name": "keyboard1", "active_keymap": "English (US)" },
        \\        { "name": "keyboard2", "active_keymap": "German" }
        \\    ]
        \\}
    ;
    var layouts = try HyprlandParser.parseDevicesResponse(std.testing.allocator, json);
    defer layouts.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 2), layouts.len());
    var has_english = false;
    var has_german = false;
    for (layouts.names.items) |name| {
        if (std.mem.eql(u8, name, "English (US)")) has_english = true;
        if (std.mem.eql(u8, name, "German")) has_german = true;
    }
    try std.testing.expect(has_english);
    try std.testing.expect(has_german);
}

test "parse devices response deduplicates names" {
    const json =
        \\{
        \\    "keyboards": [
        \\        { "active_keymap": "English (US)" },
        \\        { "active_keymap": "English (US)" },
        \\        { "active_keymap": "German" }
        \\    ]
        \\}
    ;
    var layouts = try HyprlandParser.parseDevicesResponse(std.testing.allocator, json);
    defer layouts.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 2), layouts.len());
}

test "parse event" {
    const parts = HyprlandParser.parseEvent("activelayout>>keyboard-name,English (US)").?;
    try std.testing.expectEqualStrings("activelayout", parts[0]);
    try std.testing.expectEqualStrings("keyboard-name,English (US)", parts[1]);
}

test "parse layout event" {
    const parts = HyprlandParser.parseLayoutEvent("at-keyboard,English (US)").?;
    try std.testing.expectEqualStrings("at-keyboard", parts[0]);
    try std.testing.expectEqualStrings("English (US)", parts[1]);
}

test "identify layout events" {
    try std.testing.expect(HyprlandParser.isLayoutEvent("activelayout"));
    try std.testing.expect(!HyprlandParser.isLayoutEvent("workspace"));
}

//! XDG Desktop Portal shortcut conversion and request addressing.
const std = @import("std");
const Command = @import("../domain/commands.zig").Command;

pub const portal_destination = "org.freedesktop.portal.Desktop";
pub const portal_path = "/org/freedesktop/portal/desktop";
pub const shortcuts_interface = "org.freedesktop.portal.GlobalShortcuts";
pub const request_interface = "org.freedesktop.portal.Request";

pub fn commandFor(id: []const u8) ?Command {
    if (std.mem.eql(u8, id, "keystroke-mode")) return .activate_keystroke_mode;
    if (std.mem.eql(u8, id, "bubble-mode")) return .activate_bubble_mode;
    if (std.mem.eql(u8, id, "toggle-mode")) return .toggle_mode;
    if (std.mem.eql(u8, id, "pause")) return .toggle_pause;
    if (std.mem.eql(u8, id, "toggle-focus")) return .toggle_focus;
    return null;
}

fn isAsciiAlphanumeric(byte: u8) bool {
    return std.ascii.isAlphabetic(byte) or std.ascii.isDigit(byte);
}

fn namedKeysym(key: []const u8) ?[]const u8 {
    if (key.len == 1) {
        return switch (key[0]) {
            ' ' => "space",
            '-' => "minus",
            '=' => "equal",
            ',' => "comma",
            '.' => "period",
            '/' => "slash",
            '\\' => "backslash",
            ';' => "semicolon",
            '\'' => "apostrophe",
            '`' => "grave",
            '[' => "bracketleft",
            ']' => "bracketright",
            else => null,
        };
    }

    if (key.len > 64) return null;
    var lower_buffer: [64]u8 = undefined;
    for (key, 0..) |byte, index| lower_buffer[index] = std.ascii.toLower(byte);
    const lower = lower_buffer[0..key.len];

    const named: ?[]const u8 = if (std.mem.eql(u8, lower, "space")) "space" else if (std.mem.eql(u8, lower, "return") or std.mem.eql(u8, lower, "enter")) "Return" else if (std.mem.eql(u8, lower, "escape") or std.mem.eql(u8, lower, "esc")) "Escape" else if (std.mem.eql(u8, lower, "backspace")) "Backspace" else if (std.mem.eql(u8, lower, "delete")) "Delete" else if (std.mem.eql(u8, lower, "tab")) "Tab" else if (std.mem.eql(u8, lower, "insert")) "Insert" else if (std.mem.eql(u8, lower, "home")) "Home" else if (std.mem.eql(u8, lower, "end")) "End" else if (std.mem.eql(u8, lower, "left")) "Left" else if (std.mem.eql(u8, lower, "right")) "Right" else if (std.mem.eql(u8, lower, "up")) "Up" else if (std.mem.eql(u8, lower, "down")) "Down" else if (std.mem.eql(u8, lower, "page_up") or std.mem.eql(u8, lower, "pageup")) "Prior" else if (std.mem.eql(u8, lower, "page_down") or std.mem.eql(u8, lower, "pagedown")) "Next" else if (std.mem.eql(u8, lower, "caps_lock") or std.mem.eql(u8, lower, "capslock")) "Caps_Lock" else if (std.mem.eql(u8, lower, "print")) "Print" else if (std.mem.eql(u8, lower, "pause")) "Pause" else null;
    if (named != null) return named;

    if (lower.len < 2 or lower[0] != 'f') return null;
    for (lower[1..]) |byte| {
        if (!std.ascii.isDigit(byte)) return null;
    }
    return key;
}

pub fn acceleratorToTrigger(
    allocator: std.mem.Allocator,
    accelerator: []const u8,
) !?[]u8 {
    const trimmed = std.mem.trim(u8, accelerator, " \t\r\n");
    if (trimmed.len == 0) return null;

    var parts: std.ArrayList([]const u8) = .empty;
    defer parts.deinit(allocator);
    var rest = trimmed;

    while (std.mem.startsWith(u8, rest, "<")) {
        const end = std.mem.indexOfScalar(u8, rest, '>') orelse return null;
        const modifier_text = rest[1..end];
        var lower_buffer: [16]u8 = undefined;
        if (modifier_text.len > lower_buffer.len) return null;
        for (modifier_text, 0..) |byte, index| lower_buffer[index] = std.ascii.toLower(byte);
        const modifier = if (std.mem.eql(u8, lower_buffer[0..modifier_text.len], "control") or
            std.mem.eql(u8, lower_buffer[0..modifier_text.len], "ctrl")) "CTRL" else if (std.mem.eql(u8, lower_buffer[0..modifier_text.len], "shift")) "SHIFT" else if (std.mem.eql(u8, lower_buffer[0..modifier_text.len], "alt")) "ALT" else if (std.mem.eql(u8, lower_buffer[0..modifier_text.len], "super") or
            std.mem.eql(u8, lower_buffer[0..modifier_text.len], "meta") or
            std.mem.eql(u8, lower_buffer[0..modifier_text.len], "logo")) "LOGO" else return null;

        var duplicate = false;
        for (parts.items) |part| {
            if (std.mem.eql(u8, part, modifier)) {
                duplicate = true;
                break;
            }
        }
        if (!duplicate) try parts.append(allocator, modifier);
        rest = rest[end + 1 ..];
    }

    if (rest.len == 0) return null;

    var key_buffer: [8]u8 = undefined;
    var keysym: []const u8 = undefined;
    if (rest.len == 1 and isAsciiAlphanumeric(rest[0])) {
        key_buffer[0] = std.ascii.toLower(rest[0]);
        keysym = key_buffer[0..1];
    } else {
        keysym = namedKeysym(rest) orelse return null;
    }
    try parts.append(allocator, keysym);

    var output: std.Io.Writer.Allocating = .init(allocator);
    errdefer output.deinit();
    for (parts.items, 0..) |part, index| {
        if (index > 0) try output.writer.writeByte('+');
        try output.writer.writeAll(part);
    }
    return try output.toOwnedSlice();
}

pub fn senderToken(
    allocator: std.mem.Allocator,
    unique_name: []const u8,
) ![]u8 {
    var output: std.Io.Writer.Allocating = .init(allocator);
    errdefer output.deinit();
    const name = if (std.mem.startsWith(u8, unique_name, ":")) unique_name[1..] else unique_name;
    for (name) |byte| try output.writer.writeByte(if (byte == '.') '_' else byte);
    return try output.toOwnedSlice();
}

pub fn requestPath(
    allocator: std.mem.Allocator,
    sender: []const u8,
    token: []const u8,
) ![]u8 {
    return std.fmt.allocPrint(
        allocator,
        "/org/freedesktop/portal/desktop/request/{s}/{s}",
        .{ sender, token },
    );
}

pub fn sessionPath(
    allocator: std.mem.Allocator,
    sender: []const u8,
    token: []const u8,
) ![]u8 {
    return std.fmt.allocPrint(
        allocator,
        "/org/freedesktop/portal/desktop/session/{s}/{s}",
        .{ sender, token },
    );
}

test "convert accelerators to portal triggers" {
    const cases = [_]struct { input: []const u8, expected: []const u8 }{
        .{ .input = "<Shift><Control>b", .expected = "SHIFT+CTRL+b" },
        .{ .input = "<Control>p", .expected = "CTRL+p" },
        .{ .input = "<Control><Alt>Delete", .expected = "CTRL+ALT+Delete" },
        .{ .input = "<Super>Return", .expected = "LOGO+Return" },
        .{ .input = "<Shift>F5", .expected = "SHIFT+F5" },
        .{ .input = "<Control>space", .expected = "CTRL+space" },
    };
    for (cases) |test_case| {
        const trigger = (try acceleratorToTrigger(std.testing.allocator, test_case.input)).?;
        defer std.testing.allocator.free(trigger);
        try std.testing.expectEqualStrings(test_case.expected, trigger);
    }
}

test "reject empty and unknown portal accelerators" {
    const invalid = [_][]const u8{ "", "   ", "<Shift>", "<Hyper>k", "<Shift>mystery" };
    for (invalid) |accelerator| {
        const trigger = try acceleratorToTrigger(std.testing.allocator, accelerator);
        if (trigger) |text| std.testing.allocator.free(text);
        try std.testing.expect(trigger == null);
    }
}

test "map portal shortcut ids to commands" {
    try std.testing.expectEqual(Command.toggle_mode, commandFor("toggle-mode").?);
    try std.testing.expectEqual(Command.toggle_pause, commandFor("pause").?);
    try std.testing.expect(commandFor("nope") == null);
}

test "build portal object paths from a unique bus name" {
    const sender = try senderToken(std.testing.allocator, ":1.42");
    defer std.testing.allocator.free(sender);
    try std.testing.expectEqualStrings("1_42", sender);

    const request = try requestPath(std.testing.allocator, sender, "hibiki_create_1");
    defer std.testing.allocator.free(request);
    try std.testing.expectEqualStrings(
        "/org/freedesktop/portal/desktop/request/1_42/hibiki_create_1",
        request,
    );

    const session = try sessionPath(std.testing.allocator, sender, "hibiki_session_1");
    defer std.testing.allocator.free(session);
    try std.testing.expect(std.mem.startsWith(u8, session, "/org/freedesktop/portal/desktop/session/"));
}

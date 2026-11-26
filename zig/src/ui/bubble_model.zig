//! GTK-free presentation model for keystroke and chat bubbles.
const std = @import("std");
const config = @import("../domain/config.zig");
const keymap = @import("../input/keymap.zig");
const combo = @import("../input/combo.zig");
const XkbState = @import("../input/xkb.zig").XkbState;

pub const Alignment = enum { start, center, end };

pub const Placement = struct {
    horizontal: Alignment,
    vertical: Alignment,
};

pub fn placementFor(position: config.Position) Placement {
    return switch (position) {
        .top_left => .{ .horizontal = .start, .vertical = .start },
        .top_center => .{ .horizontal = .center, .vertical = .start },
        .top_right => .{ .horizontal = .end, .vertical = .start },
        .middle_left => .{ .horizontal = .start, .vertical = .center },
        .center => .{ .horizontal = .center, .vertical = .center },
        .middle_right => .{ .horizontal = .end, .vertical = .center },
        .bottom_left => .{ .horizontal = .start, .vertical = .end },
        .bottom_center => .{ .horizontal = .center, .vertical = .end },
        .bottom_right => .{ .horizontal = .end, .vertical = .end },
    };
}

pub const Corner = enum { top_left, top_right, bottom_right, bottom_left };

/// The square tail sits at the corner the bubble is anchored to.
pub fn squareCorner(position: config.Position) ?Corner {
    return switch (position) {
        .top_left => .top_left,
        .top_right => .top_right,
        .bottom_left => .bottom_left,
        .bottom_right => .bottom_right,
        else => null,
    };
}

test "corner bubbles square the corner facing the screen edge" {
    try std.testing.expectEqual(Corner.top_left, squareCorner(.top_left).?);
    try std.testing.expectEqual(Corner.top_right, squareCorner(.top_right).?);
    try std.testing.expectEqual(Corner.bottom_left, squareCorner(.bottom_left).?);
    try std.testing.expectEqual(Corner.bottom_right, squareCorner(.bottom_right).?);
}

test "edge and centre placements keep every corner rounded" {
    try std.testing.expect(squareCorner(.top_center) == null);
    try std.testing.expect(squareCorner(.middle_left) == null);
    try std.testing.expect(squareCorner(.center) == null);
    try std.testing.expect(squareCorner(.middle_right) == null);
    try std.testing.expect(squareCorner(.bottom_center) == null);
}

pub fn comboLabel(
    allocator: std.mem.Allocator,
    tracker: *const combo.Tracker,
    index: usize,
) ![]u8 {
    const keys = tracker.comboKeys(index);
    var output: std.Io.Writer.Allocating = .init(allocator);
    errdefer output.deinit();
    for (keys, 0..) |code, position| {
        if (position > 0) try output.writer.writeAll("+");
        if (keymap.isModifier(code)) {
            try output.writer.writeAll(modifierLabel(code));
        } else {
            const name = try keymap.keyToDisplayName(allocator, code);
            try output.writer.writeAll(name);
            allocator.free(name);
        }
    }
    return try output.toOwnedSlice();
}

fn modifierLabel(code: u16) []const u8 {
    return switch (code) {
        keymap.key_leftctrl, keymap.key_rightctrl => "Ctrl",
        keymap.key_leftshift, keymap.key_rightshift => "Shift",
        keymap.key_leftalt, keymap.key_rightalt => "Alt",
        keymap.key_leftmeta, keymap.key_rightmeta => "Super",
        else => "?",
    };
}

pub fn countSuffix(allocator: std.mem.Allocator, count: usize) ![]u8 {
    if (count <= 1) return allocator.dupe(u8, "");
    return std.fmt.allocPrint(allocator, " ×{d}", .{count});
}

pub fn fadeOpacity(
    entry: combo.DisplayedKey,
    now_ns: u128,
    timeout_ns: u128,
) f64 {
    const elapsed = now_ns -| entry.last_active_ns;
    if (elapsed >= timeout_ns) return 0.0;
    const fade_start = timeout_ns * 3 / 4;
    if (elapsed <= fade_start) return 1.0;
    const remaining = timeout_ns - elapsed;
    return @as(f64, @floatFromInt(remaining)) /
        @as(f64, @floatFromInt(timeout_ns - fade_start));
}

pub const ChatBubble = struct {
    text: [256]u8 = undefined,
    text_len: usize = 0,
    last_active_ns: u128 = 0,
    max_chars_per_line: usize = 45,

    pub fn clear(self: *ChatBubble) void {
        self.text_len = 0;
    }

    pub fn isEmpty(self: *const ChatBubble) bool {
        return self.text_len == 0;
    }

    pub fn appendChar(self: *ChatBubble, codepoint: u21) bool {
        if (self.text_len >= self.text.len - 4) return false;
        const bytes_written = std.unicode.utf8Encode(codepoint, self.text[self.text_len..]) catch {
            return false;
        };
        self.text_len += bytes_written;
        return true;
    }

    pub fn backspace(self: *ChatBubble) void {
        if (self.text_len == 0) return;
        var start = self.text_len - 1;
        while (start > 0 and (self.text[start] & 0xc0) == 0x80) start -= 1;
        self.text_len = start;
    }

    pub fn textSlice(self: *const ChatBubble) []const u8 {
        return self.text[0..self.text_len];
    }

    pub fn isStale(self: *const ChatBubble, now_ns: u128, timeout_ns: u128) bool {
        const elapsed = now_ns -| self.last_active_ns;
        return elapsed > timeout_ns;
    }

    pub fn needsWrap(self: *const ChatBubble) bool {
        return self.visibleChars() > self.max_chars_per_line;
    }

    fn visibleChars(self: *const ChatBubble) usize {
        return std.unicode.utf8CountCodepoints(self.textSlice()) catch self.text_len;
    }
};

pub const ModifierState = struct {
    ctrl: bool = false,
    alt: bool = false,
    super_key: bool = false,

    pub fn update(self: *ModifierState, code: u16, pressed: bool) void {
        switch (code) {
            keymap.key_leftctrl, keymap.key_rightctrl => self.ctrl = pressed,
            keymap.key_leftalt, keymap.key_rightalt => self.alt = pressed,
            keymap.key_leftmeta, keymap.key_rightmeta => self.super_key = pressed,
            else => {},
        }
    }

    pub fn hasCommandModifier(self: *const ModifierState) bool {
        return self.ctrl or self.alt or self.super_key;
    }
};

pub fn bubbleChar(state: *const XkbState, code: u16) ?u21 {
    if (isIgnoredKey(code)) return null;
    return state.keyChar(code);
}

pub fn isModifierKey(code: u16) bool {
    return switch (code) {
        keymap.key_leftctrl,
        keymap.key_rightctrl,
        keymap.key_leftshift,
        keymap.key_rightshift,
        keymap.key_leftalt,
        keymap.key_rightalt,
        keymap.key_leftmeta,
        keymap.key_rightmeta,
        keymap.key_capslock,
        => true,
        else => false,
    };
}

pub fn isIgnoredKey(code: u16) bool {
    return isModifierKey(code) or switch (code) {
        keymap.key_esc,
        keymap.key_backspace,
        keymap.key_tab,
        keymap.key_enter,
        => true,
        else => false,
    };
}

test "placement maps config positions to alignment" {
    try std.testing.expectEqual(Alignment.start, placementFor(.bottom_left).horizontal);
    try std.testing.expectEqual(Alignment.end, placementFor(.top_right).horizontal);
    try std.testing.expectEqual(Alignment.center, placementFor(.center).horizontal);
    try std.testing.expectEqual(Alignment.end, placementFor(.bottom_center).vertical);
    try std.testing.expectEqual(Alignment.start, placementFor(.top_center).vertical);
}

test "combo labels include modifiers and display names" {
    var tracker = combo.Tracker.init(.{});
    tracker.addKey(.{ .code = keymap.key_leftctrl, .is_repeat = false, .now_ns = 1 });
    tracker.addKey(.{ .code = keymap.key_a, .is_repeat = false, .now_ns = 1 });

    const label = try comboLabel(std.testing.allocator, &tracker, 0);
    defer std.testing.allocator.free(label);
    try std.testing.expectEqualStrings("Ctrl+A", label);

    const single = try countSuffix(std.testing.allocator, 1);
    defer std.testing.allocator.free(single);
    try std.testing.expectEqualStrings("", single);

    const repeated = try countSuffix(std.testing.allocator, 3);
    defer std.testing.allocator.free(repeated);
    try std.testing.expectEqualStrings(" ×3", repeated);
}

test "fade opacity fades only near the timeout" {
    const entry = combo.DisplayedKey{ .last_active_ns = 100 };
    try std.testing.expectEqual(@as(f64, 1.0), fadeOpacity(entry, 100, 1000));
    try std.testing.expectEqual(@as(f64, 1.0), fadeOpacity(entry, 800, 1000));
    const faded = fadeOpacity(entry, 900, 1000);
    try std.testing.expect(faded > 0.0 and faded < 1.0);
    try std.testing.expectEqual(@as(f64, 0.0), fadeOpacity(entry, 1100, 1000));
}

test "chat bubbles append UTF-8, backspace and expire" {
    var bubble = ChatBubble{};
    try std.testing.expect(bubble.isEmpty());
    try std.testing.expect(bubble.appendChar('é'));
    try std.testing.expect(bubble.appendChar('A'));
    try std.testing.expectEqualStrings("éA", bubble.textSlice());
    bubble.backspace();
    try std.testing.expectEqualStrings("é", bubble.textSlice());
    bubble.backspace();
    try std.testing.expect(bubble.isEmpty());

    bubble.last_active_ns = 100;
    try std.testing.expect(!bubble.isStale(1100, 1000));
    try std.testing.expect(bubble.isStale(1101, 1000));
}

test "command modifiers suppress bubble text input" {
    var modifiers = ModifierState{};
    modifiers.update(keymap.key_leftshift, true);
    try std.testing.expect(!modifiers.hasCommandModifier());
    modifiers.update(keymap.key_rightctrl, true);
    try std.testing.expect(modifiers.hasCommandModifier());
    modifiers.update(keymap.key_rightctrl, false);
    try std.testing.expect(!modifiers.hasCommandModifier());
}

//! Bubble-mode lifecycle and display mode switching.
const std = @import("std");
const config = @import("../domain/config.zig");
const keymap = @import("../input/keymap.zig");
const XkbState = @import("../input/xkb.zig").XkbState;
const bubble_model = @import("bubble_model.zig");

pub const max_bubbles: usize = 10;
pub const default_new_bubble_timeout_ns: u128 = 3 * std.time.ns_per_s;

pub const ModeController = struct {
    mode: config.DisplayMode = .keystroke,

    pub fn switchTo(self: *ModeController, mode: config.DisplayMode) bool {
        if (self.mode == mode) return false;
        self.mode = mode;
        return true;
    }

    pub fn toggle(self: *ModeController) config.DisplayMode {
        self.mode = switch (self.mode) {
            .keystroke => .bubble,
            .bubble => .keystroke,
        };
        return self.mode;
    }
};

pub const BubbleController = struct {
    bubbles: [max_bubbles]bubble_model.ChatBubble = undefined,
    bubble_count: usize = 0,
    modifiers: bubble_model.ModifierState = .{},
    want_new_bubble: bool = false,
    display_timeout_ns: u128,
    new_bubble_timeout_ns: u128 = default_new_bubble_timeout_ns,

    pub fn init(display_timeout_ms: u64) BubbleController {
        return .{ .display_timeout_ns = @as(u128, display_timeout_ms) * std.time.ns_per_ms };
    }

    pub fn entries(self: *const BubbleController) []const bubble_model.ChatBubble {
        return self.bubbles[0..self.bubble_count];
    }

    pub fn processKey(
        self: *BubbleController,
        xkb: *XkbState,
        code: u16,
        is_repeat: bool,
        now_ns: u128,
    ) void {
        if (bubble_model.isModifierKey(code)) {
            if (!is_repeat) xkb.updateKey(code, true);
            self.modifiers.update(code, true);
            return;
        }

        if (!is_repeat) xkb.updateKey(code, true);
        self.modifiers.update(code, true);
        if (self.modifiers.hasCommandModifier()) return;

        if (code == keymap.key_backspace) {
            self.backspace();
            return;
        }
        if (code == keymap.key_enter) {
            if (xkb.isShiftActive()) {
                self.ensureActiveBubble(now_ns);
                self.appendToLast('\n', now_ns);
            } else if (self.hasTextInLast()) {
                self.want_new_bubble = true;
            }
            return;
        }

        const decoded = bubble_model.bubbleChar(xkb, code) orelse return;
        if (self.want_new_bubble) {
            self.want_new_bubble = false;
            if (self.hasTextInLast()) self.createBubble(now_ns);
        }
        self.ensureActiveBubble(now_ns);
        self.appendToLast(@intCast(decoded), now_ns);
    }

    pub fn processRelease(self: *BubbleController, xkb: *XkbState, code: u16) void {
        xkb.updateKey(code, false);
        self.modifiers.update(code, false);
    }

    pub fn removeExpired(self: *BubbleController, now_ns: u128) void {
        while (self.bubble_count > 1) {
            const oldest = self.bubbles[0];
            if (!oldest.isStale(now_ns, self.display_timeout_ns)) break;
            self.removeAt(0);
        }
    }

    pub fn reset(self: *BubbleController) void {
        self.bubble_count = 0;
        self.want_new_bubble = false;
        self.modifiers = .{};
    }

    fn ensureActiveBubble(self: *BubbleController, now_ns: u128) void {
        if (self.bubble_count == 0) {
            self.createBubble(now_ns);
            return;
        }
        const last = self.bubbles[self.bubble_count - 1];
        if (last.isStale(now_ns, self.new_bubble_timeout_ns) and !last.isEmpty()) {
            self.createBubble(now_ns);
        }
    }

    fn createBubble(self: *BubbleController, now_ns: u128) void {
        while (self.bubble_count >= max_bubbles) self.removeAt(0);
        self.bubbles[self.bubble_count] = .{ .last_active_ns = now_ns };
        self.bubble_count += 1;
    }

    fn appendToLast(self: *BubbleController, codepoint: u21, now_ns: u128) void {
        if (self.bubble_count == 0) return;
        const bubble = &self.bubbles[self.bubble_count - 1];
        _ = bubble.appendChar(codepoint);
        bubble.last_active_ns = now_ns;
    }

    fn backspace(self: *BubbleController) void {
        if (self.bubble_count == 0) return;
        const last = &self.bubbles[self.bubble_count - 1];
        if (last.isEmpty()) {
            self.removeAt(self.bubble_count - 1);
            if (self.bubble_count > 0) {
                self.bubbles[self.bubble_count - 1].backspace();
            }
            return;
        }
        last.backspace();
    }

    fn hasTextInLast(self: *const BubbleController) bool {
        if (self.bubble_count == 0) return false;
        return !self.bubbles[self.bubble_count - 1].isEmpty();
    }

    fn removeAt(self: *BubbleController, index: usize) void {
        std.debug.assert(index < self.bubble_count);
        var cursor = index;
        while (cursor + 1 < self.bubble_count) : (cursor += 1) {
            self.bubbles[cursor] = self.bubbles[cursor + 1];
        }
        self.bubble_count -= 1;
    }
};

test "mode controller switches and toggles" {
    var controller = ModeController{};
    try std.testing.expectEqual(config.DisplayMode.keystroke, controller.mode);
    try std.testing.expect(controller.switchTo(.bubble));
    try std.testing.expect(!controller.switchTo(.bubble));
    try std.testing.expectEqual(config.DisplayMode.keystroke, controller.toggle());
}

test "shift persists through typed characters" {
    var controller = BubbleController.init(2000);
    var xkb = try XkbState.init(std.testing.allocator, "English (US)");
    defer xkb.deinit();

    controller.processKey(&xkb, keymap.key_leftshift, false, 1);
    try std.testing.expect(xkb.isShiftActive());
    const letters = [_]u16{ keymap.key_h, keymap.key_e, keymap.key_l, keymap.key_l, keymap.key_o };
    for (letters) |code| controller.processKey(&xkb, code, false, 1);

    try std.testing.expectEqual(@as(usize, 1), controller.bubble_count);
    try std.testing.expectEqualStrings("HELLO", controller.entries()[0].textSlice());
}

test "modifier and command keys do not create bubble text" {
    var controller = BubbleController.init(2000);
    var xkb = try XkbState.init(std.testing.allocator, "English (US)");
    defer xkb.deinit();

    controller.processKey(&xkb, keymap.key_leftctrl, false, 1);
    controller.processKey(&xkb, keymap.key_a, false, 1);
    try std.testing.expectEqual(@as(usize, 0), controller.bubble_count);

    controller.processRelease(&xkb, keymap.key_leftctrl);
    controller.processKey(&xkb, keymap.key_a, false, 2);
    try std.testing.expectEqualStrings("a", controller.entries()[0].textSlice());
}

test "enter and backspace manage bubble boundaries" {
    var controller = BubbleController.init(2000);
    var xkb = try XkbState.init(std.testing.allocator, "English (US)");
    defer xkb.deinit();

    controller.processKey(&xkb, keymap.key_a, false, 1);
    controller.processKey(&xkb, keymap.key_enter, false, 2);
    controller.processKey(&xkb, keymap.key_b, false, 3);
    try std.testing.expectEqual(@as(usize, 2), controller.bubble_count);

    controller.processKey(&xkb, keymap.key_backspace, false, 4);
    try std.testing.expectEqual(@as(usize, 2), controller.bubble_count);
    try std.testing.expectEqualStrings("a", controller.entries()[0].textSlice());

    controller.processKey(&xkb, keymap.key_backspace, false, 5);
    try std.testing.expectEqual(@as(usize, 1), controller.bubble_count);
}

test "stale bubbles are capped and expired fronts are removed" {
    var controller = BubbleController.init(100);
    var xkb = try XkbState.init(std.testing.allocator, "English (US)");
    defer xkb.deinit();

    const now_ns = 200 * std.time.ns_per_ms;
    for (0..max_bubbles + 2) |_| {
        controller.processKey(&xkb, keymap.key_a, false, 1);
        controller.processKey(&xkb, keymap.key_enter, false, 1);
    }
    try std.testing.expectEqual(@as(usize, max_bubbles), controller.bubble_count);

    controller.removeExpired(now_ns);
    try std.testing.expect(controller.bubble_count <= 1);
}

//! Offscreen rendering checks for the keystroke bubble view.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const combo = @import("../input/combo.zig");
const keymap = @import("../input/keymap.zig");
const bubble_model = @import("bubble_model.zig");

const BubbleView = struct {
    tracker: combo.Tracker = combo.Tracker.init(.{}),

    fn view(self: *BubbleView, c: *ui.Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .gap = 8 });
        defer ui.end(c);

        const allocator = c.alloc();
        for (0..self.tracker.displayed().len) |index| {
            const label = bubble_model.comboLabel(allocator, &self.tracker, index) catch continue;
            defer allocator.free(label);
            ui.text(c, label, .{ .size = 20 });
        }
    }
};

test "offscreen view renders a tracked modifier combo" {
    var view = BubbleView{};
    view.tracker.addKey(.{ .code = keymap.key_leftctrl, .is_repeat = false, .now_ns = 1 });
    view.tracker.addKey(.{ .code = keymap.key_a, .is_repeat = false, .now_ns = 1 });

    var tester: ui.Tester = undefined;
    try tester.init(std.testing.allocator, .init(&view, BubbleView.view), .{});
    defer tester.deinit();

    try std.testing.expect(tester.hasText("Ctrl+A"));
}

test "offscreen view stays empty before any keys" {
    var view = BubbleView{};
    var tester: ui.Tester = undefined;
    try tester.init(std.testing.allocator, .init(&view, BubbleView.view), .{});
    defer tester.deinit();

    try std.testing.expect(!tester.hasText("Ctrl+A"));
}

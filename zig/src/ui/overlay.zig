//! Layer-shell placement and visibility rules for the feedback windows.
const std = @import("std");
const config = @import("../domain/config.zig");
const combo = @import("../input/combo.zig");
const bubble_model = @import("bubble_model.zig");

pub const Geometry = struct {
    anchor_top: bool = false,
    anchor_right: bool = false,
    anchor_bottom: bool = false,
    anchor_left: bool = false,
    margin_top: i32 = 0,
    margin_right: i32 = 0,
    margin_bottom: i32 = 0,
    margin_left: i32 = 0,

    pub fn eql(a: Geometry, b: Geometry) bool {
        return a.anchor_top == b.anchor_top and
            a.anchor_right == b.anchor_right and
            a.anchor_bottom == b.anchor_bottom and
            a.anchor_left == b.anchor_left and
            a.margin_top == b.margin_top and
            a.margin_right == b.margin_right and
            a.margin_bottom == b.margin_bottom and
            a.margin_left == b.margin_left;
    }

    pub fn fromPosition(position: config.Position, margin: i32) Geometry {
        var geometry: Geometry = switch (position) {
            .top_left => .{ .anchor_top = true, .anchor_left = true },
            .top_center => .{ .anchor_top = true },
            .top_right => .{ .anchor_top = true, .anchor_right = true },
            .middle_left => .{ .anchor_left = true },
            .center => .{},
            .middle_right => .{ .anchor_right = true },
            .bottom_left => .{ .anchor_bottom = true, .anchor_left = true },
            .bottom_center => .{ .anchor_bottom = true },
            .bottom_right => .{ .anchor_bottom = true, .anchor_right = true },
        };
        geometry.margin_top = margin;
        geometry.margin_right = margin;
        geometry.margin_bottom = margin;
        geometry.margin_left = margin;
        return geometry;
    }
};

pub fn keystrokeVisible(
    entries: []const combo.DisplayedKey,
    now_ns: u128,
    timeout_ns: u128,
) bool {
    for (entries) |entry| {
        if (bubble_model.fadeOpacity(entry, now_ns, timeout_ns) > 0) return true;
    }
    return false;
}

pub fn bubbleVisible(
    entries: []const bubble_model.ChatBubble,
    now_ns: u128,
    timeout_ns: u128,
) bool {
    if (entries.len == 0) return false;
    const last = entries[entries.len - 1];
    return !last.isEmpty() and !last.isStale(now_ns, timeout_ns);
}

test "positions map to layer-shell anchors" {
    const cases = [_]struct {
        position: config.Position,
        top: bool,
        right: bool,
        bottom: bool,
        left: bool,
    }{
        .{ .position = .top_left, .top = true, .right = false, .bottom = false, .left = true },
        .{ .position = .top_center, .top = true, .right = false, .bottom = false, .left = false },
        .{ .position = .top_right, .top = true, .right = true, .bottom = false, .left = false },
        .{ .position = .middle_left, .top = false, .right = false, .bottom = false, .left = true },
        .{ .position = .center, .top = false, .right = false, .bottom = false, .left = false },
        .{ .position = .middle_right, .top = false, .right = true, .bottom = false, .left = false },
        .{ .position = .bottom_left, .top = false, .right = false, .bottom = true, .left = true },
        .{ .position = .bottom_center, .top = false, .right = false, .bottom = true, .left = false },
        .{ .position = .bottom_right, .top = false, .right = true, .bottom = true, .left = false },
    };
    for (cases) |case| {
        const geometry = Geometry.fromPosition(case.position, 24);
        try std.testing.expectEqual(case.top, geometry.anchor_top);
        try std.testing.expectEqual(case.right, geometry.anchor_right);
        try std.testing.expectEqual(case.bottom, geometry.anchor_bottom);
        try std.testing.expectEqual(case.left, geometry.anchor_left);
        try std.testing.expectEqual(@as(i32, 24), geometry.margin_top);
        try std.testing.expectEqual(@as(i32, 24), geometry.margin_right);
        try std.testing.expectEqual(@as(i32, 24), geometry.margin_bottom);
        try std.testing.expectEqual(@as(i32, 24), geometry.margin_left);
    }
}

test "feedback windows hide once their content has faded" {
    const entries = [_]combo.DisplayedKey{.{ .last_active_ns = 100 }};
    try std.testing.expect(keystrokeVisible(&entries, 500, 1000));
    try std.testing.expect(!keystrokeVisible(&entries, 1100, 1000));
    try std.testing.expect(!keystrokeVisible(&.{}, 500, 1000));

    var bubble = bubble_model.ChatBubble{ .last_active_ns = 100 };
    _ = bubble.appendChar('a');
    const bubbles = [_]bubble_model.ChatBubble{bubble};
    try std.testing.expect(bubbleVisible(&bubbles, 500, 1000));
    try std.testing.expect(!bubbleVisible(&bubbles, 1101, 1000));
}

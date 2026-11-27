//! Offscreen rendering checks for the keystroke bubble view.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const combo = @import("../input/combo.zig");
const keymap = @import("../input/keymap.zig");
const config = @import("../domain/config.zig");
const font_families = @import("font_families.zig");
const keystroke = @import("keystroke_pills.zig");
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

const KeystrokeView = struct {
    tracker: combo.Tracker,
    options: keystroke.Options,

    fn view(self: *KeystrokeView, c: *ui.Context) void {
        keystroke.renderKeystrokes(c, c.alloc(), &self.tracker, self.options);
    }
};

fn keystrokeOptions(font_family: []const u8, font_size: f64) keystroke.Options {
    return .{
        .position = config.Position.top_center,
        .font_family = font_family,
        .font_size = font_size,
    };
}

test "keystroke view renders a unified word" {
    var tracker = combo.Tracker.init(.{ .unify_words = true });
    tracker.addKey(.{ .code = keymap.key_h, .is_repeat = false, .now_ns = 1, .char = 'h' });
    tracker.addKey(.{ .code = keymap.key_i, .is_repeat = false, .now_ns = 2, .char = 'i' });
    var view = KeystrokeView{ .tracker = tracker, .options = keystrokeOptions("Noto Sans", 1.2) };

    var tester: ui.Tester = undefined;
    try tester.init(std.testing.allocator, .init(&view, KeystrokeView.view), .{});
    defer tester.deinit();

    try std.testing.expect(tester.hasText("hi"));
    try std.testing.expect(!tester.hasText("h"));
    try std.testing.expect(!tester.hasText("i"));
}

test "plain keys use the configured foreground color" {
    var tracker = combo.Tracker.init(.{});
    tracker.addKey(.{ .code = keymap.key_a, .is_repeat = false, .now_ns = 1 });
    var options = keystrokeOptions("Noto Sans", 1.2);
    options.foreground = "#123456";
    var view = KeystrokeView{ .tracker = tracker, .options = options };

    var tester: ui.Tester = undefined;
    try tester.init(std.testing.allocator, .init(&view, KeystrokeView.view), .{});
    defer tester.deinit();
    tester.frame();

    const expected = ui.Color.hex(0x123456);
    var found = false;
    for (tester.ctx.nodes.items) |node| switch (node.content) {
        .text => |tx| if (std.mem.eql(u8, tx.str, "a")) {
            try std.testing.expectApproxEqAbs(expected.r, tx.color.r, 0.001);
            try std.testing.expectApproxEqAbs(expected.g, tx.color.g, 0.001);
            try std.testing.expectApproxEqAbs(expected.b, tx.color.b, 0.001);
            found = true;
        },
        else => {},
    };
    try std.testing.expect(found);
}

test "keystroke view renders keycap glyphs for modifiers" {
    var tracker = combo.Tracker.init(.{});
    tracker.addKey(.{ .code = keymap.key_leftctrl, .is_repeat = false, .now_ns = 1 });
    tracker.addKey(.{ .code = keymap.key_leftshift, .is_repeat = false, .now_ns = 2 });
    tracker.addKey(.{ .code = keymap.key_rightalt, .is_repeat = false, .now_ns = 3 });
    tracker.addKey(.{ .code = keymap.key_a, .is_repeat = false, .now_ns = 4 });
    var view = KeystrokeView{ .tracker = tracker, .options = keystrokeOptions("Noto Sans", 1.2) };

    var tester: ui.Tester = undefined;
    try tester.init(std.testing.allocator, .init(&view, KeystrokeView.view), .{});
    defer tester.deinit();
    tester.frame();

    try std.testing.expect(tester.hasText("⌃"));
    try std.testing.expect(tester.hasText("⇧"));
    try std.testing.expect(tester.hasText("⌥"));
    try std.testing.expect(!tester.hasText("Ctrl"));
    try std.testing.expect(!tester.hasText("Alt"));
}

test "repeated escape keycaps keep a visible glyph" {
    var fonts = font_families.Registrar.init(std.testing.allocator, std.testing.io);
    defer fonts.deinit();
    fonts.registerFamily("SF Compact Text");
    defer ui.unregisterFontFamilies("SF Compact Text");

    const tracker = combo.Tracker.init(.{ .unify_words = true, .max_keys = 5, .separate_duplicate_keys = true });
    var view = KeystrokeView{ .tracker = tracker, .options = .{ .position = config.Position.bottom_left, .font_family = "SF Compact Text", .font_size = 1, .corner_radius = 1 } };
    var tester: ui.Tester = undefined;
    try tester.init(std.testing.allocator, .init(&view, KeystrokeView.view), .{ .width = 900, .height = 200, .scale = 2 });
    defer tester.deinit();
    for (21..25) |index| {
        view.tracker.addKey(.{ .code = keymap.key_esc, .is_repeat = false, .now_ns = index * 2, .char = 0x1b });
        tester.frame();
        view.tracker.releaseKey(.{ .code = keymap.key_esc, .now_ns = index * 2 + 1 });
        tester.frame();
    }
    const rendered = try tester.render(std.testing.allocator);
    defer rendered.deinit(std.testing.allocator);

    const name = try keymap.keyToDisplayName(std.testing.allocator, keymap.key_esc);
    defer std.testing.allocator.free(name);
    var seen: usize = 0;
    for (tester.ctx.nodes.items) |node| switch (node.content) {
        .text => |tx| if (std.mem.eql(u8, tx.str, name)) {
            seen += 1;
            const r = node.rect;
            const x0: usize = @intFromFloat(@max(0, r.x * 2));
            const y0: usize = @intFromFloat(@max(0, r.y * 2));
            const x1: usize = @min(rendered.width, @as(usize, @intFromFloat((r.x + r.w) * 2)));
            const y1: usize = @min(rendered.height, @as(usize, @intFromFloat((r.y + r.h) * 2)));
            var bright: usize = 0;
            for (y0..y1) |y| {
                for (x0..x1) |x| {
                    if (rendered.bytes[(y * rendered.width + x) * 4 + 1] > 160) bright += 1;
                }
            }
            try std.testing.expect(bright > 100);
        },
        else => {},
    };
    try std.testing.expectEqual(@as(usize, 4), seen);
}

test "keystroke view uses a glyph-capable family for special keys" {
    const name = try keymap.keyToDisplayName(std.testing.allocator, keymap.key_backspace);
    defer std.testing.allocator.free(name);
    var tracker = combo.Tracker.init(.{});
    tracker.addKey(.{ .code = keymap.key_backspace, .is_repeat = false, .now_ns = 1 });
    var view = KeystrokeView{ .tracker = tracker, .options = keystrokeOptions("Noto Sans", 1.2) };

    var tester: ui.Tester = undefined;
    try tester.init(std.testing.allocator, .init(&view, KeystrokeView.view), .{});
    defer tester.deinit();
    tester.frame();

    var found = false;
    for (tester.ctx.nodes.items) |node| switch (node.content) {
        .text => |tx| if (std.mem.eql(u8, tx.str, name)) {
            const family = tx.style.family orelse "";
            try std.testing.expect(std.mem.indexOf(u8, family, "DejaVu Sans Mono") != null);
            const layout = tester.text.layout(tx.str, tx.style);
            try std.testing.expect(layout.glyphs.len > 0);
            for (layout.glyphs) |glyph| try std.testing.expect(glyph.glyph != 0);
            found = true;
        },
        else => {},
    };
    try std.testing.expect(found);
}

test "single key pill stays fully rounded at small font size" {
    var tracker = combo.Tracker.init(.{});
    tracker.addKey(.{ .code = keymap.key_a, .is_repeat = false, .now_ns = 1 });
    var options = keystrokeOptions("Noto Sans", 0.6);
    options.corner_radius = 1;
    var view = KeystrokeView{ .tracker = tracker, .options = options };

    var tester: ui.Tester = undefined;
    try tester.init(std.testing.allocator, .init(&view, KeystrokeView.view), .{});
    defer tester.deinit();
    tester.frame();

    var pill_rect: ?ui.Rect = null;
    for (tester.ctx.nodes.items) |node| switch (node.content) {
        .text => |tx| if (std.mem.eql(u8, tx.str, "a")) {
            if (node.parent < tester.ctx.nodes.items.len) {
                pill_rect = tester.ctx.nodes.items[node.parent].rect;
            } else {
                pill_rect = node.rect;
            }
        },
        else => {},
    };
    const rect = pill_rect orelse return error.TextNotFound;
    try std.testing.expect(rect.w > 0);
    try std.testing.expectApproxEqAbs(rect.w, rect.h, 1.0);
}

test "keystroke font size changes rendered text size" {
    var tracker = combo.Tracker.init(.{ .unify_words = true });
    tracker.addKey(.{ .code = keymap.key_h, .is_repeat = false, .now_ns = 1, .char = 'h' });
    tracker.addKey(.{ .code = keymap.key_i, .is_repeat = false, .now_ns = 2, .char = 'i' });

    var small_view = KeystrokeView{ .tracker = tracker, .options = keystrokeOptions("Noto Sans", 1) };
    var small: ui.Tester = undefined;
    try small.init(std.testing.allocator, .init(&small_view, KeystrokeView.view), .{});
    defer small.deinit();
    const small_rect = small.findText("hi") orelse return error.TextNotFound;

    var large_view = KeystrokeView{ .tracker = tracker, .options = keystrokeOptions("Noto Sans", 2) };
    var large: ui.Tester = undefined;
    try large.init(std.testing.allocator, .init(&large_view, KeystrokeView.view), .{});
    defer large.deinit();
    const large_rect = large.findText("hi") orelse return error.TextNotFound;

    try std.testing.expect(large_rect.h > small_rect.h * 1.5);
    try std.testing.expect(large_rect.w > small_rect.w * 1.5);
}

const Blank = struct {
    fn view(_: *Blank, _: *ui.Context) void {}
};

fn isKeycapGlyph(text: []const u8) bool {
    for (text) |byte| {
        if (byte >= 0x80) return true;
    }
    return false;
}

test "every keycap glyph has a real font glyph" {
    var tester: ui.Tester = undefined;
    var blank = Blank{};
    try tester.init(std.testing.allocator, .init(&blank, Blank.view), .{});
    defer tester.deinit();
    tester.text.syncFonts();

    const families = [_][]const u8{
        "DejaVu Sans Mono",
        "Noto Sans, DejaVu Sans Mono",
    };
    for (1..128) |code| {
        const name = keymap.keyToDisplayName(std.testing.allocator, @intCast(code)) catch continue;
        defer std.testing.allocator.free(name);
        if (!isKeycapGlyph(name)) continue;
        for (families) |family| {
            const layout = tester.text.layout(name, .{ .size = 21, .family = family, .weight = .bold });
            try std.testing.expect(layout.glyphs.len > 0);
            for (layout.glyphs) |glyph| {
                try std.testing.expect(glyph.glyph != 0);
            }
        }
    }
}

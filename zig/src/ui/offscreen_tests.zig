//! Offscreen rendering checks for the keystroke bubble view.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const combo = @import("../input/combo.zig");
const keymap = @import("../input/keymap.zig");
const config = @import("../domain/config.zig");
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

fn registerSymbolFont() !void {
    const bytes = std.Io.Dir.cwd().readFileAlloc(
        std.testing.io,
        "/usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf",
        std.testing.allocator,
        .limited(16 * 1024 * 1024),
    ) catch return error.SkipZigTest;
    defer std.testing.allocator.free(bytes);
    try ui.registerFontFace(std.testing.allocator, .{
        .family = "HibikiSymbols",
        .bytes = bytes,
        .ranges = &.{ .{ 0xe000, 0xf8ff }, .{ 0xf0000, 0xffffd } },
    });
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

test "keystroke view uses HibikiSymbols for special keys" {
    try registerSymbolFont();
    defer ui.unregisterFontFamilies("HibikiSymbols");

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
            try std.testing.expect(std.mem.indexOf(u8, family, "HibikiSymbols") != null);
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

fn hasPrivateUse(text: []const u8) bool {
    for (text) |byte| {
        if (byte >= 0xee and byte <= 0xf4) return true;
    }
    return false;
}

test "every keymap symbol has a real glyph in HibikiSymbols" {
    try registerSymbolFont();
    defer ui.unregisterFontFamilies("HibikiSymbols");

    var tester: ui.Tester = undefined;
    var blank = Blank{};
    try tester.init(std.testing.allocator, .init(&blank, Blank.view), .{});
    defer tester.deinit();
    tester.text.syncFonts();
    try std.testing.expect(tester.text.hasFamily("HibikiSymbols"));

    const families = [_][]const u8{ "HibikiSymbols", "HibikiSymbols, Noto Sans", "HibikiSymbols, Noto Sans Mono" };
    for (1..128) |code| {
        const name = keymap.keyToDisplayName(std.testing.allocator, @intCast(code)) catch continue;
        defer std.testing.allocator.free(name);
        if (!hasPrivateUse(name)) continue;
        for (families) |family| {
            const layout = tester.text.layout(name, .{ .size = 21, .family = family, .weight = .bold });
            try std.testing.expect(layout.glyphs.len > 0);
            for (layout.glyphs) |glyph| {
                try std.testing.expect(glyph.glyph != 0);
            }
        }
    }
}

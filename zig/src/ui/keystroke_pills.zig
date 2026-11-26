//! Pink pill presentation for the layer-shell feedback windows.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const config = @import("../domain/config.zig");
const keymap = @import("../input/keymap.zig");
const combo = @import("../input/combo.zig");
const bubble_model = @import("bubble_model.zig");
const icons = @import("icons.zig");
const launcher_view = @import("launcher_view.zig");

const default_shell = ui.Color.hex(0xff2f61);
const default_ink = ui.Color.hex(0x111111);

pub const Options = struct {
    position: config.Position,
    background: ?[]const u8 = null,
    foreground: ?[]const u8 = null,
    opacity: f64 = 1,
    shell_override: ?ui.Color = null,
    ink_override: ?ui.Color = null,
    super_icon: config.SuperKeyIconConfig = .{},
    io: ?std.Io = null,
    font_family: []const u8 = "",
    corner_radius: f64 = 0.36,
};

fn keyToken(allocator: std.mem.Allocator, code: u16) ![]u8 {
    return keyTokenCase(allocator, code, false);
}

fn hasSymbolGlyph(text: []const u8) bool {
    for (text) |byte| {
        if (byte == 0xee or byte == 0xef or byte == 0xf3 or byte == 0xf4) return true;
    }
    return false;
}

fn symbolFamily(c: *ui.Context, configured: []const u8) []const u8 {
    if (configured.len == 0) return "HibikiSymbols";
    return c.print("HibikiSymbols, {s}", .{configured});
}

fn keyTokenCase(allocator: std.mem.Allocator, code: u16, uppercase: bool) ![]u8 {
    const name = try keymap.keyToDisplayName(allocator, code);
    if (name.len != 1) return name;
    if (uppercase) {
        if (name[0] >= 'a' and name[0] <= 'z') name[0] -= 'a' - 'A';
    } else if (name[0] >= 'A' and name[0] <= 'Z') {
        name[0] += 'a' - 'A';
    }
    return name;
}

fn hasModifier(keys: []const u16) bool {
    for (keys) |code| {
        if (keymap.isModifier(code)) return true;
    }
    return false;
}

fn hasShift(keys: []const u16) bool {
    for (keys) |code| {
        if (code == keymap.key_leftshift or code == keymap.key_rightshift) return true;
    }
    return false;
}

fn colorFromHex(value: ?[]const u8, fallback: ui.Color) ui.Color {
    const text = value orelse return fallback;
    const rgb = icons.parseHexColor(text) orelse return fallback;
    return .{
        .r = @as(f32, @floatFromInt(rgb[0])) / 255,
        .g = @as(f32, @floatFromInt(rgb[1])) / 255,
        .b = @as(f32, @floatFromInt(rgb[2])) / 255,
    };
}

const Palette = struct {
    shell: ui.Color,
    ink: ui.Color,
};

fn palette(options: Options) Palette {
    return .{
        .shell = (options.shell_override orelse colorFromHex(options.background, default_shell))
            .alpha(@floatCast(options.opacity)),
        .ink = options.ink_override orelse colorFromHex(options.foreground, default_ink),
    };
}

fn pillStyle(color: ui.Color) ui.Style {
    return .{
        .width = .auto,
        .height = .{ .px = 54 },
        .background = color,
        .radius = 27,
        .padding = .{ .top = 12, .right = 18, .bottom = 12, .left = 14 },
        .align_items = .center,
        .justify = .center,
        .gap = 4,
        .shadow = .{ .color = ui.Color.hex(0x000000).alpha(0.25), .blur = 12, .y = 3 },
    };
}

fn supportedImage(path: []const u8) bool {
    const ext = std.fs.path.extension(path);
    return std.ascii.eqlIgnoreCase(ext, ".svg") or
        std.ascii.eqlIgnoreCase(ext, ".png") or
        std.ascii.eqlIgnoreCase(ext, ".webp");
}

fn superGlyph(c: *ui.Context, p: Palette, icon: config.SuperKeyIconConfig, io: ?std.Io) void {
    switch (icon.mode) {
        .symbolic, .icon => {
            const name = icon.icon_name orelse "";
            if (name.len > 0) {
                ui.icon(c, name, .{ .size = 19, .color = p.ink });
                return;
            }
        },
        .image => {
            const path = icon.image_path orelse "";
            if (io) |input_output| {
                if (path.len > 0 and supportedImage(path)) {
                    const bytes = std.Io.Dir.cwd().readFileAlloc(input_output, path, c.alloc(), .limited(16 * 1024 * 1024)) catch "";
                    if (bytes.len > 0) {
                        if (std.ascii.eqlIgnoreCase(std.fs.path.extension(path), ".svg")) {
                            const fg = launcher_view.hex(c, p.ink);
                            const bg = launcher_view.hex(c, p.shell);
                            const source = launcher_view.colorize(c, bytes, p.ink, p.shell);
                            const key = c.print("keystroke-super-image-{s}-{s}-{s}", .{ path, fg, bg });
                            _ = ui.svg(c, .{ .key = key, .bytes = source, .width = 19, .height = 19 });
                        } else {
                            const key = c.print("keystroke-super-image-{s}", .{path});
                            _ = ui.image(c, .{
                                .key = key,
                                .bytes = bytes,
                                .box = .{ .w = 19, .h = 21 },
                                .radius = 0,
                                .scale = 1,
                            });
                        }
                        return;
                    }
                }
            }
        },
        .hibiki => {},
    }

    const fg = launcher_view.hex(c, p.ink);
    const bg = launcher_view.hex(c, p.shell);
    const source = launcher_view.logo(c, p.ink, p.shell);
    const key = c.print("keystroke-symbolic-{s}-{s}", .{ fg, bg });
    _ = ui.svg(c, .{ .key = key, .bytes = source, .width = 19, .height = 21 });
}

fn renderKey(c: *ui.Context, allocator: std.mem.Allocator, code: u16, p: Palette, icon: config.SuperKeyIconConfig, uppercase: bool, io: ?std.Io, font_family: []const u8) void {
    if (keymap.isSuperKey(code)) {
        superGlyph(c, p, icon, io);
    } else if (code == keymap.key_leftshift or code == keymap.key_rightshift) {
        ui.icon(c, "arrow.up", .{ .size = 17, .weight = .bold, .color = p.ink });
    } else if (code == keymap.key_leftctrl or code == keymap.key_rightctrl) {
        ui.text(c, "Ctrl", .{ .size = 19, .weight = .bold, .color = p.ink });
    } else if (code == keymap.key_leftalt or code == keymap.key_rightalt) {
        ui.text(c, "Alt", .{ .size = 19, .weight = .bold, .color = p.ink });
    } else {
        const name = keyTokenCase(allocator, code, uppercase) catch return;
        defer allocator.free(name);
        const family = if (hasSymbolGlyph(name)) symbolFamily(c, font_family) else null;
        ui.text(c, name, .{ .size = 21, .weight = .bold, .color = p.ink, .family = family });
    }
}

fn renderPlainKey(c: *ui.Context, allocator: std.mem.Allocator, code: u16, font_family: []const u8) void {
    const name = keyToken(allocator, code) catch return;
    defer allocator.free(name);
    const glyphs = std.unicode.utf8CountCodepoints(name) catch name.len;
    const width: ui.Length = if (glyphs == 1) .{ .px = 54 } else .auto;
    ui.row(c, .{
        .width = width,
        .height = .{ .px = 54 },
        .background = c.theme.surface,
        .radius = 27,
        .corner_circular = true,
        .padding = .{ .top = 12, .right = 14, .bottom = 12, .left = 14 },
        .align_items = .center,
        .justify = .center,
        .shadow = .{ .color = ui.Color.hex(0x000000).alpha(0.25), .blur = 12, .y = 3 },
    });
    defer ui.end(c);
    const family = if (hasSymbolGlyph(name)) symbolFamily(c, font_family) else null;
    ui.text(c, name, .{ .size = 21, .weight = .bold, .color = c.theme.text, .family = family });
}

pub fn renderKeystrokes(
    c: *ui.Context,
    allocator: std.mem.Allocator,
    tracker: *const combo.Tracker,
    options: Options,
) void {
    const placement = bubble_model.placementFor(options.position);
    ui.row(c, .{
        .width = .fill,
        .height = .fill,
        .justify = switch (placement.horizontal) {
            .start => .start,
            .center => .center,
            .end => .end,
        },
        .align_items = switch (placement.vertical) {
            .start => .start,
            .center => .center,
            .end => .end,
        },
        .gap = 12,
    });
    defer ui.end(c);

    const p = palette(options);
    for (0..tracker.displayed().len) |index| {
        const keys = tracker.comboKeys(index);
        if (!hasModifier(keys)) {
            if (keys.len > 0) renderPlainKey(c, allocator, keys[0], options.font_family);
            continue;
        }
        ui.row(c, pillStyle(p.shell));
        defer ui.end(c);
        for (keys, 0..) |code, position| {
            if (position > 0) {
                ui.text(c, "+", .{ .size = 19, .weight = .bold, .color = p.ink });
            }
            renderKey(c, allocator, code, p, options.super_icon, hasShift(keys), options.io, options.font_family);
        }
    }
}

fn drawBubbleBody(
    c: *ui.Context,
    p: Palette,
    bubble: bubble_model.ChatBubble,
    radius: f32,
) void {
    var style = pillStyle(p.shell);
    style.height = .{ .px = 44 };
    style.radius = radius;
    style.direction = .row;
    style.padding = .{};
    style.gap = 0;
    style.justify = .center;
    style.align_items = .center;
    _ = c.open(style, null);
    defer c.end();

    var text_style = pillStyle(p.shell);
    text_style.background = null;
    text_style.shadow = null;
    text_style.radius = 0;
    text_style.height = .fill;
    text_style.align_items = .center;
    text_style.justify = .center;
    ui.row(c, text_style);
    defer ui.end(c);
    ui.text(c, bubble.textSlice(), .{ .size = 19, .weight = .semibold, .color = p.ink });
}

pub fn renderBubbles(
    c: *ui.Context,
    allocator: std.mem.Allocator,
    entries: []const bubble_model.ChatBubble,
    options: Options,
) void {
    _ = allocator;
    const placement = bubble_model.placementFor(options.position);
    ui.column(c, .{
        .width = .fill,
        .height = .fill,
        .justify = switch (placement.vertical) {
            .start => .start,
            .center => .center,
            .end => .end,
        },
        .align_items = switch (placement.horizontal) {
            .start => .start,
            .center => .center,
            .end => .end,
        },
        .gap = 10,
    });
    defer ui.end(c);

    const p = palette(options);
    const corner = bubble_model.squareCorner(options.position);
    const radius = @min(
        @as(f32, @floatCast(std.math.clamp(options.corner_radius, 0, 1) * 50.0)),
        22.0,
    );
    for (entries) |bubble| {
        const has_patch = corner != null and radius > 0;
        if (!has_patch) {
            drawBubbleBody(c, p, bubble, radius);
            continue;
        }

        const anchored_left = switch (corner.?) {
            .top_left, .bottom_left => true,
            .top_right, .bottom_right => false,
        };
        const anchored_top = switch (corner.?) {
            .top_left, .top_right => true,
            .bottom_left, .bottom_right => false,
        };
        var wrapper = ui.Style{
            .direction = .row,
            .width = .auto,
            .height = .auto,
            .padding = .{},
            .gap = 0,
            .align_items = if (anchored_top) .start else .end,
            .justify = .start,
        };
        wrapper.offset = .{ .x = if (anchored_left) -radius else radius };
        _ = c.open(wrapper, null);
        defer c.end();

        const patch = ui.Style{
            .width = .{ .px = radius },
            .height = .{ .px = radius },
            .background = p.shell,
            .radius = 0,
            .layer = 1,
            .offset = .{ .x = if (anchored_left) radius else -radius },
        };
        if (anchored_left) _ = c.leaf(patch, .none, null);
        drawBubbleBody(c, p, bubble, radius);
        if (!anchored_left) _ = c.leaf(patch, .none, null);
    }
}

test "modifier combos are distinguished from plain keys" {
    try std.testing.expect(hasModifier(&.{ keymap.key_leftmeta, keymap.key_j }));
    try std.testing.expect(hasModifier(&.{keymap.key_leftshift}));
    try std.testing.expect(!hasModifier(&.{keymap.key_a}));
}

test "shift combos keep uppercase letters" {
    const upper = try keyTokenCase(std.testing.allocator, keymap.key_s, true);
    defer std.testing.allocator.free(upper);
    try std.testing.expectEqualStrings("S", upper);
    const lower = try keyToken(std.testing.allocator, keymap.key_s);
    defer std.testing.allocator.free(lower);
    try std.testing.expectEqualStrings("s", lower);
}

test "key tokens are lowercase single letters" {
    const letter = try keyToken(std.testing.allocator, keymap.key_j);
    defer std.testing.allocator.free(letter);
    try std.testing.expectEqualStrings("j", letter);
    const function = try keyToken(std.testing.allocator, keymap.key_f1);
    defer std.testing.allocator.free(function);
    try std.testing.expectEqualStrings("F1", function);
}

test "symbol glyphs are detected by private-use UTF-8" {
    try std.testing.expect(hasSymbolGlyph("\xf3\xb0\x8c\x91"));
    try std.testing.expect(!hasSymbolGlyph("Enter"));
}

test "super key images accept svg png and webp" {
    try std.testing.expect(supportedImage("icon.svg"));
    try std.testing.expect(supportedImage("icon.PNG"));
    try std.testing.expect(supportedImage("icon.webp"));
    try std.testing.expect(!supportedImage("icon.txt"));
}

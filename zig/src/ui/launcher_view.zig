//! Launcher screen modeled on the original GTK launcher.
const std = @import("std");
const ui = @import("nanoui").ui;
const app_options = @import("app_options");
const config = @import("../domain/config.zig");
const launcher = @import("launcher.zig");

const Palette = struct {
    page: ui.Color,
    card: ui.Color,
    preview: ui.Color,
    panel: ui.Color,
    border: ui.Color,
    chip: ui.Color,
};

fn palette(c: *ui.Context) Palette {
    if (c.theme.dark) {
        return .{
            .page = ui.Color.hex(0x0f0f11),
            .card = ui.Color.hex(0x1c1c1e),
            .preview = ui.Color.hex(0x121214),
            .panel = ui.Color.hex(0x09090b),
            .border = ui.Color.hex(0xff2d55),
            .chip = ui.Color.hex(0x1c1c1e),
        };
    }
    return .{
        .page = c.theme.background,
        .card = c.theme.surface,
        .preview = c.theme.background,
        .panel = c.theme.background.mix(.black, 0.2),
        .border = c.theme.accent,
        .chip = c.theme.background,
    };
}

pub const Delegate = struct {
    ctx: *anyopaque,
    on_action: *const fn (*anyopaque, launcher.LauncherAction) void,
};

const keyboard_svg =
    \\<svg viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg">
    \\<rect x="2.5" y="5.5" width="19" height="13" rx="2.5" stroke="currentColor" stroke-width="1.6"/>
    \\<path d="M6 9.5 L6.1 9.5 M9.5 9.5 L9.6 9.5 M13 9.5 L13.1 9.5 M16.5 9.5 L16.6 9.5 M6 12.5 L6.1 12.5 M9.5 12.5 L9.6 12.5 M13 12.5 L13.1 12.5 M16.5 12.5 L16.6 12.5 M8 15.5 L16 15.5" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>
    \\</svg>
;

fn channel(value: f32) u8 {
    return @intFromFloat(@round(@min(@max(value, @as(f32, 0)), @as(f32, 1)) * 255));
}

pub fn hex(c: *ui.Context, color: ui.Color) []const u8 {
    const digits = "0123456789abcdef";
    const out = c.alloc().alloc(u8, 7) catch return "#000000";
    const values = [3]u8{ channel(color.r), channel(color.g), channel(color.b) };
    out[0] = '#';
    for (values, 0..) |value, index| {
        out[1 + index * 2] = digits[value >> 4];
        out[2 + index * 2] = digits[value & 0x0f];
    }
    return out;
}

fn vspace(c: *ui.Context, height: f32) void {
    _ = c.leaf(.{ .height = .{ .px = height } }, .none, null);
}

fn replace(c: *ui.Context, source: []const u8, needle: []const u8, with: []const u8) []const u8 {
    const size = std.mem.replacementSize(u8, source, needle, with);
    const out = c.alloc().alloc(u8, size) catch return source;
    _ = std.mem.replace(u8, source, needle, with, out);
    return out;
}

pub fn colorize(c: *ui.Context, source_svg: []const u8, foreground: ui.Color, background: ui.Color) []const u8 {
    const with_fg = replace(c, source_svg, "currentColor", hex(c, foreground));
    return replace(c, with_fg, "currentBackgroundColor", hex(c, background));
}

pub fn logo(c: *ui.Context, foreground: ui.Color, background: ui.Color) []const u8 {
    return colorize(c, app_options.logo_svg, foreground, background);
}

fn renderLogo(c: *ui.Context) void {
    const source = logo(c, c.theme.text, c.theme.background);
    _ = ui.svg(c, .{
        .key = if (c.theme.dark) "hibiki-logo-dark" else "hibiki-logo-light",
        .bytes = source,
        .width = 74,
        .height = 80,
    });
}

fn renderIcon(c: *ui.Context, card: launcher.Card) void {
    ui.row(c, .{
        .width = .{ .px = 40 },
        .height = .{ .px = 40 },
        .background = c.theme.text.alpha(0.08),
        .radius = 8,
        .align_items = .center,
        .justify = .center,
    });
    defer ui.end(c);
    switch (card.action) {
        .keystroke_mode => _ = ui.svg(c, .{
            .key = "launcher-keyboard",
            .bytes = keyboard_svg,
            .size = 20,
            .current = c.theme.text,
        }),
        .bubble_mode => ui.icon(c, "exclamationmark.triangle", .{ .size = 19 }),
        .settings => ui.icon(c, "gearshape", .{ .size = 19 }),
    }
}

fn renderCardHeader(c: *ui.Context, card: launcher.Card) void {
    ui.row(c, .{
        .width = .fill,
        .align_items = .center,
        .justify = .space_between,
    });
    defer ui.end(c);
    renderIcon(c, card);
    ui.icon(c, "chevron.right", .{ .size = 14, .color = c.theme.muted });
}

fn renderKeystrokePreview(c: *ui.Context, p: Palette) void {
    ui.row(c, .{
        .width = .fill,
        .height = .{ .px = 220 },
        .background = p.preview,
        .radius = 12,
        .align_items = .center,
        .justify = .center,
        .gap = 12,
        .clip = true,
    });
    defer ui.end(c);

    const chips = [_][]const u8{ "Ctrl + J", "G", "I", "T" };
    for (chips, 0..) |chip, index| {
        ui.row(c, .{
            .width = .{ .px = if (index == 0) 94 else 42 },
            .height = .{ .px = 42 },
            .background = p.panel,
            .radius = 21,
            .align_items = .center,
            .justify = .center,
            .clip = true,
        });
        ui.text(c, chip, .{ .size = 13, .weight = .semibold, .color = c.theme.text });
        ui.end(c);
    }
}

fn renderBubblePreview(c: *ui.Context, p: Palette) void {
    ui.column(c, .{
        .width = .fill,
        .height = .{ .px = 220 },
        .background = p.preview,
        .radius = 12,
        .padding = .all(18),
        .justify = .center,
        .gap = 12,
        .clip = true,
    });
    defer ui.end(c);

    const lines = [_][]const u8{
        "3 years ago, I've started this channel to show my ricing.",
        "I had zero video skills at that time",
        "Then, it's has passed 100k subscribers",
    };
    for (lines) |line| {
        ui.row(c, .{
            .width = .{ .px = 238 },
            .padding = .xy(12, 10),
            .background = p.panel,
            .radius = 12,
        });
        ui.text(c, line, .{
            .size = 13,
            .color = c.theme.text,
            .wrap = true,
            .line_height = 18,
        });
        ui.end(c);
    }
}

fn renderCard(c: *ui.Context, p: Palette, delegate: Delegate, card: launcher.Card) void {
    const interaction = ui.pressable(c, .{
        .width = .{ .px = 356 },
        .height = .{ .px = 416 },
        .background = p.card,
        .border = p.border,
        .radius = 12,
        .padding = .all(24),
        .direction = .column,
        .gap = 0,
    }, c.theme.surface_hover);
    defer ui.end(c);
    if (interaction.clicked) delegate.on_action(delegate.ctx, card.action);

    renderCardHeader(c, card);
    vspace(c, 30);
    ui.column(c, .{ .width = .fill, .gap = 4 });
    defer ui.end(c);
    ui.text(c, card.title, .{ .size = 16, .weight = .bold, .color = c.theme.text });
    ui.text(c, card.description, .{ .size = 13, .weight = .semibold, .color = c.theme.text });
    vspace(c, 41);
    switch (card.action) {
        .keystroke_mode => renderKeystrokePreview(c, p),
        else => renderBubblePreview(c, p),
    }
}

fn renderBinding(c: *ui.Context, allocator: std.mem.Allocator, p: Palette, binding: launcher.Binding) void {
    ui.row(c, .{ .width = .{ .px = 310 }, .gap = 20, .align_items = .center });
    defer ui.end(c);

    const label = launcher.formatHotkey(allocator, binding.accelerator) catch binding.accelerator;
    const chip_width = @max(@as(f32, 64), @as(f32, @floatFromInt(label.len)) * 5.9 + 22);
    ui.row(c, .{ .width = .{ .px = 120 }, .height = .{ .px = 26 }, .align_items = .center });
    ui.row(c, .{
        .width = .{ .px = chip_width },
        .height = .{ .px = 26 },
        .background = p.chip,
        .border = c.theme.border.alpha(0.6),
        .radius = 6,
        .align_items = .center,
        .justify = .center,
        .clip = true,
    });
    ui.text(c, label, .{
        .size = 12,
        .weight = .medium,
        .color = c.theme.text,
    });
    ui.end(c);
    ui.end(c);
    ui.text(c, binding.description, .{ .size = 13, .color = c.theme.muted });
}

fn renderKeybinds(c: *ui.Context, allocator: std.mem.Allocator, p: Palette, value: *const config.KeystrokeConfig) void {
    ui.column(c, .{ .width = .fill, .align_items = .center });
    defer ui.end(c);

    ui.row(c, .{ .width = .{ .px = 592 } });
    ui.text(c, "KEYBINDS", .{ .size = 11, .weight = .bold, .color = c.theme.muted, .tracking = 0.5 });
    ui.end(c);
    vspace(c, 27);

    const shown = launcher.bindings(value);
    for (0..3) |row| {
        if (row > 0) vspace(c, 13);
        ui.row(c, .{ .width = .{ .px = 700 }, .gap = 14, .justify = .center });
        renderBinding(c, allocator, p, shown[row * 2]);
        renderBinding(c, allocator, p, shown[row * 2 + 1]);
        ui.end(c);
    }
}

pub fn render(
    c: *ui.Context,
    allocator: std.mem.Allocator,
    value: *const config.KeystrokeConfig,
    delegate: Delegate,
) void {
    const p = palette(c);
    ui.column(c, .{
        .width = .fill,
        .height = .fill,
        .align_items = .center,
        .justify = .start,
        .background = p.page,
        .padding = .{ .top = 48, .bottom = 32 },
        .scroll = true,
    });
    defer ui.end(c);

    renderLogo(c);
    vspace(c, 24);
    ui.text(c, "Hibiki", .{ .size = 24, .weight = .bold, .color = c.theme.text });
    vspace(c, 8);
    ui.text(c, "Visualize your keystrokes and shortcuts — or just hear them.", .{
        .size = 13,
        .color = c.theme.muted,
    });
    vspace(c, 45);

    const available = launcher.cards();
    ui.row(c, .{ .gap = 45 });
    renderCard(c, p, delegate, available[0]);
    renderCard(c, p, delegate, available[1]);
    ui.end(c);
    vspace(c, 40);

    renderKeybinds(c, allocator, p, value);
    vspace(c, 44);
    if (ui.button(c, "Preferences", .{ .variant = .ghost, .icon = "gearshape" }).clicked) {
        delegate.on_action(delegate.ctx, .settings);
    }
}

test "launcher delegates use the matching action" {
    try std.testing.expectEqual(launcher.LauncherAction.keystroke_mode, launcher.cards()[0].action);
    try std.testing.expectEqual(launcher.LauncherAction.bubble_mode, launcher.cards()[1].action);
}

test "embedded logo uses the source SVG color placeholders" {
    try std.testing.expect(std.mem.indexOf(u8, app_options.logo_svg, "currentColor") != null);
    try std.testing.expect(std.mem.indexOf(u8, app_options.logo_svg, "currentBackgroundColor") != null);
}

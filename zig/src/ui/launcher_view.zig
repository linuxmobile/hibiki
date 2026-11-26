//! Launcher screen modeled on the original GTK launcher.
const std = @import("std");
const ui = @import("nanoui").ui;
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

const logo_svg =
    \\<svg width="341" height="366" viewBox="0 0 341 366" fill="none" xmlns="http://www.w3.org/2000/svg">
    \\<path d="M170.43 23.4653C175.16 23.4653 178.136 23.4613 180.738 23.5531C255.049 26.1767 314.683 85.8108 317.307 160.122C317.399 162.724 317.395 165.7 317.395 170.43V294.88C317.394 320.956 296.256 342.095 270.18 342.095C256.075 342.095 245.172 335.594 237.769 329.463C230.551 323.487 224.622 316.119 220.705 311.288C220.597 311.155 220.537 311.106 220.532 311.103C220.53 311.102 220.523 311.097 220.511 311.091C220.484 311.078 220.323 311.003 219.962 310.924C219.592 310.844 218.938 310.746 217.93 310.746C216.684 310.746 215.974 310.896 215.664 310.982C215.467 311.036 215.367 311.081 215.333 311.099C215.423 311.04 215.167 311.149 214.707 311.965C211.272 318.056 206.319 325.081 199.554 330.835C192.685 336.678 182.823 342.095 170.43 342.095C158.037 342.095 148.174 336.678 141.306 330.835C134.54 325.081 129.588 318.056 126.152 311.965C125.693 311.151 125.437 311.041 125.525 311.099C125.49 311.081 125.391 311.036 125.195 310.982C124.886 310.896 124.176 310.746 122.93 310.746C121.922 310.746 121.267 310.844 120.897 310.924C120.536 311.003 120.375 311.078 120.349 311.091C120.336 311.097 120.33 311.102 120.327 311.103C120.323 311.106 120.263 311.155 120.154 311.288C116.238 316.119 110.308 323.487 103.091 329.463C95.6872 335.594 84.7843 342.095 70.6797 342.095C44.6036 342.095 23.4649 320.956 23.4648 294.88V170.43C23.4648 165.7 23.4609 162.724 23.5527 160.122C26.1763 85.8108 85.8104 26.1767 160.121 23.5531C162.724 23.4613 165.699 23.4653 170.43 23.4653Z" fill="{s}" stroke="{s}" stroke-width="46.93" stroke-linejoin="round"/>
    \\<path d="M170.43 34.5805C175.255 34.5805 177.989 34.5783 180.346 34.6615C248.826 37.0792 303.781 92.0341 306.198 160.514C306.281 162.871 306.279 165.605 306.279 170.43V294.88C306.279 314.818 290.117 330.98 270.18 330.98C259.65 330.98 251.189 326.146 244.857 320.903C238.624 315.741 233.356 309.243 229.338 304.288C228.248 302.943 226.955 301.858 225.334 301.078C223.719 300.3 221.378 299.63 217.93 299.63C213.692 299.63 211.079 300.638 209.389 301.706C207.627 302.82 206.196 304.429 205.025 306.505C201.997 311.876 197.81 317.728 192.353 322.37C186.841 327.057 179.438 330.98 170.43 330.98C161.422 330.98 154.018 327.057 148.507 322.37C143.05 317.728 138.863 311.876 135.834 306.505C134.663 304.429 133.232 302.82 131.471 301.706C129.78 300.638 127.168 299.63 122.93 299.63C119.482 299.63 117.14 300.3 115.525 301.078C113.905 301.858 112.612 302.943 111.521 304.288C107.503 309.243 102.235 315.741 96.002 320.903C89.6706 326.146 81.2098 330.98 70.6797 330.98C50.7423 330.98 34.5802 314.818 34.5801 294.88V170.43C34.5801 165.605 34.5779 162.871 34.6611 160.514C37.0788 92.0341 92.0337 37.0792 160.514 34.6615C162.871 34.5783 165.604 34.5805 170.43 34.5805Z" fill="{s}" stroke="{s}" stroke-width="24.7" stroke-linejoin="round"/>
    \\<ellipse cx="125.207" cy="136.438" rx="24.1793" ry="29.4048" fill="{s}"/>
    \\<ellipse cx="215.64" cy="136.438" rx="24.1793" ry="29.4048" fill="{s}"/>
    \\</svg>
;

const keyboard_svg =
    \\<svg viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg">
    \\<rect x="2.5" y="5.5" width="19" height="13" rx="2.5" stroke="currentColor" stroke-width="1.6"/>
    \\<path d="M6 9.5 L6.1 9.5 M9.5 9.5 L9.6 9.5 M13 9.5 L13.1 9.5 M16.5 9.5 L16.6 9.5 M6 12.5 L6.1 12.5 M9.5 12.5 L9.6 12.5 M13 12.5 L13.1 12.5 M16.5 12.5 L16.6 12.5 M8 15.5 L16 15.5" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>
    \\</svg>
;

fn channel(value: f32) u8 {
    return @intFromFloat(@round(@min(@max(value, @as(f32, 0)), @as(f32, 1)) * 255));
}

fn hex(c: *ui.Context, color: ui.Color) []const u8 {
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

fn renderLogo(c: *ui.Context) void {
    const foreground = hex(c, c.theme.text);
    const background = hex(c, c.theme.background);
    const source = c.print(logo_svg, .{
        background, foreground, foreground, background, background, background,
    });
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

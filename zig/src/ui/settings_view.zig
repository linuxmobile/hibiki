//! Settings screen with a two-column layout that follows the system theme.
const std = @import("std");
const ui = @import("nanoui").ui;
const config = @import("../domain/config.zig");
const settings_model = @import("settings_model.zig");

pub const Page = enum { keystrokes, bubbles };

const Palette = struct {
    background: ui.Color,
    sidebar: ui.Color,
    surface: ui.Color,
    hover: ui.Color,
    selected: ui.Color,
    field: ui.Color,
    border: ui.Color,
    text: ui.Color,
    muted: ui.Color,
    accent: ui.Color,
    track: ui.Color,
    clear: ui.Color,
};

fn colors(c: *ui.Context) Palette {
    const theme = c.theme;
    return .{
        .background = theme.background,
        .sidebar = theme.background,
        .surface = theme.surface,
        .hover = theme.surface_hover,
        .selected = theme.surface_hover,
        .field = theme.surface_hover,
        .border = theme.border,
        .text = theme.text,
        .muted = theme.muted,
        .accent = theme.accent,
        .track = theme.track,
        .clear = .{ .a = 0 },
    };
}

const fonts = [_][]const u8{
    "PragmaPro Mono Liga",
    "SF Compact Display",
    "SF Compact Rounded",
    "Inter",
    "Sans",
};

const packs = [_][]const u8{
    "Glorious panda",
    "HyperX Aqua",
    "NK Cream",
};

const positions = [_]config.Position{
    .top_left,    .top_center,    .top_right,
    .middle_left, .center,        .middle_right,
    .bottom_left, .bottom_center, .bottom_right,
};

pub fn applyTheme(c: *ui.Context, choice: []const u8) void {
    if (std.mem.eql(u8, choice, "light")) {
        c.theme_chosen = .light;
    } else if (std.mem.eql(u8, choice, "dark")) {
        c.theme_chosen = .dark_theme;
    } else {
        c.theme_chosen = null;
    }
}

pub const View = struct {
    page: Page = .keystrokes,
    close_requested: bool = false,
    font_search: ui.TextBuffer = .{},
    bubble_font_search: ui.TextBuffer = .{},
    sound_search: ui.TextBuffer = .{},

    pub fn deinit(self: *View) void {
        self.font_search.deinit();
        self.bubble_font_search.deinit();
        self.sound_search.deinit();
    }

    pub fn render(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig) void {
        ui.row(c, .{ .width = .fill, .height = .fill });
        defer ui.end(c);

        self.renderSidebar(c);
        ui.scroll(c, .{
            .width = .fill,
            .height = .fill,
            .background = colors(c).background,
            .padding = .{ .top = 24, .right = 28, .bottom = 28, .left = 28 },
            .gap = 12,
        });
        defer ui.end(c);

        switch (self.page) {
            .keystrokes => self.renderKeystrokes(c, allocator, value),
            .bubbles => self.renderBubbles(c, allocator, value),
        }
    }

    fn renderSidebar(self: *View, c: *ui.Context) void {
        ui.column(c, .{
            .width = .{ .px = 196 },
            .height = .fill,
            .background = colors(c).sidebar,
            .border = colors(c).border,
            .padding = .{ .top = 14, .left = 12, .right = 12, .bottom = 14 },
            .gap = 4,
        });
        defer ui.end(c);

        const entries = [_]struct { label: []const u8, page: Page }{
            .{ .label = "Keystrokes", .page = .keystrokes },
            .{ .label = "Bubbles", .page = .bubbles },
        };
        for (entries) |entry| {
            const active = self.page == entry.page;
            const it = ui.pressable(c, .{
                .width = .fill,
                .padding = .xy(10, 8),
                .radius = 8,
                .background = if (active) colors(c).selected else colors(c).clear,
            }, colors(c).hover);
            if (it.clicked) self.page = entry.page;
            ui.text(c, entry.label, .{ .size = 13, .color = colors(c).text });
            c.end();
        }

        ui.spacer(c);
        const done = ui.pressable(c, .{
            .width = .fill,
            .padding = .xy(10, 8),
            .radius = 8,
            .background = colors(c).field,
        }, colors(c).hover);
        if (done.clicked) self.close_requested = true;
        ui.text(c, "Done", .{ .size = 13, .color = colors(c).muted });
        c.end();
    }

    fn renderKeystrokes(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig) void {
        sectionTitle(c, "General");
        {
            beginCard(c);
            defer ui.end(c);
            ui.row(c, .{ .width = .fill, .gap = 40 });
            defer ui.end(c);
            {
                ui.column(c, .{ .width = .{ .px = 248 }, .gap = 18 });
                defer ui.end(c);
                fieldLabel(c, "THEME MODE");
                self.renderThemeMode(c, allocator, value);
                fieldLabel(c, "POSITION");
                renderPositionGrid(c, &value.position);
            }
            {
                ui.column(c, .{ .width = .fill, .gap = 14 });
                defer ui.end(c);
                fieldLabel(c, "TYPOGRAPHY");
                _ = ui.textField(c, &self.font_search, .{
                    .placeholder = "Search fonts...",
                    .width = .fill,
                    .size = 12,
                });
                self.renderFontList(c, allocator, value, &self.font_search);
                renderScaledValue(c, "SIZE", "{d:.1}x", .{value.font_size}, "x");
                var size: f32 = @floatCast(value.font_size);
                if (ui.slider(c, &size, .{ .min = 0.5, .max = 3.0, .width = .fill, .label = "SIZE" })) {
                    value.font_size = size;
                }
            }
        }

        sectionTitle(c, "Behavior");
        {
            beginCard(c);
            defer ui.end(c);
            ui.row(c, .{ .width = .fill, .gap = 40 });
            defer ui.end(c);
            {
                ui.column(c, .{ .width = .{ .px = 248 }, .gap = 18 });
                defer ui.end(c);
                renderScaledValue(c, "DISPLAY DURATION", "{d:.1}s", .{@as(f64, @floatFromInt(value.display_timeout_ms)) / 1000.0}, "s");
                var seconds: f32 = @as(f32, @floatFromInt(value.display_timeout_ms)) / 1000.0;
                if (ui.slider(c, &seconds, .{ .min = 0.1, .max = 10.0, .width = .fill, .label = "DISPLAY DURATION" })) {
                    value.display_timeout_ms = @intFromFloat(@as(f64, seconds) * 1000.0);
                }
                renderStepper(c, "Max Visible Keys", &value.max_keys, 1, 50);
                renderToggleRow(c, "Draggable Overlay", "Move visualizer with mouse", &value.keystroke_draggable);
            }
            {
                ui.column(c, .{ .width = .fill, .gap = 18 });
                defer ui.end(c);
                fieldLabel(c, "GLOBAL HOTKEYS");
                renderHotkeyRow(c, "Toggle Activation", hotkeyLabel(value.keystroke_hotkey));
                renderHotkeyRow(c, "Pause/Resume", hotkeyLabel(value.pause_hotkey));
            }
        }

        sectionTitle(c, "Key Switches");
        {
            beginCard(c);
            defer ui.end(c);
            ui.row(c, .{ .width = .fill, .gap = 40 });
            defer ui.end(c);
            {
                ui.column(c, .{ .width = .{ .px = 248 }, .gap = 16 });
                defer ui.end(c);
                renderSwitch(c, "Enable Sounds", &value.sound.enabled);
                fieldLabel(c, "SOUND PACK");
                _ = ui.textField(c, &self.sound_search, .{
                    .placeholder = "Find switch sound...",
                    .width = .fill,
                    .size = 12,
                });
                self.renderPackList(c, allocator, value, &self.sound_search);
            }
            {
                ui.column(c, .{ .width = .fill, .gap = 14 });
                defer ui.end(c);
                renderScaledValue(c, "VOLUME", "{d:.0}%", .{value.sound.volume * 100.0}, "%");
                var volume: f32 = value.sound.volume;
                if (ui.slider(c, &volume, .{ .width = .fill, .label = "VOLUME" })) value.sound.volume = volume;
            }
        }
    }

    fn renderBubbles(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig) void {
        sectionTitle(c, "General");
        {
            beginCard(c);
            defer ui.end(c);
            ui.row(c, .{ .width = .fill, .gap = 40 });
            defer ui.end(c);
            {
                ui.column(c, .{ .width = .{ .px = 248 }, .gap = 18 });
                defer ui.end(c);
                fieldLabel(c, "POSITION");
                renderPositionGrid(c, &value.bubble.position);
            }
            {
                ui.column(c, .{ .width = .fill, .gap = 14 });
                defer ui.end(c);
                fieldLabel(c, "TYPOGRAPHY");
                _ = ui.textField(c, &self.bubble_font_search, .{
                    .placeholder = "Search fonts...",
                    .width = .fill,
                    .size = 12,
                });
                self.renderBubbleFontList(c, allocator, value);
                var font_size: f32 = @floatCast(value.bubble.font_size);
                if (ui.slider(c, &font_size, .{ .min = 0.5, .max = 3.0, .width = .fill, .label = "SIZE" })) {
                    value.bubble.font_size = font_size;
                }
            }
        }

        sectionTitle(c, "Behavior");
        {
            beginCard(c);
            defer ui.end(c);
            ui.row(c, .{ .width = .fill, .gap = 40 });
            defer ui.end(c);
            {
                ui.column(c, .{ .width = .{ .px = 248 }, .gap = 18 });
                defer ui.end(c);
                renderScaledValue(c, "DISPLAY DURATION", "{d:.1}s", .{@as(f64, @floatFromInt(value.bubble.timeout_ms)) / 1000.0}, "s");
                var seconds: f32 = @as(f32, @floatFromInt(value.bubble.timeout_ms)) / 1000.0;
                if (ui.slider(c, &seconds, .{ .min = 0.1, .max = 30.0, .width = .fill, .label = "DISPLAY DURATION" })) {
                    value.bubble.timeout_ms = @intFromFloat(@as(f64, seconds) * 1000.0);
                }
                renderStepper(c, "Max Word Length", &value.max_word_length, 1, 200);
                renderToggleRow(c, "Unify Words", "Combine typed words into one bubble", &value.unify_words);
            }
            {
                ui.column(c, .{ .width = .fill, .gap = 18 });
                defer ui.end(c);
                fieldLabel(c, "GLOBAL HOTKEYS");
                renderHotkeyRow(c, "Toggle Focus", hotkeyLabel(value.toggle_focus_hotkey));
                renderHotkeyRow(c, "Switch Mode", hotkeyLabel(value.toggle_mode_hotkey));
            }
        }
    }

    fn renderThemeMode(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig) void {
        _ = self;
        var index = themeIndex(value.keystroke_theme);
        if (ui.segmented(c, &.{ "Light", "Dark", "System" }, &index)) {
            const choice: []const u8 = switch (index) {
                0 => "light",
                1 => "dark",
                else => "system",
            };
            settings_model.setText(.{
                .allocator = allocator,
                .destination = &value.keystroke_theme,
                .value = choice,
            }) catch {};
        }
    }

    fn renderFontList(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig, search: *ui.TextBuffer) void {
        _ = self;
        renderPicker(c, allocator, &fonts, &value.font_family, search, struct {
            fn choose(gpa: std.mem.Allocator, destination: *[]const u8, pick: []const u8) void {
                settings_model.setText(.{ .allocator = gpa, .destination = destination, .value = pick }) catch {};
            }
        }.choose);
    }

    fn renderBubbleFontList(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig) void {
        renderPicker(c, allocator, &fonts, &value.bubble.font_family, &self.bubble_font_search, struct {
            fn choose(gpa: std.mem.Allocator, destination: *[]const u8, pick: []const u8) void {
                settings_model.setText(.{ .allocator = gpa, .destination = destination, .value = pick }) catch {};
            }
        }.choose);
    }

    fn renderPackList(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig, search: *ui.TextBuffer) void {
        _ = self;
        renderPicker(c, allocator, &packs, &value.sound.sound_pack, search, struct {
            fn choose(gpa: std.mem.Allocator, destination: *[]const u8, pick: []const u8) void {
                settings_model.setText(.{ .allocator = gpa, .destination = destination, .value = pick }) catch {};
            }
        }.choose);
    }
};

fn sectionTitle(c: *ui.Context, title: []const u8) void {
    ui.text(c, title, .{ .size = 18, .weight = .semibold, .color = colors(c).text });
}

fn fieldLabel(c: *ui.Context, label: []const u8) void {
    ui.text(c, label, .{ .size = 10, .weight = .semibold, .color = colors(c).muted });
}

fn beginCard(c: *ui.Context) void {
    ui.card(c, .{
        .width = .fill,
        .padding = .all(16),
        .gap = 18,
        .background = colors(c).surface,
        .border = colors(c).border,
        .radius = 12,
        .shadow = null,
    });
}

fn renderScaledValue(c: *ui.Context, label: []const u8, comptime fmt: []const u8, args: anytype, suffix: []const u8) void {
    _ = suffix;
    ui.row(c, .{ .width = .fill, .justify = .space_between, .align_items = .center });
    defer ui.end(c);
    fieldLabel(c, label);
    ui.textf(c, .{ .size = 12, .color = colors(c).text }, fmt, args);
}

fn renderPositionGrid(c: *ui.Context, selected: *config.Position) void {
    for (0..3) |row| {
        ui.row(c, .{ .gap = 8 });
        defer ui.end(c);
        for (0..3) |column| {
            const index = row * 3 + column;
            const pos = positions[index];
            const active = selected.* == pos;
            const it = ui.pressable(c, .{
                .width = .{ .px = 48 },
                .height = .{ .px = 28 },
                .radius = 6,
                .background = if (active) colors(c).selected else colors(c).field,
                .border = if (active) colors(c).accent else colors(c).border,
            }, colors(c).hover);
            if (it.clicked) selected.* = pos;
            c.end();
        }
    }
}

fn renderStepper(c: *ui.Context, label: []const u8, value: *usize, min: usize, max: usize) void {
    ui.row(c, .{ .width = .fill, .justify = .space_between, .align_items = .center });
    defer ui.end(c);
    ui.text(c, label, .{ .size = 13, .color = colors(c).text });

    ui.row(c, .{ .gap = 1, .align_items = .center });
    defer ui.end(c);
    if (ui.button(c, "-", .{ .width = .{ .px = 34 }, .size = 13 }).clicked) {
        settings_model.setInt(.{ .value = value, .amount = value.* -| 1, .min = min, .max = max });
    }
    ui.column(c, .{
        .width = .{ .px = 38 },
        .height = .{ .px = 28 },
        .background = colors(c).field,
        .border = colors(c).border,
        .radius = 4,
        .align_items = .center,
        .justify = .center,
    });
    ui.textf(c, .{ .size = 13, .color = colors(c).text }, "{d}", .{value.*});
    c.end();
    if (ui.button(c, "+", .{ .width = .{ .px = 34 }, .size = 13 }).clicked) {
        settings_model.setInt(.{ .value = value, .amount = value.* + 1, .min = min, .max = max });
    }
}

fn renderToggleRow(c: *ui.Context, label: []const u8, subtitle: []const u8, value: *bool) void {
    ui.row(c, .{ .width = .fill, .gap = 12, .align_items = .center, .justify = .space_between });
    defer ui.end(c);
    ui.column(c, .{ .gap = 2 });
    defer ui.end(c);
    ui.text(c, label, .{ .size = 13, .color = colors(c).text });
    ui.text(c, subtitle, .{ .size = 11, .color = colors(c).muted });
    _ = ui.toggle(c, "", value);
}

fn renderSwitch(c: *ui.Context, label: []const u8, value: *bool) void {
    ui.row(c, .{ .width = .fill, .align_items = .center, .justify = .space_between });
    defer ui.end(c);
    ui.text(c, label, .{ .size = 13, .weight = .medium, .color = colors(c).text });
    _ = ui.toggle(c, "", value);
}

fn renderHotkeyRow(c: *ui.Context, label: []const u8, keys: []const u8) void {
    ui.row(c, .{
        .width = .fill,
        .padding = .xy(14, 12),
        .background = colors(c).field,
        .border = colors(c).border,
        .radius = 8,
        .align_items = .center,
        .justify = .space_between,
    });
    defer ui.end(c);
    ui.text(c, label, .{ .size = 13, .color = colors(c).text });
    ui.kbd(c, keys);
}

fn renderPicker(
    c: *ui.Context,
    allocator: std.mem.Allocator,
    items: []const []const u8,
    destination: *[]const u8,
    search: *ui.TextBuffer,
    choose: *const fn (std.mem.Allocator, *[]const u8, []const u8) void,
) void {
    ui.column(c, .{
        .width = .fill,
        .background = colors(c).field,
        .border = colors(c).border,
        .radius = 8,
        .padding = .all(4),
    });
    defer ui.end(c);

    var shown: usize = 0;
    for (items) |item| {
        if (!matches(item, search.text())) continue;
        if (shown >= 3) break;
        shown += 1;
        const active = std.mem.eql(u8, item, destination.*);
        const it = ui.pressable(c, .{
            .width = .fill,
            .padding = .xy(10, 8),
            .radius = 6,
            .background = if (active) colors(c).selected else colors(c).clear,
        }, colors(c).hover);
        if (it.clicked) choose(allocator, destination, item);
        ui.row(c, .{ .width = .fill, .justify = .space_between, .align_items = .center });
        ui.text(c, item, .{ .size = 12, .color = colors(c).text });
        if (active) ui.text(c, "✓", .{ .size = 12, .color = colors(c).text });
        ui.end(c);
        c.end();
    }
}

fn themeIndex(choice: []const u8) usize {
    if (std.mem.eql(u8, choice, "light")) return 0;
    if (std.mem.eql(u8, choice, "dark")) return 1;
    return 2;
}

fn hotkeyLabel(raw: []const u8) []const u8 {
    if (std.mem.indexOf(u8, raw, "Shift") != null and std.mem.indexOf(u8, raw, "k") != null) return "Shift + Ctrl + K";
    if (std.mem.indexOf(u8, raw, "p") != null) return "Ctrl + P";
    if (std.mem.indexOf(u8, raw, "less") != null) return "Shift + <";
    return raw;
}

fn matches(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (needle.len > haystack.len) return false;
    var offset: usize = 0;
    while (offset + needle.len <= haystack.len) : (offset += 1) {
        var found = true;
        for (needle, 0..) |byte, index| {
            if (std.ascii.toLower(haystack[offset + index]) != std.ascii.toLower(byte)) {
                found = false;
                break;
            }
        }
        if (found) return true;
    }
    return false;
}

test "theme mode maps to segmented indices" {
    try std.testing.expectEqual(@as(usize, 0), themeIndex("light"));
    try std.testing.expectEqual(@as(usize, 1), themeIndex("dark"));
    try std.testing.expectEqual(@as(usize, 2), themeIndex("system"));
}

test "picker search is case insensitive" {
    try std.testing.expect(matches("PragmaPro Mono Liga", "mono"));
    try std.testing.expect(matches("HyperX Aqua", "aqua"));
    try std.testing.expect(!matches("NK Cream", "panda"));
}

test "position grid is row major" {
    try std.testing.expectEqual(config.Position.top_left, positions[0]);
    try std.testing.expectEqual(config.Position.center, positions[4]);
    try std.testing.expectEqual(config.Position.bottom_right, positions[8]);
}

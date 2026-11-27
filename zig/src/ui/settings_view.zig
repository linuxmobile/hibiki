//! Settings screen with a two-column layout that follows the system theme.
const std = @import("std");
const ui = @import("nanoui").ui;
const config = @import("../domain/config.zig");
const audio = @import("../services/audio.zig");
const icons = @import("icons.zig");
const settings_model = @import("settings_model.zig");

pub const Page = enum { keystrokes, bubbles, sounds };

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
        .selected = theme.accent.alpha(0.22),
        .field = theme.surface_hover,
        .border = theme.border,
        .text = theme.text,
        .muted = theme.muted,
        .accent = theme.accent,
        .track = theme.track,
        .clear = .{ .a = 0 },
    };
}

const color_cycle = [_][]const u8{
    "#000000",
    "#ffffff",
    "#ff2d78",
    "#3584e4",
    "#111111",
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
    fonts: []const []const u8 = &.{},
    packs: audio.PackList = .{},
    packs_folder: ?[]const u8 = null,
    page: Page = .keystrokes,
    close_requested: bool = false,
    font_search: ui.TextBuffer = .{},
    bubble_font_search: ui.TextBuffer = .{},
    sound_search: ui.TextBuffer = .{},

    pub fn deinit(self: *View, allocator: std.mem.Allocator) void {
        self.font_search.deinit();
        self.bubble_font_search.deinit();
        self.sound_search.deinit();
        self.packs.deinit(allocator);
        if (self.packs_folder) |folder| allocator.free(folder);
    }

    pub fn refreshPacks(self: *View, allocator: std.mem.Allocator, io: std.Io, extra_dir: ?[]const u8) void {
        const same = if (self.packs_folder) |old|
            if (extra_dir) |new| std.mem.eql(u8, old, new) else false
        else
            extra_dir == null;
        if (same and self.packs.items.len > 0) return;
        if (self.packs_folder) |old| allocator.free(old);
        self.packs_folder = if (extra_dir) |new| allocator.dupe(u8, new) catch null else null;
        self.packs.deinit(allocator);
        self.packs = audio.listPacks(allocator, io, extra_dir) catch .{};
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
            .sounds => self.renderSounds(c, allocator, value),
        }
    }

    fn renderSidebar(self: *View, c: *ui.Context) void {
        ui.column(c, .{
            .width = .{ .px = 200 },
            .height = .fill,
            .background = colors(c).sidebar,
            .border = colors(c).border,
            .padding = .{ .top = 18, .right = 12, .bottom = 18, .left = 12 },
            .gap = 4,
        });
        defer ui.end(c);

        const entries = [_]struct { label: []const u8, page: Page }{
            .{ .label = "Keystrokes", .page = .keystrokes },
            .{ .label = "Bubbles", .page = .bubbles },
            .{ .label = "Sounds", .page = .sounds },
        };
        for (entries) |entry| {
            const active = self.page == entry.page;
            const it = ui.pressable(c, .{
                .width = .fill,
                .padding = .xy(10, 8),
                .radius = 8,
                .background = if (active) colors(c).selected else colors(c).clear,
                .border = if (active) colors(c).accent else colors(c).clear,
            }, colors(c).hover);
            if (it.clicked) self.page = entry.page;
            ui.text(c, entry.label, .{ .size = 13, .color = colors(c).text });
            c.end();
        }
    }

    fn renderKeystrokes(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig) void {
        sectionTitle(c, "General");
        {
            beginCard(c);
            defer ui.end(c);
            ui.row(c, .{ .width = .fill, .gap = 48 });
            defer ui.end(c);
            {
                ui.column(c, .{ .width = .{ .px = 250 }, .gap = 24 });
                defer ui.end(c);
                fieldLabel(c, "THEME MODE");
                self.renderThemeMode(c, allocator, value);
                renderPercentSlider(c, "OPACITY", &value.opacity);
                renderPixelSlider(c, "CORNER RADIUS", &value.corner_radius, 30.0);
                fieldLabel(c, "POSITION");
                renderPositionGrid(c, &value.position);
            }
            {
                ui.column(c, .{ .width = .fill, .gap = 24 });
                defer ui.end(c);
                fieldLabel(c, "TYPOGRAPHY");
                renderScaledValue(c, "ACTIVE FONT", "{s}", .{value.font_family});
                _ = ui.textField(c, &self.font_search, .{
                    .placeholder = "Search fonts...",
                    .width = .fill,
                    .size = 12,
                });
                self.renderFontList(c, allocator, value, &self.font_search);
                renderMultiplierSlider(c, "SIZE", &value.font_size, 0.5, 4.0);
                fieldLabel(c, "COLORS");
                renderColorRow(c, allocator, "Background", &value.background, colors(c).background);
                renderColorRow(c, allocator, "Text", &value.foreground, colors(c).text);
            }
        }

        sectionTitle(c, "Behavior");
        {
            beginCard(c);
            defer ui.end(c);
            ui.row(c, .{ .width = .fill, .gap = 48 });
            defer ui.end(c);
            {
                ui.column(c, .{ .width = .fill, .gap = 20 });
                defer ui.end(c);
                renderDurationSlider(c, "DISPLAY DURATION", &value.display_timeout_ms);
                renderToggleRow(c, "Draggable Overlay", "Move visualizer with mouse", &value.keystroke_draggable);
                renderToggleRow(c, "Separate Repeated Keys", "Show every repeat in its own bubble", &value.separate_duplicate_keys);
                renderToggleRow(c, "Combine Held Modifier", "Keep modifier attached to following keys", &value.combine_modifier_keys);
                renderToggleRow(c, "Unify Words", "Group typed characters into one bubble per word", &value.unify_words);
            }
            {
                ui.column(c, .{ .width = .fill, .gap = 20 });
                defer ui.end(c);
                fieldLabel(c, "GLOBAL HOTKEYS");
                renderHotkeyRow(c, "Activation Hotkey", value.keystroke_hotkey);
                renderHotkeyRow(c, "Pause Hotkey", value.pause_hotkey);
                renderHotkeyRow(c, "Toggle Mode", value.toggle_mode_hotkey);
            }
        }
    }

    fn renderBubbles(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig) void {
        sectionTitle(c, "General");
        {
            beginCard(c);
            defer ui.end(c);
            ui.row(c, .{ .width = .fill, .gap = 48 });
            defer ui.end(c);
            {
                ui.column(c, .{ .width = .{ .px = 250 }, .gap = 24 });
                defer ui.end(c);
                fieldLabel(c, "THEME MODE");
                self.renderThemeMode(c, allocator, value);
                renderPercentSlider(c, "OPACITY", &value.bubble.opacity);
                renderPixelSlider(c, "CORNER RADIUS", &value.bubble.corner_radius, 50.0);
                fieldLabel(c, "POSITION");
                renderPositionGrid(c, &value.bubble.position);
            }
            {
                ui.column(c, .{ .width = .fill, .gap = 24 });
                defer ui.end(c);
                fieldLabel(c, "TYPOGRAPHY");
                renderScaledValue(c, "ACTIVE FONT", "{s}", .{value.bubble.font_family});
                _ = ui.textField(c, &self.bubble_font_search, .{
                    .placeholder = "Search fonts...",
                    .width = .fill,
                    .size = 12,
                });
                self.renderBubbleFontList(c, allocator, value, &self.bubble_font_search);
                renderMultiplierSlider(c, "SIZE", &value.bubble.font_size, 0.5, 3.0);
                fieldLabel(c, "COLORS");
                renderColorRow(c, allocator, "Background", &value.bubble.background, ui.Color.hex(0x111111));
                renderColorRow(c, allocator, "Text", &value.bubble.foreground, ui.Color.white);
            }
        }

        sectionTitle(c, "Behavior");
        {
            beginCard(c);
            defer ui.end(c);
            ui.row(c, .{ .width = .fill, .gap = 48 });
            defer ui.end(c);
            {
                ui.column(c, .{ .width = .fill, .gap = 20 });
                defer ui.end(c);
                renderDurationSlider(c, "DISPLAY DURATION", &value.bubble.timeout_ms);
                renderToggleRow(c, "Draggable Overlay", "Move visualizer with mouse", &value.bubble.draggable);
            }
            {
                ui.column(c, .{ .width = .fill, .gap = 20 });
                defer ui.end(c);
                fieldLabel(c, "GLOBAL HOTKEYS");
                renderHotkeyRow(c, "Activation Hotkey", value.bubble.hotkey);
                renderHotkeyRow(c, "Focus Hotkey", value.toggle_focus_hotkey);
            }
        }
    }

    fn renderSounds(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig) void {
        sectionTitle(c, "Sounds");
        {
            beginCard(c);
            defer ui.end(c);
            renderToggleRow(c, "Enable Sounds", "Play sounds for every key press.", &value.sound.enabled);
            renderToggleRow(c, "Show Visualizer", "Draw keystrokes or bubbles on screen. Turn off to only hear sounds.", &value.show_visual);
        }
        {
            beginCard(c);
            defer ui.end(c);
            fieldLabel(c, "SOUND PACK");
            ui.row(c, .{ .width = .fill, .gap = 32 });
            defer ui.end(c);
            {
                ui.column(c, .{ .width = .{ .px = 320 }, .gap = 12 });
                defer ui.end(c);
                renderFolderRow(c, allocator, &value.sound.folder);
                _ = ui.textField(c, &self.sound_search, .{
                    .placeholder = "Find sound...",
                    .width = .fill,
                    .size = 12,
                });
                self.renderPackList(c, allocator, value, &self.sound_search);
            }
            {
                ui.column(c, .{ .width = .fill, .gap = 20 });
                defer ui.end(c);
                renderVolumeSlider(c, "VOLUME", &value.sound.volume);
            }
        }
    }

    fn renderThemeMode(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig) void {
        _ = self;
        var selected = themeIndex(value.keystroke_theme);
        const labels = [_][]const u8{ "Light", "Dark", "System" };
        const choices = [_][]const u8{ "light", "dark", "system" };
        if (ui.segmented(c, &labels, &selected)) {
            const choice = choices[selected];
            settings_model.setText(.{
                .allocator = allocator,
                .destination = &value.keystroke_theme,
                .value = choice,
            }) catch return;
            applyTheme(c, choice);
        }
    }

    fn renderFontList(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig, search: *ui.TextBuffer) void {
        renderPicker(c, allocator, self.fonts, self.fonts, &value.font_family, search, null, 156);
    }

    fn renderBubbleFontList(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig, search: *ui.TextBuffer) void {
        renderPicker(c, allocator, self.fonts, self.fonts, &value.bubble.font_family, search, null, 156);
    }

    fn renderPackList(self: *View, c: *ui.Context, allocator: std.mem.Allocator, value: *config.KeystrokeConfig, search: *ui.TextBuffer) void {
        const count = self.packs.items.len;
        const labels = c.alloc().alloc([]const u8, count) catch return;
        const ids = c.alloc().alloc([]const u8, count) catch return;
        for (self.packs.items, 0..) |pack, index| {
            labels[index] = pack.label;
            ids[index] = pack.id;
        }
        renderPicker(c, allocator, labels, ids, &value.sound.sound_pack, search, null, 240);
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

fn renderScaledValue(c: *ui.Context, label: []const u8, comptime fmt: []const u8, args: anytype) void {
    ui.row(c, .{ .width = .fill, .justify = .space_between, .align_items = .center });
    defer ui.end(c);
    fieldLabel(c, label);
    ui.text(c, c.print(fmt, args), .{ .size = 12, .color = colors(c).text });
}

fn renderPercentSlider(c: *ui.Context, label: []const u8, value: *f64) void {
    renderScaledValue(c, label, "{d:.0}%", .{value.* * 100.0});
    var proxy: f32 = @floatCast(value.*);
    if (ui.slider(c, &proxy, .{ .width = .fill, .min = 0, .max = 1, .label = label })) {
        value.* = @floatCast(proxy);
    }
}

fn renderPixelSlider(c: *ui.Context, label: []const u8, value: *f64, pixels_per_unit: f64) void {
    renderScaledValue(c, label, "{d:.0}px", .{value.* * pixels_per_unit});
    var proxy: f32 = @floatCast(value.*);
    if (ui.slider(c, &proxy, .{ .width = .fill, .min = 0, .max = 1, .label = label })) {
        value.* = @floatCast(proxy);
    }
}

fn renderMultiplierSlider(c: *ui.Context, label: []const u8, value: *f64, min: f32, max: f32) void {
    renderScaledValue(c, label, "{d:.1}x", .{value.*});
    var proxy: f32 = @floatCast(value.*);
    if (ui.slider(c, &proxy, .{ .width = .fill, .min = min, .max = max, .label = label })) {
        value.* = @floatCast(proxy);
    }
}

fn renderDurationSlider(c: *ui.Context, label: []const u8, value: *u64) void {
    const seconds = @as(f64, @floatFromInt(value.*)) / 1000.0;
    renderScaledValue(c, label, "{d:.1}s", .{seconds});
    var proxy: f32 = @floatCast(seconds);
    if (ui.slider(c, &proxy, .{ .width = .fill, .min = 0.5, .max = 10, .label = label })) {
        const stepped = std.math.round(proxy * 2.0) / 2.0;
        value.* = @intFromFloat(stepped * 1000.0);
    }
}

fn renderVolumeSlider(c: *ui.Context, label: []const u8, value: *f32) void {
    ui.row(c, .{ .width = .fill, .gap = 10, .align_items = .center });
    defer ui.end(c);
    ui.text(c, "<", .{ .size = 16, .color = colors(c).muted });
    ui.column(c, .{ .width = .fill, .gap = 10 });
    defer ui.end(c);
    renderScaledValue(c, label, "{d:.0}%", .{value.* * 100.0});
    _ = ui.slider(c, value, .{ .width = .fill, .min = 0, .max = 1, .label = label });
    ui.text(c, ">", .{ .size = 16, .color = colors(c).muted });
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
            if (it.clicked) {
                selected.* = pos;
                c.changed = true;
            }
            c.end();
        }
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

fn renderHotkeyRow(c: *ui.Context, label: []const u8, raw: []const u8) void {
    var buffer: [64]u8 = undefined;
    const keys = formatHotkey(buffer[0..], raw);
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
    labels: []const []const u8,
    values: []const []const u8,
    destination: *[]const u8,
    search: *ui.TextBuffer,
    max_shown: ?usize,
    scroll_height: f32,
) void {
    std.debug.assert(labels.len == values.len);
    ui.column(c, .{
        .width = .fill,
        .background = colors(c).field,
        .border = colors(c).border,
        .radius = 8,
        .padding = .all(4),
    });
    defer ui.end(c);

    ui.scroll(c, .{
        .width = .fill,
        .height = .{ .px = scroll_height },
        .gap = 4,
    });
    defer ui.end(c);

    var shown: usize = 0;
    for (labels, values) |label, value| {
        if (!matches(label, search.text())) continue;
        if (max_shown) |limit| {
            if (shown >= limit) break;
        }
        shown += 1;
        const active = std.mem.eql(u8, value, destination.*);
        const it = ui.pressable(c, .{
            .width = .fill,
            .padding = .xy(10, 8),
            .radius = 6,
            .background = if (active) colors(c).selected else colors(c).clear,
        }, colors(c).hover);
        if (it.clicked) {
            chooseText(allocator, destination, value);
            c.changed = true;
        }
        ui.row(c, .{ .width = .fill, .justify = .space_between, .align_items = .center });
        ui.text(c, label, .{ .size = 12, .color = if (active) colors(c).accent else colors(c).text });
        if (active) ui.text(c, "✓", .{ .size = 12, .weight = .bold, .color = colors(c).accent });
        ui.end(c);
        c.end();
    }
}

fn chooseText(allocator: std.mem.Allocator, destination: *[]const u8, pick: []const u8) void {
    settings_model.setText(.{ .allocator = allocator, .destination = destination, .value = pick }) catch {};
}

fn colorToUi(value: ?[]const u8, fallback: ui.Color) ui.Color {
    const text = value orelse return fallback;
    const rgb = icons.parseHexColor(text) orelse return fallback;
    return .{
        .r = @as(f32, @floatFromInt(rgb[0])) / 255.0,
        .g = @as(f32, @floatFromInt(rgb[1])) / 255.0,
        .b = @as(f32, @floatFromInt(rgb[2])) / 255.0,
        .a = 1,
    };
}

fn nextColor(current: ?[]const u8) ?[]const u8 {
    const selected = current orelse return color_cycle[0];
    for (color_cycle, 0..) |color, index| {
        if (std.mem.eql(u8, color, selected)) {
            if (index + 1 < color_cycle.len) return color_cycle[index + 1];
            return null;
        }
    }
    return color_cycle[0];
}

fn clearOptionalString(allocator: std.mem.Allocator, destination: *?[]const u8) void {
    if (destination.*) |old| allocator.free(old);
    destination.* = null;
}

fn renderColorRow(c: *ui.Context, allocator: std.mem.Allocator, label: []const u8, destination: *?[]const u8, fallback: ui.Color) void {
    ui.row(c, .{ .width = .fill, .gap = 12, .align_items = .center, .justify = .space_between });
    defer ui.end(c);
    ui.text(c, label, .{ .size = 13, .color = colors(c).text });
    ui.row(c, .{ .gap = 8, .align_items = .center });
    defer ui.end(c);
    ui.text(c, if (destination.*) |color| color else "Auto", .{ .size = 11, .color = colors(c).muted });
    const swatch = ui.pressable(c, .{
        .width = .{ .px = 56 },
        .height = .{ .px = 24 },
        .radius = 6,
        .background = colorToUi(destination.*, fallback),
        .border = colors(c).border,
    }, colors(c).hover);
    if (swatch.clicked) {
        if (nextColor(destination.*)) |color| {
            config.replaceOptionalString(allocator, destination, color) catch {};
        } else {
            clearOptionalString(allocator, destination);
        }
        c.changed = true;
    }
    c.end();
    const reset = ui.button(c, "×", .{ .width = .{ .px = 28 }, .size = 13 });
    if (reset.clicked) {
        clearOptionalString(allocator, destination);
        c.changed = true;
    }
}

fn renderFolderRow(c: *ui.Context, allocator: std.mem.Allocator, destination: *?[]const u8) void {
    ui.row(c, .{ .width = .fill, .gap = 8, .align_items = .center });
    defer ui.end(c);
    const label = destination.* orelse "No extra folder";
    ui.text(c, label, .{ .size = 12, .color = colors(c).muted });
    if (ui.button(c, "Choose folder...", .{ .size = 12 }).clicked) {
        const home = std.c.getenv("HOME") orelse return;
        const path = std.fs.path.join(allocator, &.{ std.mem.span(home), ".local/share/hibiki/sounds" }) catch return;
        defer allocator.free(path);
        config.replaceOptionalString(allocator, destination, path) catch {};
        c.changed = true;
    }
    _ = ui.button(c, "?", .{ .width = .{ .px = 32 }, .size = 12 });
}

fn appendHotkeyPart(buffer: []u8, used: *usize, part: []const u8) void {
    if (used.* >= buffer.len) return;
    if (used.* > 0) {
        const tail = buffer[used.*..];
        if (tail.len < 3) return;
        @memcpy(tail[0..3], " + ");
        used.* += 3;
    }
    const available = buffer.len - used.*;
    const count = @min(available, part.len);
    @memcpy(buffer[used.*..][0..count], part[0..count]);
    used.* += count;
}

fn modifierLabel(token: []const u8) []const u8 {
    if (std.mem.eql(u8, token, "Control") or std.mem.eql(u8, token, "Primary")) return "Ctrl";
    if (std.mem.eql(u8, token, "Shift")) return "Shift";
    if (std.mem.eql(u8, token, "Alt")) return "Alt";
    if (std.mem.eql(u8, token, "Super")) return "Super";
    return token;
}

fn keyLabel(buffer: *[16]u8, raw: []const u8) []const u8 {
    if (raw.len == 1 and std.ascii.isAlphabetic(raw[0])) {
        buffer[0] = std.ascii.toUpper(raw[0]);
        return buffer[0..1];
    }
    if (raw.len > buffer.len) return raw;
    @memcpy(buffer[0..raw.len], raw);
    return buffer[0..raw.len];
}

fn formatHotkey(buffer: []u8, raw: []const u8) []const u8 {
    if (raw.len == 0) return "None";
    var used: usize = 0;
    var index: usize = 0;
    while (index < raw.len and used < buffer.len) {
        if (raw[index] == '<') {
            const end = std.mem.indexOfScalarPos(u8, raw, index, '>') orelse break;
            appendHotkeyPart(buffer, &used, modifierLabel(raw[index + 1 .. end]));
            index = end + 1;
            continue;
        }
        const start = index;
        while (index < raw.len and raw[index] != '<') : (index += 1) {}
        var key_buffer: [16]u8 = undefined;
        appendHotkeyPart(buffer, &used, keyLabel(&key_buffer, raw[start..index]));
    }
    if (used == 0) return raw;
    return buffer[0..used];
}

fn themeIndex(choice: []const u8) usize {
    if (std.mem.eql(u8, choice, "light")) return 0;
    if (std.mem.eql(u8, choice, "dark")) return 1;
    return 2;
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
    try std.testing.expect(matches("Adwaita Mono", "mono"));
    try std.testing.expect(matches("CherryMX Blue - ABS keycaps", "aqua") == false);
    try std.testing.expect(matches("CherryMX Blue - ABS keycaps", "abs"));
}

test "position grid is row major" {
    try std.testing.expectEqual(config.Position.top_left, positions[0]);
    try std.testing.expectEqual(config.Position.center, positions[4]);
    try std.testing.expectEqual(config.Position.bottom_right, positions[8]);
}

test "hotkey labels match Rust shortcuts" {
    var buffer: [64]u8 = undefined;
    try std.testing.expectEqualStrings("Ctrl + B", formatHotkey(buffer[0..], "<Control>b"));
    try std.testing.expectEqualStrings("Shift + Ctrl + B", formatHotkey(buffer[0..], "<Shift><Control>b"));
    try std.testing.expectEqualStrings("Shift + Ctrl + T", formatHotkey(buffer[0..], "<Shift><Control>t"));
}

test "built-in sound packs are discoverable" {
    try std.testing.expect(audio.builtin_packs.len >= 5);
    try std.testing.expectEqualStrings("cherrymx-blue-abs", audio.builtin_packs[0].id);
}

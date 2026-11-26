//! Keystroke configuration types, Rust-matching defaults and validation.
const std = @import("std");

pub const default_display_timeout_ms: u64 = 2000;
pub const default_bubble_timeout_ms: u64 = 10000;
pub const default_sound_pack = "cherrymx-blue-abs";

pub const DisplayMode = enum {
    keystroke,
    bubble,
};

pub const Position = enum {
    top_left,
    top_center,
    top_right,
    middle_left,
    center,
    middle_right,
    bottom_left,
    bottom_center,
    bottom_right,
};

pub const GlobalShortcutsBackend = enum {
    auto,
    portal,
    evdev,
};

pub const SuperKeyIconMode = enum {
    hibiki,
    symbolic,
    icon,
    image,
};

pub fn replaceString(
    allocator: std.mem.Allocator,
    destination: *[]const u8,
    value: []const u8,
) !void {
    const copy = try allocator.dupe(u8, value);
    allocator.free(destination.*);
    destination.* = copy;
}

pub fn replaceOptionalString(
    allocator: std.mem.Allocator,
    destination: *?[]const u8,
    value: []const u8,
) !void {
    const copy = try allocator.dupe(u8, value);
    if (destination.*) |old| allocator.free(old);
    destination.* = copy;
}

fn clearEmpty(allocator: std.mem.Allocator, destination: *?[]const u8) void {
    if (destination.*) |value| {
        if (value.len == 0) {
            allocator.free(value);
            destination.* = null;
        }
    }
}

pub const SuperKeyIconConfig = struct {
    mode: SuperKeyIconMode = .hibiki,
    icon_name: ?[]const u8 = null,
    image_path: ?[]const u8 = null,

    pub fn deinit(self: *SuperKeyIconConfig, allocator: std.mem.Allocator) void {
        if (self.icon_name) |name| allocator.free(name);
        if (self.image_path) |path| allocator.free(path);
    }

    pub fn validate(self: *SuperKeyIconConfig, allocator: std.mem.Allocator) void {
        clearEmpty(allocator, &self.icon_name);
        clearEmpty(allocator, &self.image_path);
    }
};

pub const SoundConfig = struct {
    enabled: bool = false,
    volume: f32 = 1.0,
    sound_pack: []const u8,
    folder: ?[]const u8 = null,

    pub fn init(allocator: std.mem.Allocator) !SoundConfig {
        return .{ .sound_pack = try allocator.dupe(u8, default_sound_pack) };
    }

    pub fn deinit(self: *SoundConfig, allocator: std.mem.Allocator) void {
        allocator.free(self.sound_pack);
        if (self.folder) |folder| allocator.free(folder);
    }

    pub fn validate(self: *SoundConfig, allocator: std.mem.Allocator) void {
        self.volume = std.math.clamp(self.volume, 0.0, 1.0);
        clearEmpty(allocator, &self.folder);
    }
};

pub const BubbleConfig = struct {
    font_family: []const u8,
    font_size: f64,
    color: []const u8,
    background: ?[]const u8 = null,
    foreground: ?[]const u8 = null,
    position: Position,
    draggable: bool,
    hotkey: []const u8,
    timeout_ms: u64,
    opacity: f64,
    corner_radius: f64,

    pub fn init(allocator: std.mem.Allocator) !BubbleConfig {
        return .{
            .font_family = try allocator.dupe(u8, "Sans"),
            .font_size = 1.0,
            .color = try allocator.dupe(u8, "#3584e4"),
            .position = .top_right,
            .draggable = false,
            .hotkey = try allocator.dupe(u8, "<Shift><Control>b"),
            .timeout_ms = default_bubble_timeout_ms,
            .opacity = 1.0,
            .corner_radius = 0.36,
        };
    }

    pub fn deinit(self: *BubbleConfig, allocator: std.mem.Allocator) void {
        allocator.free(self.font_family);
        allocator.free(self.color);
        allocator.free(self.hotkey);
        if (self.background) |value| allocator.free(value);
        if (self.foreground) |value| allocator.free(value);
    }

    pub fn validate(self: *BubbleConfig, allocator: std.mem.Allocator) void {
        self.font_size = std.math.clamp(self.font_size, 1.0, 10.0);
        self.timeout_ms = std.math.clamp(self.timeout_ms, 100, 30000);
        self.opacity = std.math.clamp(self.opacity, 0.0, 1.0);
        self.corner_radius = std.math.clamp(self.corner_radius, 0.0, 1.0);
        clearEmpty(allocator, &self.background);
        clearEmpty(allocator, &self.foreground);
    }
};

pub const KeystrokeConfig = struct {
    display_mode: DisplayMode = .keystroke,
    position: Position = .bottom_center,
    display_timeout_ms: u64 = default_display_timeout_ms,
    max_keys: usize = 5,
    margin: i32 = 20,
    show_modifiers: bool = true,
    separate_duplicate_keys: bool = true,
    combine_modifier_keys: bool = false,
    max_combo_keys: usize = 4,
    unify_words: bool = false,
    max_word_length: usize = 20,
    backspace_edits_word: bool = false,
    all_keyboards: bool = true,
    font_scale: f64 = 1.0,
    opacity: f64 = 1.0,
    font_family: []const u8,
    font_size: f64 = 1.2,
    keystroke_theme: []const u8,
    background: ?[]const u8 = null,
    foreground: ?[]const u8 = null,
    keystroke_draggable: bool = false,
    keystroke_hotkey: []const u8,
    pause_hotkey: []const u8,
    toggle_focus_hotkey: []const u8,
    toggle_mode_hotkey: []const u8,
    global_shortcuts: GlobalShortcutsBackend = .auto,
    auto_detect_layout: bool = true,
    keyboard_layout: ?[]const u8 = null,
    super_key_icon: SuperKeyIconConfig = .{},
    bubble: BubbleConfig,
    sound: SoundConfig,
    show_visual: bool = true,
    corner_radius: f64 = 1.0,

    pub fn init(allocator: std.mem.Allocator) !KeystrokeConfig {
        return .{
            .font_family = try allocator.dupe(u8, "Sans"),
            .keystroke_theme = try allocator.dupe(u8, "system"),
            .keystroke_hotkey = try allocator.dupe(u8, "<Shift><Control>k"),
            .pause_hotkey = try allocator.dupe(u8, "<Control>p"),
            .toggle_focus_hotkey = try allocator.dupe(u8, "<Control>b"),
            .toggle_mode_hotkey = try allocator.dupe(u8, "<Shift><Control>t"),
            .bubble = try BubbleConfig.init(allocator),
            .sound = try SoundConfig.init(allocator),
        };
    }

    pub fn deinit(self: *KeystrokeConfig, allocator: std.mem.Allocator) void {
        allocator.free(self.font_family);
        allocator.free(self.keystroke_theme);
        allocator.free(self.keystroke_hotkey);
        allocator.free(self.pause_hotkey);
        allocator.free(self.toggle_focus_hotkey);
        allocator.free(self.toggle_mode_hotkey);
        if (self.background) |value| allocator.free(value);
        if (self.foreground) |value| allocator.free(value);
        if (self.keyboard_layout) |value| allocator.free(value);
        self.super_key_icon.deinit(allocator);
        self.bubble.deinit(allocator);
        self.sound.deinit(allocator);
    }

    pub fn validate(self: *KeystrokeConfig, allocator: std.mem.Allocator) void {
        self.display_timeout_ms = std.math.clamp(self.display_timeout_ms, 100, 30000);
        self.max_keys = std.math.clamp(self.max_keys, 1, 50);
        self.max_combo_keys = std.math.clamp(self.max_combo_keys, 2, 12);
        self.max_word_length = std.math.clamp(self.max_word_length, 1, 50);
        self.font_scale = std.math.clamp(self.font_scale, 1.0, 10.0);
        self.opacity = std.math.clamp(self.opacity, 0.0, 1.0);
        self.font_size = std.math.clamp(self.font_size, 1.0, 10.0);
        self.margin = std.math.clamp(self.margin, -100, 1000);
        self.corner_radius = std.math.clamp(self.corner_radius, 0.0, 1.0);
        clearEmpty(allocator, &self.background);
        clearEmpty(allocator, &self.foreground);
        clearEmpty(allocator, &self.keyboard_layout);
        self.super_key_icon.validate(allocator);
        self.bubble.validate(allocator);
        self.sound.validate(allocator);
    }
};

test "sound validation clamps volume and clears empty folders" {
    var sound = try SoundConfig.init(std.testing.allocator);
    defer sound.deinit(std.testing.allocator);

    sound.volume = 1.5;
    sound.validate(std.testing.allocator);
    try std.testing.expectEqual(@as(f32, 1.0), sound.volume);

    sound.volume = -0.5;
    sound.validate(std.testing.allocator);
    try std.testing.expectEqual(@as(f32, 0.0), sound.volume);

    try replaceOptionalString(std.testing.allocator, &sound.folder, "");
    sound.validate(std.testing.allocator);
    try std.testing.expect(sound.folder == null);
}

test "bubble validation clamps numeric fields" {
    var bubble = try BubbleConfig.init(std.testing.allocator);
    defer bubble.deinit(std.testing.allocator);

    bubble.font_size = 0.0;
    bubble.timeout_ms = 50;
    bubble.opacity = 1.5;
    bubble.corner_radius = 1.5;
    bubble.validate(std.testing.allocator);

    try std.testing.expectEqual(@as(f64, 1.0), bubble.font_size);
    try std.testing.expectEqual(@as(u64, 100), bubble.timeout_ms);
    try std.testing.expectEqual(@as(f64, 1.0), bubble.opacity);
    try std.testing.expectEqual(@as(f64, 1.0), bubble.corner_radius);
}

test "defaults match the Rust port" {
    var config = try KeystrokeConfig.init(std.testing.allocator);
    defer config.deinit(std.testing.allocator);

    try std.testing.expect(!config.sound.enabled);
    try std.testing.expectEqualStrings(default_sound_pack, config.sound.sound_pack);
    try std.testing.expect(config.show_visual);
    try std.testing.expect(config.background == null);
    try std.testing.expect(config.foreground == null);
    try std.testing.expectEqual(SuperKeyIconMode.hibiki, config.super_key_icon.mode);
    try std.testing.expectEqualStrings("<Shift><Control>t", config.toggle_mode_hotkey);
    try std.testing.expectEqual(GlobalShortcutsBackend.auto, config.global_shortcuts);
}

test "keystroke validation clamps every bounded field" {
    var config = try KeystrokeConfig.init(std.testing.allocator);
    defer config.deinit(std.testing.allocator);

    config.display_timeout_ms = 50;
    config.max_keys = 100;
    config.font_scale = 20.0;
    config.opacity = -0.5;
    config.font_size = 15.0;
    config.margin = 1500;
    config.corner_radius = -1.0;
    config.validate(std.testing.allocator);

    try std.testing.expectEqual(@as(u64, 100), config.display_timeout_ms);
    try std.testing.expectEqual(@as(usize, 50), config.max_keys);
    try std.testing.expectEqual(@as(f64, 10.0), config.font_scale);
    try std.testing.expectEqual(@as(f64, 0.0), config.opacity);
    try std.testing.expectEqual(@as(f64, 10.0), config.font_size);
    try std.testing.expectEqual(@as(i32, 1000), config.margin);
    try std.testing.expectEqual(@as(f64, 0.0), config.corner_radius);
}

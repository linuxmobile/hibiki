//! Launcher contents, hotkey labels and overlay drag state.
const std = @import("std");
const config = @import("../domain/config.zig");
const keymap = @import("../input/keymap.zig");
const hotkey = @import("../services/hotkey.zig");

pub const default_margin_x: i32 = 20;
pub const default_margin_y: i32 = 20;

pub const DragState = struct {
    start_x: i32 = default_margin_x,
    start_y: i32 = default_margin_y,
    dragging: bool = false,

    pub fn begin(self: *DragState, x: i32, y: i32) void {
        self.start_x = x;
        self.start_y = y;
        self.dragging = true;
    }

    pub fn update(self: *const DragState, offset_x: i32, offset_y: i32) Margin {
        if (!self.dragging) return .{ .x = self.start_x, .y = self.start_y };
        return .{
            .x = @max(self.start_x + offset_x, 0),
            .y = @max(self.start_y + offset_y, 0),
        };
    }

    pub fn end(self: *DragState, offset_x: i32, offset_y: i32) Margin {
        const result = self.update(offset_x, offset_y);
        self.dragging = false;
        self.start_x = result.x;
        self.start_y = result.y;
        return result;
    }
};

pub const Margin = struct {
    x: i32,
    y: i32,
};

pub const LauncherAction = enum { keystroke_mode, bubble_mode, settings };

pub const Card = struct {
    title: []const u8,
    description: []const u8,
    icon_name: []const u8,
    action: LauncherAction,
};

pub fn cards() [3]Card {
    return .{
        .{
            .title = "Keystrokes",
            .description = "Visualize shortcuts on screen.",
            .icon_name = "input-keyboard-symbolic",
            .action = .keystroke_mode,
        },
        .{
            .title = "Bubble Text",
            .description = "Display context as floating bubbles.",
            .icon_name = "chat-symbolic",
            .action = .bubble_mode,
        },
        .{
            .title = "Preferences",
            .description = "Tune visuals, audio and shortcuts",
            .icon_name = "emblem-system-symbolic",
            .action = .settings,
        },
    };
}

pub const Binding = struct {
    accelerator: []const u8,
    description: []const u8,
};

pub fn bindings(value: *const config.KeystrokeConfig) [6]Binding {
    return .{
        .{ .accelerator = value.toggle_mode_hotkey, .description = "Toggle keystroke / bubble" },
        .{ .accelerator = value.toggle_focus_hotkey, .description = "Toggle focus (Bubble)" },
        .{ .accelerator = "Escape", .description = "Lose focus (Bubble)" },
        .{ .accelerator = value.keystroke_hotkey, .description = "Switch to Keystroke" },
        .{ .accelerator = value.bubble.hotkey, .description = "Switch to Bubble" },
        .{ .accelerator = value.pause_hotkey, .description = "Pause / resume capture" },
    };
}

fn plainKeyName(code: u16) ?[]const u8 {
    return switch (code) {
        keymap.key_esc => "Escape",
        keymap.key_tab => "Tab",
        keymap.key_backspace => "Backspace",
        keymap.key_enter, keymap.key_kpenter => "Enter",
        keymap.key_space => "Space",
        keymap.key_up => "Up",
        keymap.key_down => "Down",
        keymap.key_left => "Left",
        keymap.key_right => "Right",
        keymap.key_home => "Home",
        keymap.key_end => "End",
        keymap.key_pageup => "Page Up",
        keymap.key_pagedown => "Page Down",
        keymap.key_insert => "Insert",
        keymap.key_delete => "Delete",
        else => null,
    };
}

pub fn formatHotkey(
    allocator: std.mem.Allocator,
    accelerator: []const u8,
) ![]u8 {
    if (accelerator.len == 0) return allocator.dupe(u8, "None");

    const combo = hotkey.parseAccelerator(accelerator);
    if (combo.key == null) return allocator.dupe(u8, accelerator);

    var output: std.Io.Writer.Allocating = .init(allocator);
    errdefer output.deinit();
    const writer = &output.writer;
    var first = true;
    const labels = [_]struct { active: bool, label: []const u8 }{
        .{ .active = combo.shift, .label = "Shift" },
        .{ .active = combo.ctrl, .label = "Ctrl" },
        .{ .active = combo.alt, .label = "Alt" },
        .{ .active = combo.meta, .label = "Super" },
    };
    for (labels) |entry| {
        if (!entry.active) continue;
        if (!first) try writer.writeAll(" + ");
        try writer.writeAll(entry.label);
        first = false;
    }
    if (!first) try writer.writeAll(" + ");

    if (plainKeyName(combo.key.?)) |plain| {
        try writer.writeAll(plain);
    } else {
        const name = try keymap.keyToDisplayName(allocator, combo.key.?);
        defer allocator.free(name);
        try writer.writeAll(name);
    }
    return try output.toOwnedSlice();
}

test "drag state clamps margins at the origin" {
    var drag = DragState{};
    drag.begin(20, 20);
    const moved = drag.update(30, -50);
    try std.testing.expectEqual(@as(i32, 50), moved.x);
    try std.testing.expectEqual(@as(i32, 0), moved.y);

    const settled = drag.end(40, -60);
    try std.testing.expectEqual(@as(i32, 60), settled.x);
    try std.testing.expect(!drag.dragging);
    try std.testing.expectEqual(@as(i32, 60), drag.update(0, 0).x);
}

test "launcher cards and bindings mirror the Rust launcher" {
    const available = cards();
    try std.testing.expectEqualStrings("Keystrokes", available[0].title);
    try std.testing.expectEqualStrings("Bubble Text", available[1].title);
    try std.testing.expectEqual(LauncherAction.settings, available[2].action);
    try std.testing.expectEqualStrings("emblem-system-symbolic", available[2].icon_name);

    var settings = try config.KeystrokeConfig.init(std.testing.allocator);
    defer settings.deinit(std.testing.allocator);
    const shown = bindings(&settings);
    try std.testing.expectEqualStrings("Toggle keystroke / bubble", shown[0].description);
    try std.testing.expectEqualStrings("Escape", shown[2].accelerator);
}

test "format accelerators for launcher chips" {
    const none = try formatHotkey(std.testing.allocator, "");
    defer std.testing.allocator.free(none);
    try std.testing.expectEqualStrings("None", none);

    const label = try formatHotkey(std.testing.allocator, "<Shift><Control>b");
    defer std.testing.allocator.free(label);
    try std.testing.expectEqualStrings("Shift + Ctrl + B", label);

    const escape = try formatHotkey(std.testing.allocator, "Escape");
    defer std.testing.allocator.free(escape);
    try std.testing.expectEqualStrings("Escape", escape);
}

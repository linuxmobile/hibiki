//! Status-notifier actions, menu entries and tooltip text.
const std = @import("std");

pub const AppAction = enum {
    show_launcher,
    keystroke_mode,
    bubble_mode,
    toggle_mode,
    toggle_sound,
    toggle_visual,
    open_settings,
    toggle_pause,
    quit,
};

pub const MenuItem = struct {
    label: ?[]const u8,
    action: ?AppAction,

    pub fn separator() MenuItem {
        return .{ .label = null, .action = null };
    }

    pub fn standard(label: []const u8, action: AppAction) MenuItem {
        return .{ .label = label, .action = action };
    }
};

pub fn menu(paused: bool) [9]MenuItem {
    return .{
        .standard("Keystroke Mode", .keystroke_mode),
        .standard("Bubble Mode", .bubble_mode),
        .standard("Toggle Sounds", .toggle_sound),
        .standard("Toggle Visualizer", .toggle_visual),
        .separator(),
        .standard("Settings", .open_settings),
        .standard(if (paused) "Resume" else "Pause", .toggle_pause),
        .separator(),
        .standard("Quit", .quit),
    };
}

pub fn tooltip(allocator: std.mem.Allocator, paused: bool) ![]u8 {
    return std.fmt.allocPrint(
        allocator,
        "Hibiki Visualizer - {s}",
        .{if (paused) "Paused" else "Running"},
    );
}

pub fn actionForLabel(label: []const u8, paused: bool) ?AppAction {
    for (menu(paused)) |entry| {
        if (entry.label) |text| {
            if (std.mem.eql(u8, text, label)) return entry.action;
        }
    }
    return null;
}

pub const State = struct {
    paused: bool = false,

    pub fn togglePause(self: *State) bool {
        self.paused = !self.paused;
        return self.paused;
    }
};

test "tray menu mirrors Rust actions and pause label" {
    const running = menu(false);
    try std.testing.expectEqualStrings("Keystroke Mode", running[0].label.?);
    try std.testing.expectEqual(AppAction.toggle_pause, running[6].action.?);
    try std.testing.expectEqualStrings("Pause", running[6].label.?);

    const paused = menu(true);
    try std.testing.expectEqualStrings("Resume", paused[6].label.?);
    try std.testing.expect(paused[4].label == null);
    try std.testing.expectEqual(AppAction.quit, actionForLabel("Quit", false).?);
}

test "tooltips reflect pause state" {
    const running = try tooltip(std.testing.allocator, false);
    defer std.testing.allocator.free(running);
    try std.testing.expectEqualStrings("Hibiki Visualizer - Running", running);

    const paused = try tooltip(std.testing.allocator, true);
    defer std.testing.allocator.free(paused);
    try std.testing.expectEqualStrings("Hibiki Visualizer - Paused", paused);
}

test "tray state toggles capture pause" {
    var state = State{};
    try std.testing.expect(state.togglePause());
    try std.testing.expect(!state.togglePause());
}

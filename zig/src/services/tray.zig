//! Status-notifier actions, menu entries and tooltip text.
const std = @import("std");
const icons = @import("../ui/icons.zig");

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

pub fn actionForId(id: []const u8) ?AppAction {
    if (std.mem.eql(u8, id, "keystroke-mode")) return .keystroke_mode;
    if (std.mem.eql(u8, id, "bubble-mode")) return .bubble_mode;
    if (std.mem.eql(u8, id, "toggle-sounds")) return .toggle_sound;
    if (std.mem.eql(u8, id, "toggle-visualizer")) return .toggle_visual;
    if (std.mem.eql(u8, id, "settings")) return .open_settings;
    if (std.mem.eql(u8, id, "pause")) return .toggle_pause;
    if (std.mem.eql(u8, id, "quit")) return .quit;
    return null;
}

pub const State = struct {
    paused: bool = false,

    pub fn togglePause(self: *State) bool {
        self.paused = !self.paused;
        return self.paused;
    }
};

pub const ActionQueue = struct {
    allocator: std.mem.Allocator,
    mutex: std.atomic.Mutex = .unlocked,
    items: std.ArrayList(AppAction) = .empty,

    pub fn init(allocator: std.mem.Allocator) ActionQueue {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *ActionQueue) void {
        self.items.deinit(self.allocator);
    }

    fn lock(self: *ActionQueue) void {
        while (!self.mutex.tryLock()) std.Thread.yield() catch {};
    }

    fn unlock(self: *ActionQueue) void {
        self.mutex.unlock();
    }

    pub fn push(self: *ActionQueue, action: AppAction) !void {
        self.lock();
        defer self.unlock();
        try self.items.append(self.allocator, action);
    }

    pub fn drain(self: *ActionQueue, out: *std.ArrayList(AppAction)) !void {
        self.lock();
        defer self.unlock();
        try out.appendSlice(self.allocator, self.items.items);
        self.items.clearRetainingCapacity();
    }
};

pub const icon_size = 22;

fn isKeyboardPixel(x: usize, y: usize) bool {
    const margin = 2;
    const body_left = margin;
    const body_right = icon_size - margin - 1;
    const body_top = icon_size / 3;
    const body_bottom = icon_size - margin - 1;

    const outline = y >= body_top and y <= body_bottom and
        (x == body_left or x == body_right or y == body_top or y == body_bottom or
            x == body_left + 1 or x == body_right - 1 or
            (y == body_top + 1 and x >= body_left and x <= body_right));
    const keys = y >= body_top + 2 and y <= body_bottom - 2 and
        x >= body_left + 2 and x <= body_right - 2 and
        (y == body_top + 3 or y == body_top + 6 or y == body_top + 9) and
        x % 3 != 0;
    return outline or keys;
}

/// Premultiplied BGRA pixels for `Tray.setImage`, themed like the Rust port.
pub fn iconPixels(allocator: std.mem.Allocator, theme: icons.Theme) ![]u8 {
    const colors = icons.trayColors(theme);
    const foreground = icons.parseHexColor(colors.foreground).?;
    const background = icons.parseHexColor(colors.background).?;
    const pixels = try allocator.alloc(u8, icon_size * icon_size * 4);
    for (0..icon_size) |y| {
        for (0..icon_size) |x| {
            const rgb = if (isKeyboardPixel(x, y)) foreground else background;
            const at = (y * icon_size + x) * 4;
            pixels[at] = rgb[2];
            pixels[at + 1] = rgb[1];
            pixels[at + 2] = rgb[0];
            pixels[at + 3] = 255;
        }
    }
    return pixels;
}

test "tray menu mirrors Rust actions and pause label" {
    const running = menu(false);
    try std.testing.expectEqualStrings("Keystroke Mode", running[0].label.?);
    try std.testing.expectEqual(AppAction.toggle_pause, running[6].action.?);
    try std.testing.expectEqualStrings("Pause", running[6].label.?);

    const paused = menu(true);
    try std.testing.expectEqualStrings("Resume", paused[6].label.?);
    try std.testing.expect(paused[4].label == null);
    try std.testing.expectEqual(AppAction.quit, actionForLabel("Quit", false).?);
    try std.testing.expectEqual(AppAction.toggle_sound, actionForId("toggle-sounds").?);
    try std.testing.expect(actionForId("unknown") == null);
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

test "tray action queue delivers actions in order" {
    var queue = ActionQueue.init(std.testing.allocator);
    defer queue.deinit();
    try queue.push(.toggle_pause);
    try queue.push(.quit);

    var received: std.ArrayList(AppAction) = .empty;
    defer received.deinit(std.testing.allocator);
    try queue.drain(&received);
    try std.testing.expectEqual(@as(usize, 2), received.items.len);
    try std.testing.expectEqual(AppAction.toggle_pause, received.items[0]);
    try std.testing.expectEqual(AppAction.quit, received.items[1]);
}

test "tray icon pixels use theme colors" {
    const pixels = try iconPixels(std.testing.allocator, .dark);
    defer std.testing.allocator.free(pixels);
    try std.testing.expectEqual(@as(usize, icon_size * icon_size * 4), pixels.len);

    const corner = pixels[0..4];
    try std.testing.expectEqualSlices(u8, &.{ 0x36, 0x34, 0x2e, 255 }, corner);
    const key = pixels[(7 * icon_size + 2) * 4 ..][0..4];
    try std.testing.expectEqualSlices(u8, &.{ 255, 255, 255, 255 }, key);
}

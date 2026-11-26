//! Accelerator parsing and global hotkey matching.
const std = @import("std");
const keymap = @import("../input/keymap.zig");
const Command = @import("../domain/commands.zig").Command;

const key_f2: u16 = 60;
const key_f3: u16 = 61;
const key_f4: u16 = 62;
const key_f5: u16 = 63;
const key_f6: u16 = 64;
const key_f7: u16 = 65;
const key_f8: u16 = 66;
const key_f9: u16 = 67;

const letter_codes = [_]u16{
    30, 48, 46, 32, 33, 34, 35, 36, 23, 36, 37, 38, 50,
    49, 24, 25, 16, 19, 31, 20, 22, 47, 17, 45, 21, 44,
};

const digit_codes = [_]u16{ 11, 2, 3, 4, 5, 6, 7, 8, 9, 10 };

const NamedKey = struct { name: []const u8, code: u16 };

const named_keys = [_]NamedKey{
    .{ .name = "space", .code = keymap.key_space },
    .{ .name = "return", .code = keymap.key_enter },
    .{ .name = "enter", .code = keymap.key_enter },
    .{ .name = "escape", .code = keymap.key_esc },
    .{ .name = "esc", .code = keymap.key_esc },
    .{ .name = "backspace", .code = keymap.key_backspace },
    .{ .name = "tab", .code = keymap.key_tab },
    .{ .name = "minus", .code = keymap.key_minus },
    .{ .name = "equal", .code = keymap.key_equal },
    .{ .name = "grave", .code = keymap.key_grave },
    .{ .name = "slash", .code = keymap.key_slash },
    .{ .name = "backslash", .code = keymap.key_backslash },
    .{ .name = "semicolon", .code = keymap.key_semicolon },
    .{ .name = "apostrophe", .code = keymap.key_apostrophe },
    .{ .name = "comma", .code = keymap.key_comma },
    .{ .name = "period", .code = keymap.key_dot },
    .{ .name = "dot", .code = keymap.key_dot },
    .{ .name = "left", .code = keymap.key_left },
    .{ .name = "right", .code = keymap.key_right },
    .{ .name = "up", .code = keymap.key_up },
    .{ .name = "down", .code = keymap.key_down },
    .{ .name = "home", .code = keymap.key_home },
    .{ .name = "end", .code = keymap.key_end },
    .{ .name = "page_up", .code = keymap.key_pageup },
    .{ .name = "pageup", .code = keymap.key_pageup },
    .{ .name = "page_down", .code = keymap.key_pagedown },
    .{ .name = "pagedown", .code = keymap.key_pagedown },
    .{ .name = "insert", .code = keymap.key_insert },
    .{ .name = "delete", .code = keymap.key_delete },
    .{ .name = "caps_lock", .code = keymap.key_capslock },
    .{ .name = "capslock", .code = keymap.key_capslock },
    .{ .name = "print", .code = keymap.key_print },
    .{ .name = "pause", .code = keymap.key_pause },
    .{ .name = "bracketleft", .code = keymap.key_leftbrace },
    .{ .name = "leftbrace", .code = keymap.key_leftbrace },
    .{ .name = "[", .code = keymap.key_leftbrace },
    .{ .name = "bracketright", .code = keymap.key_rightbrace },
    .{ .name = "rightbrace", .code = keymap.key_rightbrace },
    .{ .name = "]", .code = keymap.key_rightbrace },
    .{ .name = "greater", .code = keymap.key_dot },
    .{ .name = "less", .code = keymap.key_comma },
    .{ .name = "f1", .code = keymap.key_f1 },
    .{ .name = "f2", .code = key_f2 },
    .{ .name = "f3", .code = key_f3 },
    .{ .name = "f4", .code = key_f4 },
    .{ .name = "f5", .code = key_f5 },
    .{ .name = "f6", .code = key_f6 },
    .{ .name = "f7", .code = key_f7 },
    .{ .name = "f8", .code = key_f8 },
    .{ .name = "f9", .code = key_f9 },
    .{ .name = "f10", .code = keymap.key_f10 },
    .{ .name = "f11", .code = keymap.key_f11 },
    .{ .name = "f12", .code = keymap.key_f12 },
};

pub fn mapKeyName(name: []const u8) ?u16 {
    if (name.len == 1) {
        const byte = name[0];
        if (byte >= 'a' and byte <= 'z') return letter_codes[byte - 'a'];
        if (byte >= '0' and byte <= '9') return digit_codes[byte - '0'];
    }

    var lower: [32]u8 = undefined;
    if (name.len > lower.len) return null;
    for (name, 0..) |byte, index| lower[index] = std.ascii.toLower(byte);
    const folded = lower[0..name.len];

    for (named_keys) |entry| {
        if (std.mem.eql(u8, entry.name, folded)) return entry.code;
    }
    return null;
}

pub const Combo = struct {
    ctrl: bool = false,
    alt: bool = false,
    shift: bool = false,
    meta: bool = false,
    key: ?u16 = null,
};

pub fn parseAccelerator(accelerator: []const u8) Combo {
    var combo = Combo{};
    var parts = std.mem.splitScalar(u8, accelerator, '>');
    while (parts.next()) |raw_part| {
        if (raw_part.len == 0) continue;
        const part = if (raw_part[0] == '<') raw_part[1..] else raw_part;
        if (std.mem.eql(u8, part, "Control") or std.mem.eql(u8, part, "Ctrl")) {
            combo.ctrl = true;
        } else if (std.mem.eql(u8, part, "Alt")) {
            combo.alt = true;
        } else if (std.mem.eql(u8, part, "Shift")) {
            combo.shift = true;
        } else if (std.mem.eql(u8, part, "Super") or std.mem.eql(u8, part, "Meta")) {
            combo.meta = true;
        } else if (mapKeyName(part)) |code| {
            combo.key = code;
        }
    }
    return combo;
}

pub const Manager = struct {
    pressed: [256]bool = @splat(false),
    capture: Combo = .{},
    focus: Combo = .{},
    pause: Combo = .{},
    toggle_focus: Combo = .{},
    toggle_mode: Combo = .{},

    pub const Config = struct {
        capture: []const u8,
        focus: []const u8,
        pause: []const u8,
        toggle_focus: []const u8,
        toggle_mode: []const u8,
    };

    pub fn configure(self: *Manager, config: Config) void {
        self.capture = parseAccelerator(config.capture);
        self.focus = parseAccelerator(config.focus);
        self.pause = parseAccelerator(config.pause);
        self.toggle_focus = parseAccelerator(config.toggle_focus);
        self.toggle_mode = parseAccelerator(config.toggle_mode);
    }

    pub fn process(self: *Manager, code: u16, pressed: bool) ?Command {
        if (pressed) {
            if (code < self.pressed.len) self.pressed[code] = true;

            if (self.matches(self.capture, code)) return .activate_keystroke_mode;
            if (self.matches(self.focus, code)) return .activate_bubble_mode;
            if (self.matches(self.toggle_mode, code)) return .toggle_mode;
            if (self.matches(self.pause, code)) return .toggle_pause;
            if (self.matches(self.toggle_focus, code)) return .toggle_focus;
            return null;
        }

        if (code < self.pressed.len) self.pressed[code] = false;
        return null;
    }

    pub fn reset(self: *Manager) void {
        self.pressed = @splat(false);
    }

    fn matches(self: *const Manager, combo: Combo, trigger: u16) bool {
        const target = combo.key orelse return false;
        if (target != trigger) return false;

        if (combo.ctrl and !self.eitherPressed(keymap.key_leftctrl, keymap.key_rightctrl)) {
            return false;
        }
        if (combo.alt and !self.eitherPressed(keymap.key_leftalt, keymap.key_rightalt)) {
            return false;
        }
        if (combo.shift and !self.eitherPressed(keymap.key_leftshift, keymap.key_rightshift)) {
            return false;
        }
        if (combo.meta and !self.eitherPressed(keymap.key_leftmeta, keymap.key_rightmeta)) {
            return false;
        }
        return true;
    }

    fn eitherPressed(self: *const Manager, left: u16, right: u16) bool {
        if (left >= self.pressed.len) return false;
        if (self.pressed[left]) return true;
        if (right >= self.pressed.len) return false;
        return self.pressed[right];
    }
};

test "parse simple and multi-modifier accelerators" {
    const simple = parseAccelerator("<Control>b");
    try std.testing.expect(simple.ctrl);
    try std.testing.expectEqual(keymap.key_b, simple.key.?);

    const multi = parseAccelerator("<Control><Alt>k");
    try std.testing.expect(multi.ctrl);
    try std.testing.expect(multi.alt);
    try std.testing.expectEqual(keymap.key_k, multi.key.?);

    const plain = parseAccelerator("F1");
    try std.testing.expect(!plain.ctrl and !plain.alt and !plain.shift and !plain.meta);
    try std.testing.expectEqual(keymap.key_f1, plain.key.?);

    const shifted = parseAccelerator("<Shift>a");
    try std.testing.expect(shifted.shift);
    try std.testing.expectEqual(keymap.key_a, shifted.key.?);
}

test "manager matches combos with either physical modifier" {
    var manager = Manager{};
    manager.capture = parseAccelerator("<Control>b");
    manager.pause = parseAccelerator("<Control>p");

    try std.testing.expect(manager.process(keymap.key_rightctrl, true) == null);
    try std.testing.expectEqual(
        Command.activate_keystroke_mode,
        manager.process(keymap.key_b, true).?,
    );
    try std.testing.expect(manager.process(keymap.key_b, false) == null);

    try std.testing.expectEqual(
        Command.toggle_pause,
        manager.process(keymap.key_p, true).?,
    );
    manager.reset();
    try std.testing.expect(manager.process(keymap.key_b, true) == null);
}

test "combo matching requires all configured modifiers" {
    var manager = Manager{};
    manager.toggle_mode = parseAccelerator("<Shift><Control>t");
    try std.testing.expect(manager.process(keymap.key_t, true) == null);
    _ = manager.process(keymap.key_leftshift, true);
    try std.testing.expect(manager.process(keymap.key_leftctrl, true) == null);
    try std.testing.expectEqual(
        Command.toggle_mode,
        manager.process(keymap.key_t, true).?,
    );
}

//! evdev key codes, display names and mechanical keyboard key mapping.
const std = @import("std");

pub const key_esc: u16 = 1;
pub const key_1: u16 = 2;
pub const key_2: u16 = 3;
pub const key_3: u16 = 4;
pub const key_4: u16 = 5;
pub const key_5: u16 = 6;
pub const key_6: u16 = 7;
pub const key_7: u16 = 8;
pub const key_8: u16 = 9;
pub const key_9: u16 = 10;
pub const key_0: u16 = 11;
pub const key_minus: u16 = 12;
pub const key_equal: u16 = 13;
pub const key_backspace: u16 = 14;
pub const key_tab: u16 = 15;
pub const key_q: u16 = 16;
pub const key_w: u16 = 17;
pub const key_e: u16 = 18;
pub const key_r: u16 = 19;
pub const key_t: u16 = 20;
pub const key_y: u16 = 21;
pub const key_u: u16 = 22;
pub const key_i: u16 = 23;
pub const key_o: u16 = 24;
pub const key_p: u16 = 25;
pub const key_leftbrace: u16 = 26;
pub const key_rightbrace: u16 = 27;
pub const key_enter: u16 = 28;
pub const key_leftctrl: u16 = 29;
pub const key_a: u16 = 30;
pub const key_s: u16 = 31;
pub const key_d: u16 = 32;
pub const key_f: u16 = 33;
pub const key_g: u16 = 34;
pub const key_h: u16 = 35;
pub const key_j: u16 = 36;
pub const key_k: u16 = 37;
pub const key_l: u16 = 38;
pub const key_semicolon: u16 = 39;
pub const key_apostrophe: u16 = 40;
pub const key_grave: u16 = 41;
pub const key_leftshift: u16 = 42;
pub const key_backslash: u16 = 43;
pub const key_z: u16 = 44;
pub const key_x: u16 = 45;
pub const key_c: u16 = 46;
pub const key_v: u16 = 47;
pub const key_b: u16 = 48;
pub const key_n: u16 = 49;
pub const key_m: u16 = 50;
pub const key_comma: u16 = 51;
pub const key_dot: u16 = 52;
pub const key_slash: u16 = 53;
pub const key_rightshift: u16 = 54;
pub const key_kpasterisk: u16 = 55;
pub const key_leftalt: u16 = 56;
pub const key_space: u16 = 57;
pub const key_capslock: u16 = 58;
pub const key_f1: u16 = 59;
pub const key_f10: u16 = 68;
pub const key_numlock: u16 = 69;
pub const key_scrolllock: u16 = 70;
pub const key_kp9: u16 = 73;
pub const key_kpminus: u16 = 74;
pub const key_kpplus: u16 = 78;
pub const key_kp0: u16 = 82;
pub const key_kpdot: u16 = 83;
pub const key_f11: u16 = 87;
pub const key_f12: u16 = 88;
pub const key_kpenter: u16 = 96;
pub const key_rightctrl: u16 = 97;
pub const key_kpslash: u16 = 98;
pub const key_sysrq: u16 = 99;
pub const key_rightalt: u16 = 100;
pub const key_home: u16 = 102;
pub const key_up: u16 = 103;
pub const key_pageup: u16 = 104;
pub const key_left: u16 = 105;
pub const key_right: u16 = 106;
pub const key_end: u16 = 107;
pub const key_down: u16 = 108;
pub const key_pagedown: u16 = 109;
pub const key_insert: u16 = 110;
pub const key_delete: u16 = 111;
pub const key_mute: u16 = 113;
pub const key_volumedown: u16 = 114;
pub const key_volumeup: u16 = 115;
pub const key_pause: u16 = 119;
pub const key_leftmeta: u16 = 125;
pub const key_rightmeta: u16 = 126;
pub const key_nextsong: u16 = 163;
pub const key_playpause: u16 = 164;
pub const key_previoussong: u16 = 165;
pub const key_stopcd: u16 = 166;
pub const key_print: u16 = 210;

const Entry = struct {
    code: u16,
    name: []const u8,
};

const key_names = [_]Entry{
    .{ .code = key_leftctrl, .name = "⌃" },
    .{ .code = key_rightctrl, .name = "⌃" },
    .{ .code = key_leftshift, .name = "⇧" },
    .{ .code = key_rightshift, .name = "⇧" },
    .{ .code = key_leftalt, .name = "⌥" },
    .{ .code = key_rightalt, .name = "⌥" },
    .{ .code = key_leftmeta, .name = "⌘" },
    .{ .code = key_rightmeta, .name = "⌘" },
    .{ .code = key_capslock, .name = "⇪" },
    .{ .code = key_f1, .name = "F1" },
    .{ .code = 60, .name = "F2" },
    .{ .code = 61, .name = "F3" },
    .{ .code = 62, .name = "F4" },
    .{ .code = 63, .name = "F5" },
    .{ .code = 64, .name = "F6" },
    .{ .code = 65, .name = "F7" },
    .{ .code = 66, .name = "F8" },
    .{ .code = 67, .name = "F9" },
    .{ .code = key_f10, .name = "F10" },
    .{ .code = key_f11, .name = "F11" },
    .{ .code = key_f12, .name = "F12" },
    .{ .code = key_esc, .name = "Esc" },
    .{ .code = key_tab, .name = "⇥" },
    .{ .code = key_backspace, .name = "⌫" },
    .{ .code = key_enter, .name = "↵" },
    .{ .code = key_space, .name = "␣" },
    .{ .code = key_insert, .name = "Ins" },
    .{ .code = key_delete, .name = "⌦" },
    .{ .code = key_home, .name = "⇱" },
    .{ .code = key_end, .name = "⇲" },
    .{ .code = key_pageup, .name = "⇞" },
    .{ .code = key_pagedown, .name = "⇟" },
    .{ .code = key_up, .name = "↑" },
    .{ .code = key_down, .name = "↓" },
    .{ .code = key_left, .name = "←" },
    .{ .code = key_right, .name = "→" },
    .{ .code = key_0, .name = "0" },
    .{ .code = key_1, .name = "1" },
    .{ .code = key_2, .name = "2" },
    .{ .code = key_3, .name = "3" },
    .{ .code = key_4, .name = "4" },
    .{ .code = key_5, .name = "5" },
    .{ .code = key_6, .name = "6" },
    .{ .code = key_7, .name = "7" },
    .{ .code = key_8, .name = "8" },
    .{ .code = key_9, .name = "9" },
    .{ .code = key_a, .name = "A" },
    .{ .code = key_b, .name = "B" },
    .{ .code = key_c, .name = "C" },
    .{ .code = key_d, .name = "D" },
    .{ .code = key_e, .name = "E" },
    .{ .code = key_f, .name = "F" },
    .{ .code = key_g, .name = "G" },
    .{ .code = key_h, .name = "H" },
    .{ .code = key_i, .name = "I" },
    .{ .code = key_j, .name = "J" },
    .{ .code = key_k, .name = "K" },
    .{ .code = key_l, .name = "L" },
    .{ .code = key_m, .name = "M" },
    .{ .code = key_n, .name = "N" },
    .{ .code = key_o, .name = "O" },
    .{ .code = key_p, .name = "P" },
    .{ .code = key_q, .name = "Q" },
    .{ .code = key_r, .name = "R" },
    .{ .code = key_s, .name = "S" },
    .{ .code = key_t, .name = "T" },
    .{ .code = key_u, .name = "U" },
    .{ .code = key_v, .name = "V" },
    .{ .code = key_w, .name = "W" },
    .{ .code = key_x, .name = "X" },
    .{ .code = key_y, .name = "Y" },
    .{ .code = key_z, .name = "Z" },
    .{ .code = key_minus, .name = "-" },
    .{ .code = key_equal, .name = "=" },
    .{ .code = key_leftbrace, .name = "[" },
    .{ .code = key_rightbrace, .name = "]" },
    .{ .code = key_semicolon, .name = ";" },
    .{ .code = key_apostrophe, .name = "'" },
    .{ .code = key_grave, .name = "`" },
    .{ .code = key_backslash, .name = "\\" },
    .{ .code = key_comma, .name = "," },
    .{ .code = key_dot, .name = "." },
    .{ .code = key_slash, .name = "/" },
    .{ .code = key_numlock, .name = "NumLock" },
    .{ .code = key_kp0, .name = "Num0" },
    .{ .code = 79, .name = "Num1" },
    .{ .code = 80, .name = "Num2" },
    .{ .code = 81, .name = "Num3" },
    .{ .code = 75, .name = "Num4" },
    .{ .code = 76, .name = "Num5" },
    .{ .code = 77, .name = "Num6" },
    .{ .code = 71, .name = "Num7" },
    .{ .code = 72, .name = "Num8" },
    .{ .code = key_kp9, .name = "Num9" },
    .{ .code = key_kpplus, .name = "Num+" },
    .{ .code = key_kpminus, .name = "Num-" },
    .{ .code = key_kpasterisk, .name = "Num*" },
    .{ .code = key_kpslash, .name = "Num/" },
    .{ .code = key_kpdot, .name = "Num." },
    .{ .code = key_kpenter, .name = "NumEnter" },
    .{ .code = key_mute, .name = "Mute" },
    .{ .code = key_volumedown, .name = "Vol-" },
    .{ .code = key_volumeup, .name = "Vol+" },
    .{ .code = key_playpause, .name = "Play/Pause" },
    .{ .code = key_stopcd, .name = "Stop" },
    .{ .code = key_previoussong, .name = "Prev" },
    .{ .code = key_nextsong, .name = "Next" },
    .{ .code = key_print, .name = "Print" },
    .{ .code = key_scrolllock, .name = "ScrollLock" },
    .{ .code = key_pause, .name = "Pause" },
    .{ .code = key_sysrq, .name = "SysRq" },
};

pub const KeyDisplay = struct {
    code: u16,
    display_name: []const u8,
    pressed: bool,
    is_repeat: bool,

    pub fn init(allocator: std.mem.Allocator, code: u16, pressed: bool) !KeyDisplay {
        return .{
            .code = code,
            .display_name = try keyToDisplayName(allocator, code),
            .pressed = pressed,
            .is_repeat = false,
        };
    }

    pub fn initRepeat(allocator: std.mem.Allocator, code: u16) !KeyDisplay {
        return .{
            .code = code,
            .display_name = try keyToDisplayName(allocator, code),
            .pressed = true,
            .is_repeat = true,
        };
    }

    pub fn deinit(self: *KeyDisplay, allocator: std.mem.Allocator) void {
        allocator.free(self.display_name);
    }
};

pub fn keyToDisplayName(allocator: std.mem.Allocator, code: u16) ![]u8 {
    for (key_names) |entry| {
        if (entry.code == code) return allocator.dupe(u8, entry.name);
    }
    return std.fmt.allocPrint(allocator, "UNKNOWN_{d}", .{code});
}

pub fn isModifier(code: u16) bool {
    return switch (code) {
        key_leftctrl, key_rightctrl, key_leftshift, key_rightshift, key_leftalt, key_rightalt, key_leftmeta, key_rightmeta => true,
        else => false,
    };
}

pub fn isSuperKey(code: u16) bool {
    return code == key_leftmeta or code == key_rightmeta;
}

pub fn isLayoutKey(code: u16) bool {
    for (key_names) |entry| {
        if (entry.code == code) {
            if (entry.name.len != 1) return false;
            return std.ascii.isPrint(entry.name[0]);
        }
    }
    return true;
}

pub fn normalizeModifier(code: u16) u16 {
    return switch (code) {
        key_rightctrl => key_leftctrl,
        key_rightshift => key_leftshift,
        key_rightalt => key_leftalt,
        key_rightmeta => key_leftmeta,
        else => code,
    };
}

pub fn mapEvdevToMechvibes(code: u16) ?u32 {
    return switch (code) {
        key_up => 57416,
        key_left => 57419,
        key_right => 57421,
        key_down => 57424,
        key_insert => 57426,
        key_delete => 57427,
        key_home => 57415,
        key_end => 57423,
        key_pageup => 57417,
        key_pagedown => 57425,
        key_rightalt => 57400,
        key_rightctrl => 57373,
        key_rightmeta, key_leftmeta => 57435,
        key_kpslash => 57397,
        key_kpenter => 57372,
        key_mute => 57376,
        key_volumedown => 57390,
        key_volumeup => 57392,
        key_playpause => 57378,
        key_stopcd => 57380,
        key_previoussong => 57360,
        key_nextsong => 57369,
        else => null,
    };
}

test "display names use macOS keycap glyphs" {
    const allocator = std.testing.allocator;
    var letter = try KeyDisplay.init(allocator, key_a, true);
    defer letter.deinit(allocator);
    try std.testing.expectEqualStrings("A", letter.display_name);

    const glyphs = [_]struct { code: u16, name: []const u8 }{
        .{ .code = key_leftctrl, .name = "⌃" },
        .{ .code = key_rightctrl, .name = "⌃" },
        .{ .code = key_leftshift, .name = "⇧" },
        .{ .code = key_rightshift, .name = "⇧" },
        .{ .code = key_leftalt, .name = "⌥" },
        .{ .code = key_rightalt, .name = "⌥" },
        .{ .code = key_leftmeta, .name = "⌘" },
        .{ .code = key_capslock, .name = "⇪" },
        .{ .code = key_esc, .name = "Esc" },
        .{ .code = key_tab, .name = "⇥" },
        .{ .code = key_backspace, .name = "⌫" },
        .{ .code = key_enter, .name = "↵" },
        .{ .code = key_space, .name = "␣" },
        .{ .code = key_delete, .name = "⌦" },
        .{ .code = key_home, .name = "⇱" },
        .{ .code = key_end, .name = "⇲" },
        .{ .code = key_pageup, .name = "⇞" },
        .{ .code = key_pagedown, .name = "⇟" },
        .{ .code = key_up, .name = "↑" },
        .{ .code = key_down, .name = "↓" },
        .{ .code = key_left, .name = "←" },
        .{ .code = key_right, .name = "→" },
    };
    for (glyphs) |entry| {
        var key = try KeyDisplay.init(allocator, entry.code, true);
        defer key.deinit(allocator);
        try std.testing.expectEqualStrings(entry.name, key.display_name);
    }

    var repeat = try KeyDisplay.initRepeat(allocator, key_a);
    defer repeat.deinit(allocator);
    try std.testing.expect(repeat.is_repeat);
    try std.testing.expect(repeat.pressed);
}

test "modifier and super keys" {
    try std.testing.expect(isModifier(key_leftctrl));
    try std.testing.expect(isModifier(key_rightshift));
    try std.testing.expect(!isModifier(key_a));
    try std.testing.expect(isSuperKey(key_leftmeta));
    try std.testing.expect(!isSuperKey(key_a));
}

test "layout keys are single ASCII display names" {
    try std.testing.expect(isLayoutKey(key_a));
    try std.testing.expect(isLayoutKey(key_z));
    try std.testing.expect(isLayoutKey(key_1));
    try std.testing.expect(isLayoutKey(key_semicolon));
    try std.testing.expect(isLayoutKey(86));

    try std.testing.expect(!isLayoutKey(key_leftctrl));
    try std.testing.expect(!isLayoutKey(key_leftshift));
    try std.testing.expect(!isLayoutKey(key_f1));
    try std.testing.expect(!isLayoutKey(key_space));
    try std.testing.expect(!isLayoutKey(key_kp0));
}

test "normalize right modifiers to left modifiers" {
    try std.testing.expectEqual(key_leftctrl, normalizeModifier(key_rightctrl));
    try std.testing.expectEqual(key_a, normalizeModifier(key_a));
}

test "map evdev codes to mechvibes codes" {
    try std.testing.expectEqual(@as(?u32, 57416), mapEvdevToMechvibes(key_up));
    try std.testing.expectEqual(@as(?u32, 57424), mapEvdevToMechvibes(key_down));
    try std.testing.expectEqual(@as(?u32, 57427), mapEvdevToMechvibes(key_delete));
    try std.testing.expectEqual(@as(?u32, 57415), mapEvdevToMechvibes(key_home));
    try std.testing.expectEqual(@as(?u32, 57373), mapEvdevToMechvibes(key_rightctrl));
    try std.testing.expect(mapEvdevToMechvibes(key_a) == null);
}

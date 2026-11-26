//! Settings screen sections and typed configuration edits.
const std = @import("std");
const config = @import("../domain/config.zig");

pub const FieldKind = enum { boolean, integer, decimal, text, choice };

pub const Field = struct {
    key: []const u8,
    label: []const u8,
    kind: FieldKind,
    section: []const u8,
};

pub const fields = [_]Field{
    .{ .key = "display_mode", .label = "Display mode", .kind = .choice, .section = "Keystroke" },
    .{ .key = "max_keys", .label = "Maximum keys", .kind = .integer, .section = "Keystroke" },
    .{ .key = "display_timeout_ms", .label = "Display timeout", .kind = .integer, .section = "Keystroke" },
    .{ .key = "combine_modifier_keys", .label = "Combine modifier keys", .kind = .boolean, .section = "Keystroke" },
    .{ .key = "separate_duplicate_keys", .label = "Separate duplicate keys", .kind = .boolean, .section = "Keystroke" },
    .{ .key = "unify_words", .label = "Unify typed words", .kind = .boolean, .section = "Word bubbles" },
    .{ .key = "max_word_length", .label = "Maximum word length", .kind = .integer, .section = "Word bubbles" },
    .{ .key = "backspace_edits_word", .label = "Backspace edits words", .kind = .boolean, .section = "Word bubbles" },
    .{ .key = "bubble_font_size", .label = "Bubble font size", .kind = .decimal, .section = "Appearance" },
    .{ .key = "corner_radius", .label = "Corner radius", .kind = .decimal, .section = "Appearance" },
    .{ .key = "opacity", .label = "Opacity", .kind = .decimal, .section = "Appearance" },
    .{ .key = "sound_enabled", .label = "Key sounds", .kind = .boolean, .section = "Sound" },
    .{ .key = "volume", .label = "Volume", .kind = .decimal, .section = "Sound" },
    .{ .key = "sound_pack", .label = "Sound pack", .kind = .text, .section = "Sound" },
};

pub fn fieldFor(key: []const u8) ?Field {
    for (fields) |field| {
        if (std.mem.eql(u8, field.key, key)) return field;
    }
    return null;
}

pub fn sectionNames() [4][]const u8 {
    return .{ "Keystroke", "Word bubbles", "Appearance", "Sound" };
}

pub const BoolEdit = struct {
    value: *bool,
    enabled: bool,
};

pub fn setBool(edit: BoolEdit) void {
    edit.value.* = edit.enabled;
}

pub const IntEdit = struct {
    value: *usize,
    amount: usize,
    min: usize,
    max: usize,
};

pub fn setInt(edit: IntEdit) void {
    edit.value.* = std.math.clamp(edit.amount, edit.min, edit.max);
}

pub const FloatEdit = struct {
    value: *f64,
    amount: f64,
    min: f64,
    max: f64,
};

pub fn setFloat(edit: FloatEdit) void {
    edit.value.* = std.math.clamp(edit.amount, edit.min, edit.max);
}

pub const TextEdit = struct {
    allocator: std.mem.Allocator,
    destination: *[]const u8,
    value: []const u8,
};

pub fn setText(edit: TextEdit) !void {
    try config.replaceString(edit.allocator, edit.destination, edit.value);
}

pub fn applyBool(value: *config.KeystrokeConfig, key: []const u8, enabled: bool) bool {
    if (std.mem.eql(u8, key, "combine_modifier_keys")) {
        setBool(.{ .value = &value.combine_modifier_keys, .enabled = enabled });
    } else if (std.mem.eql(u8, key, "separate_duplicate_keys")) {
        setBool(.{ .value = &value.separate_duplicate_keys, .enabled = enabled });
    } else if (std.mem.eql(u8, key, "unify_words")) {
        setBool(.{ .value = &value.unify_words, .enabled = enabled });
    } else if (std.mem.eql(u8, key, "backspace_edits_word")) {
        setBool(.{ .value = &value.backspace_edits_word, .enabled = enabled });
    } else if (std.mem.eql(u8, key, "sound_enabled")) {
        setBool(.{ .value = &value.sound.enabled, .enabled = enabled });
    } else {
        return false;
    }
    return true;
}

pub fn applyInt(value: *config.KeystrokeConfig, key: []const u8, amount: usize) bool {
    if (std.mem.eql(u8, key, "max_keys")) {
        setInt(.{ .value = &value.max_keys, .amount = amount, .min = 1, .max = 50 });
    } else if (std.mem.eql(u8, key, "display_timeout_ms")) {
        value.display_timeout_ms = std.math.clamp(@as(u64, amount), 100, 30000);
    } else if (std.mem.eql(u8, key, "max_word_length")) {
        setInt(.{ .value = &value.max_word_length, .amount = amount, .min = 1, .max = 200 });
    } else {
        return false;
    }
    return true;
}

pub fn applyFloat(value: *config.KeystrokeConfig, key: []const u8, amount: f64) bool {
    if (std.mem.eql(u8, key, "corner_radius")) {
        setFloat(.{ .value = &value.corner_radius, .amount = amount, .min = 0.0, .max = 40.0 });
    } else if (std.mem.eql(u8, key, "opacity")) {
        setFloat(.{ .value = &value.opacity, .amount = amount, .min = 0.0, .max = 1.0 });
    } else if (std.mem.eql(u8, key, "bubble_font_size")) {
        setFloat(.{ .value = &value.bubble.font_size, .amount = amount, .min = 6.0, .max = 96.0 });
    } else if (std.mem.eql(u8, key, "volume")) {
        value.sound.volume = std.math.clamp(@as(f32, @floatCast(amount)), 0.0, 1.0);
    } else {
        return false;
    }
    return true;
}

test "settings fields cover the Rust screen sections" {
    try std.testing.expectEqual(@as(usize, 14), fields.len);
    try std.testing.expectEqual(FieldKind.choice, fieldFor("display_mode").?.kind);
    try std.testing.expectEqualStrings("Sound", fieldFor("volume").?.section);
    try std.testing.expect(fieldFor("missing") == null);
}

test "settings edits clamp values into valid ranges" {
    var value = try config.KeystrokeConfig.init(std.testing.allocator);
    defer value.deinit(std.testing.allocator);

    try std.testing.expect(applyInt(&value, "max_keys", 100));
    try std.testing.expectEqual(@as(usize, 50), value.max_keys);
    try std.testing.expect(applyInt(&value, "display_timeout_ms", 10));
    try std.testing.expectEqual(@as(u64, 100), value.display_timeout_ms);

    try std.testing.expect(applyFloat(&value, "opacity", 2.0));
    try std.testing.expectEqual(@as(f64, 1.0), value.opacity);
    try std.testing.expect(applyBool(&value, "sound_enabled", true));
    try std.testing.expect(value.sound.enabled);
    try std.testing.expect(!applyBool(&value, "unknown", true));
}

test "text settings replace owned strings" {
    var value = try config.KeystrokeConfig.init(std.testing.allocator);
    defer value.deinit(std.testing.allocator);

    try setText(.{
        .allocator = std.testing.allocator,
        .destination = &value.sound.sound_pack,
        .value = "custom-pack",
    });
    try std.testing.expectEqualStrings("custom-pack", value.sound.sound_pack);
}

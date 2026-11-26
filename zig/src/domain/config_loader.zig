//! Minimal TOML deserialization for the keystroke config file.
const std = @import("std");
const config = @import("config.zig");

const Value = union(enum) {
    string: []u8,
    boolean: bool,
    integer: i64,
    float: f64,

    fn deinit(self: *Value, allocator: std.mem.Allocator) void {
        if (self.* == .string) allocator.free(self.string);
    }
};

const Section = enum {
    root,
    bubble,
    sound,
    super_key_icon,
    other,
};

fn parseSection(name: []const u8) Section {
    if (std.mem.eql(u8, name, "bubble")) return .bubble;
    if (std.mem.eql(u8, name, "sound")) return .sound;
    if (std.mem.eql(u8, name, "super_key_icon")) return .super_key_icon;
    if (std.mem.eql(u8, name, "root")) return .root;
    return .other;
}

fn stripComment(line: []const u8) []const u8 {
    var in_string = false;
    var escaped = false;
    for (line, 0..) |byte, index| {
        if (escaped) {
            escaped = false;
            continue;
        }
        if (byte == '\\' and in_string) {
            escaped = true;
            continue;
        }
        if (byte == '"') in_string = !in_string;
        if (byte == '#' and !in_string) return line[0..index];
    }
    return line;
}

fn parseString(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    if (raw.len < 2 or raw[0] != '"' or raw[raw.len - 1] != '"') return error.InvalidToml;
    var output: std.ArrayList(u8) = .empty;
    errdefer output.deinit(allocator);

    var index: usize = 1;
    const end = raw.len - 1;
    while (index < end) : (index += 1) {
        const byte = raw[index];
        if (byte != '\\') {
            try output.append(allocator, byte);
            continue;
        }
        if (index + 1 >= end) return error.InvalidToml;
        index += 1;
        switch (raw[index]) {
            'n' => try output.append(allocator, '\n'),
            'r' => try output.append(allocator, '\r'),
            't' => try output.append(allocator, '\t'),
            '"' => try output.append(allocator, '"'),
            '\\' => try output.append(allocator, '\\'),
            else => return error.InvalidToml,
        }
    }
    return output.toOwnedSlice(allocator);
}

fn parseValue(allocator: std.mem.Allocator, raw: []const u8) !Value {
    if (raw.len == 0) return error.InvalidToml;
    if (raw[0] == '"') return Value{ .string = try parseString(allocator, raw) };
    if (std.mem.eql(u8, raw, "true")) return Value{ .boolean = true };
    if (std.mem.eql(u8, raw, "false")) return Value{ .boolean = false };

    if (std.fmt.parseInt(i64, raw, 10)) |integer| {
        return Value{ .integer = integer };
    } else |_| {}
    if (std.fmt.parseFloat(f64, raw)) |number| {
        return Value{ .float = number };
    } else |_| {}
    return error.InvalidToml;
}

fn asBool(value: Value) !bool {
    if (value != .boolean) return error.InvalidValue;
    return value.boolean;
}

fn asU64(value: Value) !u64 {
    if (value != .integer or value.integer < 0) return error.InvalidValue;
    return @intCast(value.integer);
}

fn asUsize(value: Value) !usize {
    if (value != .integer or value.integer < 0) return error.InvalidValue;
    return @intCast(value.integer);
}

fn asI32(value: Value) !i32 {
    if (value != .integer) return error.InvalidValue;
    if (value.integer < std.math.minInt(i32) or value.integer > std.math.maxInt(i32)) {
        return error.InvalidValue;
    }
    return @intCast(value.integer);
}

fn asF64(value: Value) !f64 {
    return switch (value) {
        .integer => |number| @floatFromInt(number),
        .float => |number| number,
        else => error.InvalidValue,
    };
}

fn asF32(value: Value) !f32 {
    const number = try asF64(value);
    return @floatCast(number);
}

fn asString(value: Value) ![]const u8 {
    if (value != .string) return error.InvalidValue;
    return value.string;
}

fn parseDisplayMode(text: []const u8) !config.DisplayMode {
    if (std.mem.eql(u8, text, "keystroke")) return .keystroke;
    if (std.mem.eql(u8, text, "bubble")) return .bubble;
    return error.InvalidValue;
}

fn parsePosition(text: []const u8) !config.Position {
    const names = [_][]const u8{
        "top_left",     "top_center",  "top_right",     "middle_left",  "center",
        "middle_right", "bottom_left", "bottom_center", "bottom_right",
    };
    const values = [_]config.Position{
        .top_left,     .top_center,  .top_right,     .middle_left,  .center,
        .middle_right, .bottom_left, .bottom_center, .bottom_right,
    };
    for (names, values) |name, position| {
        if (std.mem.eql(u8, text, name)) return position;
    }
    return error.InvalidValue;
}

fn parseBackend(text: []const u8) !config.GlobalShortcutsBackend {
    if (std.mem.eql(u8, text, "auto")) return .auto;
    if (std.mem.eql(u8, text, "portal")) return .portal;
    if (std.mem.eql(u8, text, "evdev")) return .evdev;
    return error.InvalidValue;
}

fn parseIconMode(text: []const u8) !config.SuperKeyIconMode {
    if (std.mem.eql(u8, text, "hibiki")) return .hibiki;
    if (std.mem.eql(u8, text, "symbolic")) return .symbolic;
    if (std.mem.eql(u8, text, "icon")) return .icon;
    if (std.mem.eql(u8, text, "image")) return .image;
    return error.InvalidValue;
}

fn setStringField(
    allocator: std.mem.Allocator,
    destination: *[]const u8,
    value: Value,
) !void {
    try config.replaceString(allocator, destination, try asString(value));
}

fn setOptionalField(
    allocator: std.mem.Allocator,
    destination: *?[]const u8,
    value: Value,
) !void {
    try config.replaceOptionalString(allocator, destination, try asString(value));
}

fn setRootField(
    allocator: std.mem.Allocator,
    result: *config.KeystrokeConfig,
    key: []const u8,
    value: Value,
) !bool {
    if (std.mem.eql(u8, key, "display_mode")) {
        result.display_mode = try parseDisplayMode(try asString(value));
    } else if (std.mem.eql(u8, key, "position")) {
        result.position = try parsePosition(try asString(value));
    } else if (std.mem.eql(u8, key, "display_timeout_ms")) {
        result.display_timeout_ms = try asU64(value);
    } else if (std.mem.eql(u8, key, "max_keys")) {
        result.max_keys = try asUsize(value);
    } else if (std.mem.eql(u8, key, "margin")) {
        result.margin = try asI32(value);
    } else if (std.mem.eql(u8, key, "show_modifiers")) {
        result.show_modifiers = try asBool(value);
    } else if (std.mem.eql(u8, key, "separate_duplicate_keys")) {
        result.separate_duplicate_keys = try asBool(value);
    } else if (std.mem.eql(u8, key, "combine_modifier_keys")) {
        result.combine_modifier_keys = try asBool(value);
    } else if (std.mem.eql(u8, key, "max_combo_keys")) {
        result.max_combo_keys = try asUsize(value);
    } else if (std.mem.eql(u8, key, "unify_words")) {
        result.unify_words = try asBool(value);
    } else if (std.mem.eql(u8, key, "max_word_length")) {
        result.max_word_length = try asUsize(value);
    } else if (std.mem.eql(u8, key, "backspace_edits_word")) {
        result.backspace_edits_word = try asBool(value);
    } else if (std.mem.eql(u8, key, "all_keyboards")) {
        result.all_keyboards = try asBool(value);
    } else if (std.mem.eql(u8, key, "font_scale")) {
        result.font_scale = try asF64(value);
    } else if (std.mem.eql(u8, key, "opacity")) {
        result.opacity = try asF64(value);
    } else if (std.mem.eql(u8, key, "font_family")) {
        try setStringField(allocator, &result.font_family, value);
    } else if (std.mem.eql(u8, key, "font_size")) {
        result.font_size = try asF64(value);
    } else if (std.mem.eql(u8, key, "keystroke_theme")) {
        try setStringField(allocator, &result.keystroke_theme, value);
    } else if (std.mem.eql(u8, key, "background")) {
        try setOptionalField(allocator, &result.background, value);
    } else if (std.mem.eql(u8, key, "foreground")) {
        try setOptionalField(allocator, &result.foreground, value);
    } else if (std.mem.eql(u8, key, "keystroke_draggable")) {
        result.keystroke_draggable = try asBool(value);
    } else if (std.mem.eql(u8, key, "keystroke_hotkey")) {
        try setStringField(allocator, &result.keystroke_hotkey, value);
    } else if (std.mem.eql(u8, key, "pause_hotkey")) {
        try setStringField(allocator, &result.pause_hotkey, value);
    } else if (std.mem.eql(u8, key, "toggle_focus_hotkey")) {
        try setStringField(allocator, &result.toggle_focus_hotkey, value);
    } else if (std.mem.eql(u8, key, "toggle_mode_hotkey")) {
        try setStringField(allocator, &result.toggle_mode_hotkey, value);
    } else if (std.mem.eql(u8, key, "global_shortcuts")) {
        result.global_shortcuts = try parseBackend(try asString(value));
    } else if (std.mem.eql(u8, key, "auto_detect_layout")) {
        result.auto_detect_layout = try asBool(value);
    } else if (std.mem.eql(u8, key, "keyboard_layout")) {
        try setOptionalField(allocator, &result.keyboard_layout, value);
    } else if (std.mem.eql(u8, key, "show_visual")) {
        result.show_visual = try asBool(value);
    } else if (std.mem.eql(u8, key, "corner_radius")) {
        result.corner_radius = try asF64(value);
    } else {
        return false;
    }
    return true;
}

fn setBubbleField(
    allocator: std.mem.Allocator,
    bubble: *config.BubbleConfig,
    key: []const u8,
    value: Value,
) !bool {
    if (std.mem.eql(u8, key, "font_family")) {
        try setStringField(allocator, &bubble.font_family, value);
    } else if (std.mem.eql(u8, key, "font_size")) {
        bubble.font_size = try asF64(value);
    } else if (std.mem.eql(u8, key, "color")) {
        try setStringField(allocator, &bubble.color, value);
    } else if (std.mem.eql(u8, key, "background")) {
        try setOptionalField(allocator, &bubble.background, value);
    } else if (std.mem.eql(u8, key, "foreground")) {
        try setOptionalField(allocator, &bubble.foreground, value);
    } else if (std.mem.eql(u8, key, "position")) {
        bubble.position = try parsePosition(try asString(value));
    } else if (std.mem.eql(u8, key, "draggable")) {
        bubble.draggable = try asBool(value);
    } else if (std.mem.eql(u8, key, "hotkey")) {
        try setStringField(allocator, &bubble.hotkey, value);
    } else if (std.mem.eql(u8, key, "timeout_ms")) {
        bubble.timeout_ms = try asU64(value);
    } else if (std.mem.eql(u8, key, "opacity")) {
        bubble.opacity = try asF64(value);
    } else if (std.mem.eql(u8, key, "corner_radius")) {
        bubble.corner_radius = try asF64(value);
    } else {
        return false;
    }
    return true;
}

fn setSoundField(
    allocator: std.mem.Allocator,
    sound: *config.SoundConfig,
    key: []const u8,
    value: Value,
) !bool {
    if (std.mem.eql(u8, key, "enabled")) {
        sound.enabled = try asBool(value);
    } else if (std.mem.eql(u8, key, "volume")) {
        sound.volume = try asF32(value);
    } else if (std.mem.eql(u8, key, "sound_pack")) {
        try setStringField(allocator, &sound.sound_pack, value);
    } else if (std.mem.eql(u8, key, "folder")) {
        try setOptionalField(allocator, &sound.folder, value);
    } else {
        return false;
    }
    return true;
}

fn setIconField(
    allocator: std.mem.Allocator,
    icon: *config.SuperKeyIconConfig,
    key: []const u8,
    value: Value,
) !bool {
    if (std.mem.eql(u8, key, "mode")) {
        icon.mode = try parseIconMode(try asString(value));
    } else if (std.mem.eql(u8, key, "icon_name")) {
        try setOptionalField(allocator, &icon.icon_name, value);
    } else if (std.mem.eql(u8, key, "image_path")) {
        try setOptionalField(allocator, &icon.image_path, value);
    } else {
        return false;
    }
    return true;
}

pub fn parseToml(allocator: std.mem.Allocator, text: []const u8) !config.KeystrokeConfig {
    var result = try config.KeystrokeConfig.init(allocator);
    errdefer result.deinit(allocator);

    var section: Section = .root;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, stripComment(raw_line), " \t\r");
        if (line.len == 0) continue;

        if (line[0] == '[') {
            const end = std.mem.indexOfScalar(u8, line, ']') orelse return error.InvalidToml;
            section = parseSection(std.mem.trim(u8, line[1..end], " \t"));
            continue;
        }
        if (section == .other) continue;

        const equals = std.mem.indexOfScalar(u8, line, '=') orelse return error.InvalidToml;
        const key = std.mem.trim(u8, line[0..equals], " \t");
        var value = try parseValue(allocator, std.mem.trim(u8, line[equals + 1 ..], " \t"));
        defer value.deinit(allocator);

        const handled = switch (section) {
            .root => try setRootField(allocator, &result, key, value),
            .bubble => try setBubbleField(allocator, &result.bubble, key, value),
            .sound => try setSoundField(allocator, &result.sound, key, value),
            .super_key_icon => try setIconField(allocator, &result.super_key_icon, key, value),
            .other => false,
        };
        if (!handled) return error.UnknownField;
    }

    result.validate(allocator);
    return result;
}

fn writeTomlString(writer: *std.Io.Writer, value: []const u8) !void {
    try writer.writeByte('"');
    for (value) |byte| {
        switch (byte) {
            '"' => try writer.writeAll("\\\""),
            '\\' => try writer.writeAll("\\\\"),
            '\n' => try writer.writeAll("\\n"),
            '\r' => try writer.writeAll("\\r"),
            '\t' => try writer.writeAll("\\t"),
            else => try writer.writeByte(byte),
        }
    }
    try writer.writeByte('"');
}

fn fieldString(writer: *std.Io.Writer, key: []const u8, value: []const u8) !void {
    try writer.print("{s} = ", .{key});
    try writeTomlString(writer, value);
    try writer.writeByte('\n');
}

fn fieldOptionalString(
    writer: *std.Io.Writer,
    key: []const u8,
    value: ?[]const u8,
) !void {
    if (value) |text| try fieldString(writer, key, text);
}

fn fieldBool(writer: *std.Io.Writer, key: []const u8, value: bool) !void {
    try writer.print("{s} = {s}\n", .{ key, if (value) "true" else "false" });
}

fn fieldUsize(writer: *std.Io.Writer, key: []const u8, value: usize) !void {
    try writer.print("{s} = {d}\n", .{ key, value });
}

fn fieldU64(writer: *std.Io.Writer, key: []const u8, value: u64) !void {
    try writer.print("{s} = {d}\n", .{ key, value });
}

fn fieldI32(writer: *std.Io.Writer, key: []const u8, value: i32) !void {
    try writer.print("{s} = {d}\n", .{ key, value });
}

fn fieldF64(writer: *std.Io.Writer, key: []const u8, value: f64) !void {
    try writer.print("{s} = {d}\n", .{ key, value });
}

pub fn toToml(allocator: std.mem.Allocator, value: config.KeystrokeConfig) ![]u8 {
    var output: std.Io.Writer.Allocating = .init(allocator);
    errdefer output.deinit();
    const writer = &output.writer;

    try fieldString(writer, "display_mode", @tagName(value.display_mode));
    try fieldString(writer, "position", @tagName(value.position));
    try fieldU64(writer, "display_timeout_ms", value.display_timeout_ms);
    try fieldUsize(writer, "max_keys", value.max_keys);
    try fieldI32(writer, "margin", value.margin);
    try fieldBool(writer, "show_modifiers", value.show_modifiers);
    try fieldBool(writer, "separate_duplicate_keys", value.separate_duplicate_keys);
    try fieldBool(writer, "combine_modifier_keys", value.combine_modifier_keys);
    try fieldUsize(writer, "max_combo_keys", value.max_combo_keys);
    try fieldBool(writer, "unify_words", value.unify_words);
    try fieldUsize(writer, "max_word_length", value.max_word_length);
    try fieldBool(writer, "backspace_edits_word", value.backspace_edits_word);
    try fieldBool(writer, "all_keyboards", value.all_keyboards);
    try fieldF64(writer, "font_scale", value.font_scale);
    try fieldF64(writer, "opacity", value.opacity);
    try fieldString(writer, "font_family", value.font_family);
    try fieldF64(writer, "font_size", value.font_size);
    try fieldString(writer, "keystroke_theme", value.keystroke_theme);
    try fieldOptionalString(writer, "background", value.background);
    try fieldOptionalString(writer, "foreground", value.foreground);
    try fieldBool(writer, "keystroke_draggable", value.keystroke_draggable);
    try fieldString(writer, "keystroke_hotkey", value.keystroke_hotkey);
    try fieldString(writer, "pause_hotkey", value.pause_hotkey);
    try fieldString(writer, "toggle_focus_hotkey", value.toggle_focus_hotkey);
    try fieldString(writer, "toggle_mode_hotkey", value.toggle_mode_hotkey);
    try fieldString(writer, "global_shortcuts", @tagName(value.global_shortcuts));
    try fieldBool(writer, "auto_detect_layout", value.auto_detect_layout);
    try fieldOptionalString(writer, "keyboard_layout", value.keyboard_layout);
    try fieldBool(writer, "show_visual", value.show_visual);
    try fieldF64(writer, "corner_radius", value.corner_radius);

    try writer.writeAll("\n[bubble]\n");
    try fieldString(writer, "font_family", value.bubble.font_family);
    try fieldF64(writer, "font_size", value.bubble.font_size);
    try fieldString(writer, "color", value.bubble.color);
    try fieldOptionalString(writer, "background", value.bubble.background);
    try fieldOptionalString(writer, "foreground", value.bubble.foreground);
    try fieldString(writer, "position", @tagName(value.bubble.position));
    try fieldBool(writer, "draggable", value.bubble.draggable);
    try fieldString(writer, "hotkey", value.bubble.hotkey);
    try fieldU64(writer, "timeout_ms", value.bubble.timeout_ms);
    try fieldF64(writer, "opacity", value.bubble.opacity);
    try fieldF64(writer, "corner_radius", value.bubble.corner_radius);

    try writer.writeAll("\n[sound]\n");
    try fieldBool(writer, "enabled", value.sound.enabled);
    try writer.print("volume = {d}\n", .{value.sound.volume});
    try fieldString(writer, "sound_pack", value.sound.sound_pack);
    try fieldOptionalString(writer, "folder", value.sound.folder);

    try writer.writeAll("\n[super_key_icon]\n");
    try fieldString(writer, "mode", @tagName(value.super_key_icon.mode));
    try fieldOptionalString(writer, "icon_name", value.super_key_icon.icon_name);
    try fieldOptionalString(writer, "image_path", value.super_key_icon.image_path);

    return try output.toOwnedSlice();
}

test "serialize and parse a full config" {
    var original = try config.KeystrokeConfig.init(std.testing.allocator);
    defer original.deinit(std.testing.allocator);
    original.display_mode = .bubble;
    original.max_keys = 9;
    try config.replaceString(
        std.testing.allocator,
        &original.font_family,
        "Monospace \"with\" quotes",
    );

    const text = try toToml(std.testing.allocator, original);
    defer std.testing.allocator.free(text);
    var restored = try parseToml(std.testing.allocator, text);
    defer restored.deinit(std.testing.allocator);

    try std.testing.expectEqual(config.DisplayMode.bubble, restored.display_mode);
    try std.testing.expectEqual(@as(usize, 9), restored.max_keys);
    try std.testing.expectEqualStrings(
        "Monospace \"with\" quotes",
        restored.font_family,
    );
}

test "parse a full config file" {
    const text =
        \\display_mode = "bubble"
        \\position = "top_left"
        \\max_keys = 8
        \\font_family = "Monospace"
        \\keystroke_theme = "dark"
        \\background = "#1e1e2e"
        \\global_shortcuts = "portal"
        \\keyboard_layout = "de"
        \\
        \\[bubble]
        \\font_size = 2.0
        \\hotkey = "<Shift>b"
        \\timeout_ms = 500
        \\position = "center"
        \\
        \\[sound]
        \\enabled = true
        \\volume = 0.5
        \\sound_pack = "nk-cream"
        \\
        \\[super_key_icon]
        \\mode = "icon"
        \\icon_name = "input-keyboard"
        \\
    ;
    var result = try parseToml(std.testing.allocator, text);
    defer result.deinit(std.testing.allocator);

    try std.testing.expectEqual(config.DisplayMode.bubble, result.display_mode);
    try std.testing.expectEqual(config.Position.top_left, result.position);
    try std.testing.expectEqual(@as(usize, 8), result.max_keys);
    try std.testing.expectEqualStrings("Monospace", result.font_family);
    try std.testing.expectEqualStrings("#1e1e2e", result.background.?);
    try std.testing.expectEqual(config.GlobalShortcutsBackend.portal, result.global_shortcuts);
    try std.testing.expectEqualStrings("de", result.keyboard_layout.?);
    try std.testing.expectEqual(config.Position.center, result.bubble.position);
    try std.testing.expectEqual(@as(u64, 500), result.bubble.timeout_ms);
    try std.testing.expect(result.sound.enabled);
    try std.testing.expectEqual(@as(f32, 0.5), result.sound.volume);
    try std.testing.expectEqual(config.SuperKeyIconMode.icon, result.super_key_icon.mode);
    try std.testing.expectEqualStrings("input-keyboard", result.super_key_icon.icon_name.?);
    try std.testing.expect(result.show_visual);
}

test "defaults remain for omitted keys" {
    var result = try parseToml(std.testing.allocator, "");
    defer result.deinit(std.testing.allocator);
    try std.testing.expectEqual(config.DisplayMode.keystroke, result.display_mode);
    try std.testing.expectEqual(@as(u64, 2000), result.display_timeout_ms);
    try std.testing.expectEqualStrings("Sans", result.font_family);
    try std.testing.expect(result.background == null);
}

test "comments and escaped strings are handled" {
    const text =
        \\font_family = "Sans \"Mono\"" # trailing comment
        \\keystroke_theme = "cherry\tmx"
        \\
    ;
    var result = try parseToml(std.testing.allocator, text);
    defer result.deinit(std.testing.allocator);
    try std.testing.expectEqualStrings("Sans \"Mono\"", result.font_family);
    try std.testing.expectEqualStrings("cherry\tmx", result.keystroke_theme);
}

test "values are clamped after parsing" {
    const text =
        \\max_keys = 100
        \\[sound]
        \\volume = 2.0
        \\
    ;
    var result = try parseToml(std.testing.allocator, text);
    defer result.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 50), result.max_keys);
    try std.testing.expectEqual(@as(f32, 1.0), result.sound.volume);
}

test "unknown keys are rejected" {
    try std.testing.expectError(error.UnknownField, parseToml(std.testing.allocator, "nope = 1\n"));
}

test "invalid values are rejected" {
    try std.testing.expectError(
        error.InvalidValue,
        parseToml(std.testing.allocator, "display_mode = \"other\"\n"),
    );
}

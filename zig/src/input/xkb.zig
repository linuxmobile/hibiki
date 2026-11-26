//! XKB keymap and modifier state backed by libxkbcommon.
const std = @import("std");
const keymap = @import("keymap.zig");

const evdev_offset: u32 = 8;
const mods_locked: u32 = 1 << 2;
const mods_effective: u32 = 1 << 3;

const c = struct {
    const Context = opaque {};
    const Keymap = opaque {};
    const State = opaque {};

    const RuleNames = extern struct {
        rules: ?[*:0]const u8,
        model: ?[*:0]const u8,
        layout: ?[*:0]const u8,
        variant: ?[*:0]const u8,
        options: ?[*:0]const u8,
    };

    extern "xkbcommon" fn xkb_context_new(flags: u32) ?*Context;
    extern "xkbcommon" fn xkb_context_unref(context: *Context) void;
    extern "xkbcommon" fn xkb_keymap_new_from_names(
        context: *Context,
        names: *const RuleNames,
        flags: u32,
    ) ?*Keymap;
    extern "xkbcommon" fn xkb_keymap_unref(keymap: *Keymap) void;
    extern "xkbcommon" fn xkb_state_new(keymap: *const Keymap) ?*State;
    extern "xkbcommon" fn xkb_state_unref(state: *State) void;
    extern "xkbcommon" fn xkb_state_update_key(state: *State, keycode: u32, direction: u32) c_int;
    extern "xkbcommon" fn xkb_state_update_mask(
        state: *State,
        depressed_mods: u32,
        latched_mods: u32,
        locked_mods: u32,
        depressed_layout: u32,
        latched_layout: u32,
        locked_layout: u32,
    ) void;
    extern "xkbcommon" fn xkb_state_serialize_mods(state: *State, components: u32) u32;
    extern "xkbcommon" fn xkb_state_key_get_one_sym(state: *State, keycode: u32) u32;
    extern "xkbcommon" fn xkb_keysym_to_utf8(
        keysym: u32,
        buffer: [*]u8,
        size: usize,
    ) c_int;
    extern "xkbcommon" fn xkb_state_mod_name_is_active(
        state: *State,
        name: [*:0]const u8,
        components: u32,
    ) c_int;
};

const LayoutNames = struct {
    layout: []const u8,
    variant: []const u8,
};

const LayoutEntry = struct {
    name: []const u8,
    layout: []const u8,
    variant: []const u8,
};

const layout_entries = [_]LayoutEntry{
    .{ .name = "Spanish (Latin American)", .layout = "latam", .variant = "" },
    .{ .name = "Spanish", .layout = "es", .variant = "" },
    .{ .name = "Spanish (Spain)", .layout = "es", .variant = "" },
    .{ .name = "Spanish (Dvorak)", .layout = "es", .variant = "dvorak" },
    .{ .name = "Spanish (Catalan)", .layout = "es", .variant = "cat" },
    .{ .name = "Spanish (Mexico)", .layout = "latam", .variant = "" },
    .{ .name = "Spanish (Argentina)", .layout = "latam", .variant = "" },
    .{ .name = "English (US)", .layout = "us", .variant = "" },
    .{ .name = "English", .layout = "us", .variant = "" },
    .{ .name = "US", .layout = "us", .variant = "" },
    .{ .name = "English (UK)", .layout = "gb", .variant = "" },
    .{ .name = "English (British)", .layout = "gb", .variant = "" },
    .{ .name = "British", .layout = "gb", .variant = "" },
    .{ .name = "English (Dvorak)", .layout = "us", .variant = "dvorak" },
    .{ .name = "English (Colemak)", .layout = "us", .variant = "colemak" },
    .{ .name = "English (intl)", .layout = "us", .variant = "intl" },
    .{ .name = "English (US, intl.)", .layout = "us", .variant = "intl" },
    .{ .name = "English (US, international)", .layout = "us", .variant = "intl" },
    .{ .name = "English (US, alt. intl.)", .layout = "us", .variant = "alt-intl" },
    .{ .name = "English (Macintosh)", .layout = "us", .variant = "mac" },
    .{ .name = "German", .layout = "de", .variant = "" },
    .{ .name = "German (Switzerland)", .layout = "ch", .variant = "de" },
    .{ .name = "German (Austria)", .layout = "at", .variant = "" },
    .{ .name = "German (Dvorak)", .layout = "de", .variant = "dvorak" },
    .{ .name = "German (Neo)", .layout = "de", .variant = "neo" },
    .{ .name = "French", .layout = "fr", .variant = "" },
    .{ .name = "French (Canada)", .layout = "ca", .variant = "fr" },
    .{ .name = "French (Belgium)", .layout = "be", .variant = "" },
    .{ .name = "French (Switzerland)", .layout = "ch", .variant = "fr" },
    .{ .name = "French (AZERTY)", .layout = "fr", .variant = "" },
    .{ .name = "French (Dvorak)", .layout = "fr", .variant = "dvorak" },
    .{ .name = "French (BEPO)", .layout = "fr", .variant = "bepo" },
    .{ .name = "Portuguese", .layout = "pt", .variant = "" },
    .{ .name = "Portuguese (Brazil)", .layout = "br", .variant = "" },
    .{ .name = "Portuguese (Portugal)", .layout = "pt", .variant = "" },
    .{ .name = "Brazilian", .layout = "br", .variant = "" },
    .{ .name = "Italian", .layout = "it", .variant = "" },
    .{ .name = "Italian (Macintosh)", .layout = "it", .variant = "mac" },
    .{ .name = "Swedish", .layout = "se", .variant = "" },
    .{ .name = "Norwegian", .layout = "no", .variant = "" },
    .{ .name = "Danish", .layout = "dk", .variant = "" },
    .{ .name = "Finnish", .layout = "fi", .variant = "" },
    .{ .name = "Icelandic", .layout = "is", .variant = "" },
    .{ .name = "Polish", .layout = "pl", .variant = "" },
    .{ .name = "Czech", .layout = "cz", .variant = "" },
    .{ .name = "Slovak", .layout = "sk", .variant = "" },
    .{ .name = "Hungarian", .layout = "hu", .variant = "" },
    .{ .name = "Romanian", .layout = "ro", .variant = "" },
    .{ .name = "Croatian", .layout = "hr", .variant = "" },
    .{ .name = "Serbian", .layout = "rs", .variant = "" },
    .{ .name = "Serbian (Latin)", .layout = "rs", .variant = "latin" },
    .{ .name = "Slovenian", .layout = "si", .variant = "" },
    .{ .name = "Bulgarian", .layout = "bg", .variant = "" },
    .{ .name = "Bulgarian (phonetic)", .layout = "bg", .variant = "phonetic" },
    .{ .name = "Russian", .layout = "ru", .variant = "" },
    .{ .name = "Russian (phonetic)", .layout = "ru", .variant = "phonetic" },
    .{ .name = "Ukrainian", .layout = "ua", .variant = "" },
    .{ .name = "Belarusian", .layout = "by", .variant = "" },
    .{ .name = "Greek", .layout = "gr", .variant = "" },
    .{ .name = "Turkish", .layout = "tr", .variant = "" },
    .{ .name = "Turkish (F)", .layout = "tr", .variant = "f" },
    .{ .name = "Arabic", .layout = "ara", .variant = "" },
    .{ .name = "Hebrew", .layout = "il", .variant = "" },
    .{ .name = "Japanese", .layout = "jp", .variant = "" },
    .{ .name = "Japanese (Kana)", .layout = "jp", .variant = "kana" },
    .{ .name = "Korean", .layout = "kr", .variant = "" },
    .{ .name = "Chinese", .layout = "cn", .variant = "" },
    .{ .name = "Thai", .layout = "th", .variant = "" },
    .{ .name = "Vietnamese", .layout = "vn", .variant = "" },
    .{ .name = "Hindi", .layout = "in", .variant = "" },
    .{ .name = "Indian", .layout = "in", .variant = "" },
    .{ .name = "Dutch", .layout = "nl", .variant = "" },
    .{ .name = "Dutch (Belgium)", .layout = "be", .variant = "" },
    .{ .name = "Esperanto", .layout = "epo", .variant = "" },
    .{ .name = "Irish", .layout = "ie", .variant = "" },
    .{ .name = "Estonian", .layout = "ee", .variant = "" },
    .{ .name = "Latvian", .layout = "lv", .variant = "" },
    .{ .name = "Lithuanian", .layout = "lt", .variant = "" },
};

const ParentEntry = struct {
    name: []const u8,
    layout: []const u8,
};

const parent_layouts = [_]ParentEntry{
    .{ .name = "spanish", .layout = "es" },
    .{ .name = "english", .layout = "us" },
    .{ .name = "german", .layout = "de" },
    .{ .name = "french", .layout = "fr" },
    .{ .name = "portuguese", .layout = "pt" },
    .{ .name = "italian", .layout = "it" },
    .{ .name = "russian", .layout = "ru" },
    .{ .name = "polish", .layout = "pl" },
    .{ .name = "dutch", .layout = "nl" },
    .{ .name = "swedish", .layout = "se" },
    .{ .name = "norwegian", .layout = "no" },
    .{ .name = "danish", .layout = "dk" },
    .{ .name = "finnish", .layout = "fi" },
    .{ .name = "japanese", .layout = "jp" },
    .{ .name = "korean", .layout = "kr" },
    .{ .name = "chinese", .layout = "cn" },
};

pub fn parseLayoutName(name: []const u8) LayoutNames {
    for (layout_entries) |entry| {
        if (std.mem.eql(u8, entry.name, name)) {
            return .{ .layout = entry.layout, .variant = entry.variant };
        }
    }

    for (layout_entries) |entry| {
        if (std.ascii.eqlIgnoreCase(entry.name, name)) {
            return .{ .layout = entry.layout, .variant = entry.variant };
        }
    }

    if (std.mem.indexOfScalar(u8, name, '(')) |paren_pos| {
        const base = std.mem.trim(u8, name[0..paren_pos], " \t\r\n");
        for (parent_layouts) |entry| {
            if (std.ascii.eqlIgnoreCase(entry.name, base)) {
                return .{ .layout = entry.layout, .variant = "" };
            }
        }
    }

    const trimmed = std.mem.trim(u8, name, " \t\r\n");
    if (trimmed.len <= 5) {
        var lowercase = true;
        for (trimmed) |byte| {
            if (!std.ascii.isLower(byte)) {
                lowercase = false;
                break;
            }
        }
        if (lowercase) return .{ .layout = trimmed, .variant = "" };
    }

    return .{ .layout = "us", .variant = "" };
}

fn duplicateSentinel(allocator: std.mem.Allocator, value: []const u8) ![:0]u8 {
    const copy = try allocator.allocSentinel(u8, value.len, 0);
    errdefer allocator.free(copy);
    @memcpy(copy, value);
    return copy;
}

fn ruleNames(layout: [:0]const u8, variant: [:0]const u8) c.RuleNames {
    return .{
        .rules = "",
        .model = "",
        .layout = layout,
        .variant = variant,
        .options = null,
    };
}

pub const XkbState = struct {
    allocator: std.mem.Allocator,
    context: *c.Context,
    keymap: *c.Keymap,
    state: *c.State,
    layout_name: [:0]u8,

    pub fn init(allocator: std.mem.Allocator, name: ?[]const u8) !XkbState {
        const context = c.xkb_context_new(0) orelse return error.XkbContextFailed;
        errdefer c.xkb_context_unref(context);

        const names = parseLayoutName(name orelse "");
        const owned_name = try duplicateSentinel(allocator, name orelse "default");
        errdefer allocator.free(owned_name);

        const layout = try duplicateSentinel(allocator, names.layout);
        defer allocator.free(layout);
        const variant = try duplicateSentinel(allocator, names.variant);
        defer allocator.free(variant);

        var keymap_ptr = c.xkb_keymap_new_from_names(context, &ruleNames(layout, variant), 0);
        if (keymap_ptr == null) {
            keymap_ptr = c.xkb_keymap_new_from_names(context, &ruleNames("", ""), 0);
        }
        const owned_keymap = keymap_ptr orelse return error.XkbKeymapFailed;
        errdefer c.xkb_keymap_unref(owned_keymap);

        const state = c.xkb_state_new(owned_keymap) orelse return error.XkbStateFailed;
        return .{
            .allocator = allocator,
            .context = context,
            .keymap = owned_keymap,
            .state = state,
            .layout_name = owned_name,
        };
    }

    pub fn deinit(self: *XkbState) void {
        c.xkb_state_unref(self.state);
        c.xkb_keymap_unref(self.keymap);
        c.xkb_context_unref(self.context);
        self.allocator.free(self.layout_name);
    }

    pub fn layoutName(self: *const XkbState) []const u8 {
        return self.layout_name;
    }

    pub fn setLayout(self: *XkbState, name: []const u8) !bool {
        const names = parseLayoutName(name);
        const owned_name = try duplicateSentinel(self.allocator, name);
        errdefer self.allocator.free(owned_name);

        const layout = try duplicateSentinel(self.allocator, names.layout);
        defer self.allocator.free(layout);
        const variant = try duplicateSentinel(self.allocator, names.variant);
        defer self.allocator.free(variant);

        const new_keymap = c.xkb_keymap_new_from_names(
            self.context,
            &ruleNames(layout, variant),
            0,
        ) orelse return false;
        errdefer c.xkb_keymap_unref(new_keymap);

        const state = c.xkb_state_new(new_keymap) orelse return false;
        errdefer c.xkb_state_unref(state);

        c.xkb_state_unref(self.state);
        c.xkb_keymap_unref(self.keymap);
        self.allocator.free(self.layout_name);
        self.keymap = new_keymap;
        self.state = state;
        self.layout_name = owned_name;
        return true;
    }

    pub fn updateKey(self: *XkbState, code: u16, pressed: bool) void {
        const keycode: u32 = @as(u32, code) + evdev_offset;
        const direction: u32 = if (pressed) 1 else 0;
        _ = c.xkb_state_update_key(self.state, keycode, direction);
    }

    pub fn resetModifiers(self: *XkbState) void {
        const locked = c.xkb_state_serialize_mods(self.state, mods_locked);
        c.xkb_state_update_mask(self.state, 0, 0, locked, 0, 0, 0);
    }

    pub fn keyGetOneSym(self: *const XkbState, code: u16) u32 {
        const keycode: u32 = @as(u32, code) + evdev_offset;
        return c.xkb_state_key_get_one_sym(self.state, keycode);
    }

    pub fn keyGetUtf8(self: *const XkbState, allocator: std.mem.Allocator, code: u16) !?[]u8 {
        var buffer: [8]u8 = undefined;
        const written = c.xkb_keysym_to_utf8(self.keyGetOneSym(code), &buffer, buffer.len);
        if (written <= 1) return null;
        const slice = buffer[0 .. @as(usize, @intCast(written)) - 1];
        return try allocator.dupe(u8, slice);
    }

    pub fn keyChar(self: *const XkbState, code: u16) ?u21 {
        var buffer: [8]u8 = undefined;
        const written = c.xkb_keysym_to_utf8(self.keyGetOneSym(code), &buffer, buffer.len);
        if (written <= 1) return null;
        const slice = buffer[0 .. @as(usize, @intCast(written)) - 1];
        if (slice.len != (std.unicode.utf8ByteSequenceLength(slice[0]) catch return null)) {
            return null;
        }
        return std.unicode.utf8Decode(slice) catch null;
    }

    pub fn isShiftActive(self: *const XkbState) bool {
        return self.modNameIsActive("Shift");
    }

    pub fn isCtrlActive(self: *const XkbState) bool {
        return self.modNameIsActive("Control");
    }

    pub fn isAltActive(self: *const XkbState) bool {
        return self.modNameIsActive("Mod1");
    }

    pub fn isSuperActive(self: *const XkbState) bool {
        return self.modNameIsActive("Mod4");
    }

    fn modNameIsActive(self: *const XkbState, name: [*:0]const u8) bool {
        return c.xkb_state_mod_name_is_active(self.state, name, mods_effective) != 0;
    }
};

test "parse layout names from the Rust mapping" {
    const latam = parseLayoutName("Spanish (Latin American)");
    try std.testing.expectEqualStrings("latam", latam.layout);
    try std.testing.expectEqualStrings("", latam.variant);

    const us = parseLayoutName("English (US)");
    try std.testing.expectEqualStrings("us", us.layout);

    const de = parseLayoutName("German");
    try std.testing.expectEqualStrings("de", de.layout);

    const ca = parseLayoutName("French (Canada)");
    try std.testing.expectEqualStrings("ca", ca.layout);
    try std.testing.expectEqualStrings("fr", ca.variant);
}

test "parse layout names falls back like Rust" {
    const unknown = parseLayoutName("Unknown Layout XYZ");
    try std.testing.expectEqualStrings("us", unknown.layout);

    const short = parseLayoutName("latam");
    try std.testing.expectEqualStrings("latam", short.layout);

    const cased = parseLayoutName("german (neo)");
    try std.testing.expectEqualStrings("de", cased.layout);
}

test "xkb state translates keys for the active layout" {
    var state = try XkbState.init(std.testing.allocator, "English (US)");
    defer state.deinit();

    try std.testing.expectEqualStrings("English (US)", state.layoutName());
    const a = (try state.keyGetUtf8(std.testing.allocator, keymap.key_a)).?;
    defer std.testing.allocator.free(a);
    try std.testing.expectEqualStrings("a", a);

    const one = (try state.keyGetUtf8(std.testing.allocator, keymap.key_1)).?;
    defer std.testing.allocator.free(one);
    try std.testing.expectEqualStrings("1", one);
}

test "xkb state tracks shift, ctrl and reset" {
    var state = try XkbState.init(std.testing.allocator, "English (US)");
    defer state.deinit();

    try std.testing.expect(!state.isShiftActive());
    state.updateKey(keymap.key_leftshift, true);
    try std.testing.expect(state.isShiftActive());
    try std.testing.expectEqual(@as(u21, 'A'), state.keyChar(keymap.key_a).?);
    try std.testing.expectEqual(@as(u21, '@'), state.keyChar(keymap.key_2).?);

    state.updateKey(keymap.key_leftshift, false);
    try std.testing.expect(!state.isShiftActive());

    state.updateKey(keymap.key_leftctrl, true);
    try std.testing.expect(state.isCtrlActive());
    try std.testing.expectEqual(@as(u21, 'c'), state.keyChar(keymap.key_c).?);

    state.resetModifiers();
    try std.testing.expect(!state.isShiftActive());
}

test "xkb state uses Spanish Latin American symbols" {
    var state = try XkbState.init(std.testing.allocator, "Spanish (Latin American)");
    defer state.deinit();

    state.updateKey(keymap.key_leftshift, true);
    try std.testing.expectEqual(@as(u21, '"'), state.keyChar(keymap.key_2).?);
    try std.testing.expectEqual(@as(u21, '#'), state.keyChar(keymap.key_3).?);
}

test "xkb state switches layouts" {
    var state = try XkbState.init(std.testing.allocator, "English (US)");
    defer state.deinit();

    try std.testing.expect(try state.setLayout("German"));
    try std.testing.expectEqualStrings("German", state.layoutName());
    try std.testing.expectEqual(@as(u21, 'y'), state.keyChar(keymap.key_z).?);
}

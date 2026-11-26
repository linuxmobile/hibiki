//! Compositor kinds and keyboard layout state shared by backends.
const std = @import("std");

pub const Compositor = enum {
    hyprland,
    sway,
    niri,
    umbriel,
    river,
    dwl,
    labwc,
    wayfire,
    unknown,

    pub fn supportsLayoutQuery(self: Compositor) bool {
        return switch (self) {
            .hyprland, .sway, .niri, .umbriel => true,
            else => false,
        };
    }

    pub fn supportsLayoutEvents(self: Compositor) bool {
        return switch (self) {
            .hyprland, .sway, .niri, .umbriel => true,
            else => false,
        };
    }

    pub fn detectionEnvVar(self: Compositor) ?[]const u8 {
        return switch (self) {
            .hyprland => "HYPRLAND_INSTANCE_SIGNATURE",
            .sway => "SWAYSOCK",
            .niri => "NIRI_SOCKET",
            .umbriel => "UMBRIEL_SOCKET",
            .wayfire => "WAYFIRE_SOCKET",
            else => null,
        };
    }

    pub fn displayName(self: Compositor) []const u8 {
        return switch (self) {
            .hyprland => "Hyprland",
            .sway => "Sway",
            .niri => "Niri",
            .umbriel => "Umbriel",
            .river => "River",
            .dwl => "dwl",
            .labwc => "Labwc",
            .wayfire => "Wayfire",
            .unknown => "Unknown",
        };
    }
};

pub const LayoutEvent = union(enum) {
    layout_switched: struct {
        name: []const u8,
        index: usize,
    },
    layouts_changed: struct {
        layouts: KeyboardLayouts,
    },

    pub fn deinit(self: *LayoutEvent, allocator: std.mem.Allocator) void {
        switch (self.*) {
            .layout_switched => |switched| allocator.free(switched.name),
            .layouts_changed => |*changed| changed.layouts.deinit(allocator),
        }
    }
};

pub const KeyboardLayouts = struct {
    names: std.ArrayList([]const u8) = .empty,
    current_idx: usize = 0,

    pub fn init() KeyboardLayouts {
        return .{};
    }

    pub fn deinit(self: *KeyboardLayouts, allocator: std.mem.Allocator) void {
        for (self.names.items) |name| allocator.free(name);
        self.names.deinit(allocator);
    }

    pub fn currentName(self: *const KeyboardLayouts) ?[]const u8 {
        if (self.current_idx >= self.names.items.len) return null;
        return self.names.items[self.current_idx];
    }

    pub fn isEmpty(self: *const KeyboardLayouts) bool {
        return self.names.items.len == 0;
    }

    pub fn len(self: *const KeyboardLayouts) usize {
        return self.names.items.len;
    }
};

pub fn layoutsFromJson(
    allocator: std.mem.Allocator,
    value: std.json.Value,
    index_key: []const u8,
) !KeyboardLayouts {
    var layouts = KeyboardLayouts.init();
    errdefer layouts.deinit(allocator);

    if (value != .object) return layouts;
    const names_value = value.object.get("names") orelse return layouts;
    if (names_value != .array) return layouts;
    for (names_value.array.items) |item| {
        if (item != .string) continue;
        try layouts.names.append(allocator, try allocator.dupe(u8, item.string));
    }

    const index_value = value.object.get(index_key) orelse return layouts;
    if (index_value == .integer and index_value.integer >= 0) {
        layouts.current_idx = @intCast(index_value.integer);
    }
    return layouts;
}

pub const DetectionEnv = struct {
    hyprland_instance: ?[]const u8 = null,
    sway_socket: ?[]const u8 = null,
    niri_socket: ?[]const u8 = null,
    niri_socket_path: ?[]const u8 = null,
    umbriel_socket: ?[]const u8 = null,
    wayfire_socket: ?[]const u8 = null,
    current_desktop: ?[]const u8 = null,
    xdg_runtime_dir: ?[]const u8 = null,
    wayland_display: ?[]const u8 = null,

    pub fn fromGlobal(environ: *const std.process.Environ.Map) DetectionEnv {
        return .{
            .hyprland_instance = globalEnvLookup(environ, "HYPRLAND_INSTANCE_SIGNATURE"),
            .sway_socket = globalEnvLookup(environ, "SWAYSOCK"),
            .niri_socket = globalEnvLookup(environ, "NIRI_SOCKET"),
            .niri_socket_path = globalEnvLookup(environ, "NIRI_SOCKET_PATH"),
            .umbriel_socket = globalEnvLookup(environ, "UMBRIEL_SOCKET"),
            .wayfire_socket = globalEnvLookup(environ, "WAYFIRE_SOCKET"),
            .current_desktop = globalEnvLookup(environ, "XDG_CURRENT_DESKTOP"),
            .xdg_runtime_dir = globalEnvLookup(environ, "XDG_RUNTIME_DIR"),
            .wayland_display = globalEnvLookup(environ, "WAYLAND_DISPLAY"),
        };
    }
};

fn globalEnvLookup(environ: *const std.process.Environ.Map, key: []const u8) ?[]const u8 {
    return environ.get(key);
}

fn containsAsciiIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0 or needle.len > haystack.len) return false;
    var start: usize = 0;
    while (start + needle.len <= haystack.len) : (start += 1) {
        var matched = true;
        for (needle, 0..) |char, offset| {
            if (std.ascii.toLower(haystack[start + offset]) != char) {
                matched = false;
                break;
            }
        }
        if (matched) return true;
    }
    return false;
}

pub fn detect(env: DetectionEnv) Compositor {
    if (env.hyprland_instance != null) return .hyprland;
    if (env.sway_socket != null) return .sway;
    if (env.niri_socket != null or env.niri_socket_path != null) return .niri;
    if (env.umbriel_socket != null) return .umbriel;
    if (env.wayfire_socket != null) return .wayfire;

    if (env.current_desktop) |desktop| {
        if (containsAsciiIgnoreCase(desktop, "river")) return .river;
        if (containsAsciiIgnoreCase(desktop, "dwl")) return .dwl;
        if (containsAsciiIgnoreCase(desktop, "labwc")) return .labwc;
        if (containsAsciiIgnoreCase(desktop, "hyprland")) return .hyprland;
        if (containsAsciiIgnoreCase(desktop, "sway")) return .sway;
        if (containsAsciiIgnoreCase(desktop, "niri")) return .niri;
        if (containsAsciiIgnoreCase(desktop, "umbriel")) return .umbriel;
    }

    return .unknown;
}

test "keyboard layouts default to empty" {
    var layouts = KeyboardLayouts.init();
    defer layouts.deinit(std.testing.allocator);
    try std.testing.expect(layouts.isEmpty());
    try std.testing.expectEqual(@as(usize, 0), layouts.len());
    try std.testing.expect(layouts.currentName() == null);
}

test "keyboard layouts track the current name" {
    var layouts = KeyboardLayouts.init();
    defer layouts.deinit(std.testing.allocator);
    try layouts.names.append(std.testing.allocator, try std.testing.allocator.dupe(u8, "English (US)"));
    try layouts.names.append(std.testing.allocator, try std.testing.allocator.dupe(u8, "German"));
    layouts.current_idx = 1;
    try std.testing.expect(!layouts.isEmpty());
    try std.testing.expectEqual(@as(usize, 2), layouts.len());
    try std.testing.expectEqualStrings("German", layouts.currentName().?);
}

test "compositor layout capabilities" {
    try std.testing.expect(Compositor.hyprland.supportsLayoutQuery());
    try std.testing.expect(Compositor.sway.supportsLayoutQuery());
    try std.testing.expect(Compositor.niri.supportsLayoutQuery());
    try std.testing.expect(Compositor.umbriel.supportsLayoutQuery());
    try std.testing.expect(!Compositor.river.supportsLayoutQuery());
    try std.testing.expect(!Compositor.unknown.supportsLayoutQuery());
    try std.testing.expect(Compositor.hyprland.supportsLayoutEvents());
    try std.testing.expect(!Compositor.river.supportsLayoutEvents());
}

test "compositor display names" {
    try std.testing.expectEqualStrings("Hyprland", Compositor.hyprland.displayName());
    try std.testing.expectEqualStrings("Sway", Compositor.sway.displayName());
    try std.testing.expectEqualStrings("Niri", Compositor.niri.displayName());
    try std.testing.expectEqualStrings("Umbriel", Compositor.umbriel.displayName());
    try std.testing.expectEqualStrings("Unknown", Compositor.unknown.displayName());
}

test "detect compositor from socket environment" {
    try std.testing.expectEqual(Compositor.hyprland, detect(.{ .hyprland_instance = "sig" }));
    try std.testing.expectEqual(Compositor.sway, detect(.{ .sway_socket = "/run/sway.sock" }));
    try std.testing.expectEqual(Compositor.niri, detect(.{ .niri_socket = "/run/niri.sock" }));
    try std.testing.expectEqual(Compositor.niri, detect(.{ .niri_socket_path = "/run/niri.sock" }));
    try std.testing.expectEqual(Compositor.umbriel, detect(.{ .umbriel_socket = "/run/umbriel.sock" }));
    try std.testing.expectEqual(Compositor.wayfire, detect(.{ .wayfire_socket = "/run/wayfire.sock" }));
}

test "detect compositor from desktop name" {
    try std.testing.expectEqual(Compositor.river, detect(.{ .current_desktop = "River:GNOME" }));
    try std.testing.expectEqual(Compositor.dwl, detect(.{ .current_desktop = "dwl" }));
    try std.testing.expectEqual(Compositor.labwc, detect(.{ .current_desktop = "LABWC" }));
    try std.testing.expectEqual(Compositor.hyprland, detect(.{ .current_desktop = "Hyprland" }));
    try std.testing.expectEqual(Compositor.sway, detect(.{ .current_desktop = "sway" }));
    try std.testing.expectEqual(Compositor.niri, detect(.{ .current_desktop = "niri" }));
    try std.testing.expectEqual(Compositor.umbriel, detect(.{ .current_desktop = "Umbriel" }));
    try std.testing.expectEqual(Compositor.unknown, detect(.{}));
}

test "socket environment wins over desktop name" {
    const env = DetectionEnv{
        .sway_socket = "/run/sway.sock",
        .current_desktop = "Hyprland",
    };
    try std.testing.expectEqual(Compositor.sway, detect(env));
}

test "build keyboard layouts from json value" {
    const source = "{\"names\":[\"us\",\"de\"],\"current_index\":1}";
    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, source, .{});
    defer parsed.deinit();

    var layouts = try layoutsFromJson(std.testing.allocator, parsed.value, "current_index");
    defer layouts.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 2), layouts.len());
    try std.testing.expectEqualStrings("de", layouts.currentName().?);
}

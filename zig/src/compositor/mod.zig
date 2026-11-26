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

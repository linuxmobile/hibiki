//! Compositor layout cache and switching behavior.
const std = @import("std");
const mod = @import("../compositor/mod.zig");
const hyprland = @import("../compositor/hyprland.zig");
const XkbState = @import("xkb.zig").XkbState;

pub const KeyboardLayouts = mod.KeyboardLayouts;
pub const LayoutEvent = mod.LayoutEvent;

pub const Manager = struct {
    allocator: std.mem.Allocator,
    layouts: KeyboardLayouts = .init(),

    pub fn init(allocator: std.mem.Allocator) Manager {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Manager) void {
        self.layouts.deinit(self.allocator);
    }

    pub fn currentName(self: *const Manager) ?[]const u8 {
        return self.layouts.currentName();
    }

    pub fn currentIndex(self: *const Manager) usize {
        return self.layouts.current_idx;
    }

    pub fn replaceLayouts(self: *Manager, layouts: KeyboardLayouts) void {
        self.layouts.deinit(self.allocator);
        self.layouts = layouts;
    }

    pub fn switchTo(self: *Manager, name: []const u8) !bool {
        const changed = self.indexOf(name) == null or
            self.layouts.current_idx != self.indexOf(name).?;
        if (!changed) return false;

        var index = self.indexOf(name);
        if (index == null) {
            index = try self.appendName(name);
        }
        self.layouts.current_idx = index.?;
        return true;
    }

    pub fn switchXkb(self: *const Manager, xkb: *XkbState) !bool {
        const name = self.currentName() orelse return false;
        return try xkb.setLayout(name);
    }

    pub fn applyEvent(self: *Manager, event: LayoutEvent) !bool {
        switch (event) {
            .layout_switched => |switched| {
                defer self.allocator.free(switched.name);
                return try self.switchTo(switched.name);
            },
            .layouts_changed => |changed| {
                self.replaceLayouts(changed.layouts);
                return true;
            },
        }
    }

    fn indexOf(self: *const Manager, name: []const u8) ?usize {
        for (self.layouts.names.items, 0..) |candidate, index| {
            if (std.mem.eql(u8, candidate, name)) return index;
        }
        return null;
    }

    fn appendName(self: *Manager, name: []const u8) !usize {
        const owned = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(owned);
        try self.layouts.names.append(self.allocator, owned);
        return self.layouts.names.items.len - 1;
    }
};

pub fn parseHyprlandSwitch(
    allocator: std.mem.Allocator,
    line: []const u8,
) !?[]u8 {
    const parts = hyprland.HyprlandParser.parseEvent(line) orelse return null;
    if (!hyprland.HyprlandParser.isLayoutEvent(parts[0])) return null;
    const layout = hyprland.HyprlandParser.parseLayoutEvent(parts[1]) orelse return null;
    if (layout[1].len == 0) return null;
    return try allocator.dupe(u8, layout[1]);
}

test "layout manager starts empty" {
    var manager = Manager.init(std.testing.allocator);
    defer manager.deinit();

    try std.testing.expect(manager.currentName() == null);
    try std.testing.expectEqual(@as(usize, 0), manager.currentIndex());
}

test "switching to a layout appends it once and updates the index" {
    var manager = Manager.init(std.testing.allocator);
    defer manager.deinit();

    try std.testing.expect(try manager.switchTo("English (US)"));
    try std.testing.expectEqual(@as(usize, 0), manager.currentIndex());
    try std.testing.expect(!try manager.switchTo("English (US)"));
    try std.testing.expectEqual(@as(usize, 1), manager.layouts.len());

    try std.testing.expect(try manager.switchTo("German"));
    try std.testing.expectEqual(@as(usize, 1), manager.currentIndex());
    try std.testing.expectEqualStrings("German", manager.currentName().?);
    try std.testing.expectEqual(@as(usize, 2), manager.layouts.len());

    try std.testing.expect(try manager.switchTo("English (US)"));
    try std.testing.expectEqual(@as(usize, 0), manager.currentIndex());
    try std.testing.expectEqual(@as(usize, 2), manager.layouts.len());
}

test "applying a switched event owns its name" {
    var manager = Manager.init(std.testing.allocator);
    defer manager.deinit();

    const name = try std.testing.allocator.dupe(u8, "Spanish (Latin American)");
    const event = LayoutEvent{ .layout_switched = .{ .name = name, .index = 3 } };
    try std.testing.expect(try manager.applyEvent(event));
    try std.testing.expectEqualStrings("Spanish (Latin American)", manager.currentName().?);
    try std.testing.expectEqual(@as(usize, 0), manager.currentIndex());
}

test "applying a layouts event replaces the cache" {
    var layouts = KeyboardLayouts.init();
    try layouts.names.append(std.testing.allocator, try std.testing.allocator.dupe(u8, "German"));
    layouts.current_idx = 0;

    var manager = Manager.init(std.testing.allocator);
    defer manager.deinit();
    try std.testing.expect(try manager.switchTo("English (US)"));

    const event = LayoutEvent{ .layouts_changed = .{ .layouts = layouts } };
    try std.testing.expect(try manager.applyEvent(event));
    try std.testing.expectEqual(@as(usize, 1), manager.layouts.len());
    try std.testing.expectEqualStrings("German", manager.currentName().?);
}

test "layout switches update XKB state" {
    var manager = Manager.init(std.testing.allocator);
    defer manager.deinit();
    var xkb = try XkbState.init(std.testing.allocator, "English (US)");
    defer xkb.deinit();

    try std.testing.expect(!try manager.switchXkb(&xkb));

    try std.testing.expect(try manager.switchTo("German"));
    try std.testing.expect(try manager.switchXkb(&xkb));
    try std.testing.expectEqual(@as(u21, 'y'), xkb.keyChar(@import("keymap.zig").key_z).?);
}

test "parse Hyprland layout switch lines" {
    const name = (try parseHyprlandSwitch(
        std.testing.allocator,
        "activelayout>>keyboard1,Spanish (Latin American)",
    )).?;
    defer std.testing.allocator.free(name);
    try std.testing.expectEqualStrings("Spanish (Latin American)", name);

    try std.testing.expect(try parseHyprlandSwitch(
        std.testing.allocator,
        "workspace>>1",
    ) == null);
}

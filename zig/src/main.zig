//! Hibiki native application entry point.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const combo = @import("input/combo.zig");
const config = @import("domain/config.zig");
const bubble_model = @import("ui/bubble_model.zig");
const settings_model = @import("ui/settings_model.zig");

const AppState = struct {
    allocator: std.mem.Allocator,
    config: config.KeystrokeConfig,
    tracker: combo.Tracker = combo.Tracker.init(.{}),
    show_settings: bool = false,

    fn init(allocator: std.mem.Allocator) !AppState {
        return .{
            .allocator = allocator,
            .config = try config.KeystrokeConfig.init(allocator),
        };
    }

    fn deinit(self: *AppState) void {
        self.config.deinit(self.allocator);
    }

    fn view(self: *AppState, c: *ui.Context) void {
        ui.column(c, .{
            .width = .fill,
            .height = .fill,
            .align_items = .center,
            .justify = .center,
            .gap = 8,
        });
        defer ui.end(c);

        const allocator = c.alloc();
        if (self.show_settings) {
            self.renderSettings(c);
            return;
        }

        const entries = self.tracker.displayed();
        if (ui.button(c, "Preferences", .{}).clicked) self.show_settings = true;
        if (entries.len == 0) {
            ui.text(c, "Hibiki", .{ .size = 32, .weight = .semibold });
            return;
        }

        for (0..entries.len) |index| {
            const label = bubble_model.comboLabel(allocator, &self.tracker, index) catch continue;
            defer allocator.free(label);
            ui.card(c, .{
                .padding = .{ .top = 8, .right = 12, .bottom = 8, .left = 12 },
                .background = c.theme.surface,
                .radius = 10,
            });
            ui.text(c, label, .{
                .size = 20,
                .weight = .semibold,
                .color = c.theme.text,
            });
            ui.end(c);
        }
    }

    fn renderSettings(self: *AppState, c: *ui.Context) void {
        ui.column(c, .{ .width = .fill, .height = .fill, .gap = 8, .padding = .{ .top = 24 } });
        defer ui.end(c);

        ui.text(c, "Preferences", .{ .size = 28, .weight = .semibold });
        for (settings_model.fields) |field| {
            if (field.kind != .boolean) continue;
            const enabled = self.boolSetting(field.key);
            const label = std.fmt.allocPrint(
                c.alloc(),
                "{s}: {s}",
                .{ field.label, if (enabled) "On" else "Off" },
            ) catch continue;
            defer c.alloc().free(label);
            if (ui.button(c, label, .{}).clicked) {
                _ = settings_model.applyBool(&self.config, field.key, !enabled);
            }
        }
        if (ui.button(c, "Done", .{ .variant = .primary }).clicked) self.show_settings = false;
    }

    fn boolSetting(self: *const AppState, key: []const u8) bool {
        if (std.mem.eql(u8, key, "combine_modifier_keys")) return self.config.combine_modifier_keys;
        if (std.mem.eql(u8, key, "separate_duplicate_keys")) return self.config.separate_duplicate_keys;
        if (std.mem.eql(u8, key, "unify_words")) return self.config.unify_words;
        if (std.mem.eql(u8, key, "backspace_edits_word")) return self.config.backspace_edits_word;
        if (std.mem.eql(u8, key, "sound_enabled")) return self.config.sound.enabled;
        return false;
    }
};

pub fn main(init: std.process.Init) !void {
    var state = try AppState.init(init.gpa);
    defer state.deinit();
    const app = try nanoui.App.create(init, .{ .name = "Hibiki" });
    defer app.destroy();
    _ = try app.newWindow(.{
        .title = "Hibiki",
        .width = 900,
        .height = 480,
        .content = .{ .view = .init(&state, AppState.view) },
    });
    try app.run();
}

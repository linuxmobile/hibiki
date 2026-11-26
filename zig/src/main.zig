//! Hibiki native application entry point.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const combo = @import("input/combo.zig");
const bubble_model = @import("ui/bubble_model.zig");

const AppState = struct {
    tracker: combo.Tracker = combo.Tracker.init(.{}),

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
        const entries = self.tracker.displayed();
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
};

pub fn main(init: std.process.Init) !void {
    var state: AppState = .{};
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

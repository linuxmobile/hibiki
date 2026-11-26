//! Hibiki native application entry point.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;

const AppState = struct {
    fn view(_: *AppState, c: *ui.Context) void {
        ui.column(c, .{
            .width = .fill,
            .height = .fill,
            .align_items = .center,
            .justify = .center,
            .gap = 8,
        });
        defer ui.end(c);
        ui.text(c, "Hibiki", .{ .size = 32, .weight = .semibold });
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

//! Hibiki native application entry point.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const combo = @import("input/combo.zig");
const config = @import("domain/config.zig");
const bubble_model = @import("ui/bubble_model.zig");
const settings_model = @import("ui/settings_model.zig");
const mode_model = @import("ui/mode.zig");
const routing = @import("services/routing.zig");
const app_runtime = @import("app_runtime.zig");
const evdev = @import("input/evdev.zig");
const XkbState = @import("input/xkb.zig").XkbState;
const compositor_mod = @import("compositor/mod.zig");

const AppState = struct {
    allocator: std.mem.Allocator,
    config: config.KeystrokeConfig,
    runtime: app_runtime.Runtime,
    xkb: XkbState,
    router: routing.Engine = .{},
    mode: mode_model.ModeController = .{},
    compositor: compositor_mod.Compositor = .unknown,
    bubbles: mode_model.BubbleController,
    signals: std.ArrayList(evdev.KeySignal) = .empty,
    tracker: combo.Tracker = combo.Tracker.init(.{}),
    show_settings: bool = false,

    fn init(allocator: std.mem.Allocator, io: std.Io, environ: *const std.process.Environ.Map) !AppState {
        var value = try config.KeystrokeConfig.init(allocator);
        errdefer value.deinit(allocator);

        var router = routing.Engine{};
        router.updateConfig(.{
            .capture = value.keystroke_hotkey,
            .focus = value.bubble.hotkey,
            .pause = value.pause_hotkey,
            .toggle_focus = value.toggle_focus_hotkey,
            .toggle_mode = value.toggle_mode_hotkey,
        });

        var runtime = try app_runtime.Runtime.start(allocator, io, value.all_keyboards);
        errdefer runtime.deinit();
        const xkb = try XkbState.init(allocator, value.keyboard_layout);

        return .{
            .allocator = allocator,
            .config = value,
            .runtime = runtime,
            .xkb = xkb,
            .router = router,
            .compositor = compositor_mod.detect(compositor_mod.DetectionEnv.fromGlobal(environ)),
            .bubbles = mode_model.BubbleController.init(value.display_timeout_ms),
        };
    }

    fn deinit(self: *AppState) void {
        self.signals.deinit(self.allocator);
        self.xkb.deinit();
        self.runtime.deinit();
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
        self.runtime.drain(&self.signals) catch {};
        for (self.signals.items) |signal| {
            const now_ns: u128 = @intFromFloat(c.time * std.time.ns_per_s);
            self.processSignal(signal, now_ns);
        }
        const pending = self.signals.items.len;
        self.signals.clearRetainingCapacity();
        if (pending > 0 or self.tracker.displayed().len > 0) c.frameIn(0.05);

        if (self.show_settings) {
            self.renderSettings(c);
            return;
        }

        const entries = self.tracker.displayed();
        if (ui.button(c, "Preferences", .{}).clicked) self.show_settings = true;
        if (entries.len == 0) {
            ui.text(c, "Hibiki", .{ .size = 32, .weight = .semibold });
            ui.text(c, self.compositor.displayName(), .{ .size = 14, .color = c.theme.muted });
            return;
        }

        if (self.mode.mode == .bubble) {
            for (self.bubbles.entries()) |bubble| {
                ui.text(c, bubble.textSlice(), .{ .size = 20, .color = c.theme.text });
            }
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

    fn processSignal(self: *AppState, signal: evdev.KeySignal, now_ns: u128) void {
        const pressed = signal.kind == .pressed;
        if (pressed and !signal.is_repeat) {
            self.xkb.updateKey(signal.code, true);
        } else if (!pressed) {
            self.xkb.updateKey(signal.code, false);
        }

        const result = self.router.process(.{
            .code = signal.code,
            .pressed = pressed,
            .enable_focus_toggle = self.config.toggle_focus_hotkey.len > 0,
            .mode = self.mode.mode,
        });
        switch (result) {
            .switch_mode => |target| {
                _ = self.mode.switchTo(target);
                self.router.resetHotkeyState();
            },
            .state_changed => {},
            .ignored => {},
            .dispatch => {
                if (self.mode.mode == .bubble) {
                    if (pressed) {
                        self.bubbles.processKey(&self.xkb, signal.code, signal.is_repeat, now_ns);
                    } else {
                        self.bubbles.processRelease(&self.xkb, signal.code);
                    }
                } else if (pressed) {
                    self.tracker.addKey(.{
                        .code = signal.code,
                        .is_repeat = signal.is_repeat,
                        .now_ns = now_ns,
                    });
                } else {
                    self.tracker.releaseKey(.{ .code = signal.code, .now_ns = now_ns });
                }
            },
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
    var state = try AppState.init(init.gpa, init.io, init.environ_map);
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

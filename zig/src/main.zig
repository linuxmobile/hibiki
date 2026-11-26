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
const settings_service = @import("services/settings.zig");
const tray_mod = @import("services/tray.zig");
const single_instance = @import("services/single_instance.zig");
const cli = @import("cli.zig");
const daemon = @import("daemon.zig");
const theme_mod = @import("ui/icons.zig");

fn configDirectory(allocator: std.mem.Allocator) ![]u8 {
    if (std.c.getenv("XDG_CONFIG_HOME")) |base| {
        return std.fs.path.join(allocator, &.{ std.mem.span(base), "hibiki" });
    }
    const home = std.c.getenv("HOME") orelse return error.HomeNotFound;
    return std.fs.path.join(allocator, &.{ std.mem.span(home), ".config", "hibiki" });
}

fn themeFrom(cfg: *const config.KeystrokeConfig) theme_mod.Theme {
    if (std.mem.eql(u8, cfg.keystroke_theme, "light")) return .light;
    return .dark;
}

fn wakeContext(ctx: *anyopaque) void {
    const context: *const ui.Context = @ptrCast(@alignCast(ctx));
    context.requestFrameFromAnyThread();
}

fn drainOnMain(ctx: ?*anyopaque) callconv(.c) void {
    const state: *AppState = @ptrCast(@alignCast(ctx orelse return));
    state.drainActions();
}

fn wakeMain(ctx: *anyopaque) void {
    _ = nanoui.App.onMain(ctx, drainOnMain);
}

const AppState = struct {
    allocator: std.mem.Allocator,
    config: config.KeystrokeConfig,
    repository: settings_service.Repository,
    runtime: *app_runtime.Runtime,
    xkb: XkbState,
    router: routing.Engine = .{},
    mode: mode_model.ModeController = .{},
    compositor: compositor_mod.Compositor = .unknown,
    bubbles: mode_model.BubbleController,
    signals: std.ArrayList(evdev.KeySignal) = .empty,
    tracker: combo.Tracker = combo.Tracker.init(.{}),
    show_settings: bool = false,
    actions: *tray_mod.ActionQueue,
    app: ?*nanoui.App = null,
    window: ?*nanoui.Window = null,
    tray: ?*nanoui.Tray = null,
    service: ?*single_instance.Service = null,
    paused: bool = false,
    theme: theme_mod.Theme = .dark,

    fn init(
        allocator: std.mem.Allocator,
        io: std.Io,
        environ: *const std.process.Environ.Map,
        actions: *tray_mod.ActionQueue,
    ) !AppState {
        const directory = try configDirectory(allocator);
        defer allocator.free(directory);
        var repository = try settings_service.Repository.init(allocator, io, directory);
        errdefer repository.deinit();
        var value = repository.load() catch try config.KeystrokeConfig.init(allocator);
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
        errdefer {
            runtime.deinit();
            allocator.destroy(runtime);
        }
        const xkb = try XkbState.init(allocator, value.keyboard_layout);

        return .{
            .allocator = allocator,
            .config = value,
            .repository = repository,
            .runtime = runtime,
            .xkb = xkb,
            .router = router,
            .compositor = compositor_mod.detect(compositor_mod.DetectionEnv.fromGlobal(environ)),
            .bubbles = mode_model.BubbleController.init(value.display_timeout_ms),
            .actions = actions,
            .theme = themeFrom(&value),
        };
    }

    fn deinit(self: *AppState) void {
        self.signals.deinit(self.allocator);
        self.xkb.deinit();
        self.runtime.deinit();
        self.allocator.destroy(self.runtime);
        self.config.deinit(self.allocator);
        self.repository.deinit();
    }

    fn ensureWindow(self: *AppState) !void {
        if (self.window != null) return;
        const app = self.app orelse return error.NoApp;
        self.window = try app.newWindow(.{
            .title = "Hibiki",
            .width = 900,
            .height = 480,
            .content = .{ .view = .init(self, AppState.view) },
        });
    }

    fn trayMenu(self: *AppState) [9]nanoui.MenuItem {
        const click = nanoui.MenuClick.of(self, AppState.onTrayClick);
        return .{
            .{ .label = "Keystroke Mode", .id = "keystroke-mode", .click = click },
            .{ .label = "Bubble Mode", .id = "bubble-mode", .click = click },
            .{ .label = "Toggle Sounds", .id = "toggle-sounds", .click = click },
            .{ .label = "Toggle Visualizer", .id = "toggle-visualizer", .click = click },
            .{ .is_separator = true },
            .{ .label = "Settings", .id = "settings", .click = click },
            .{ .label = if (self.paused) "Resume" else "Pause", .id = "pause", .click = click },
            .{ .is_separator = true },
            .{ .label = "Quit", .id = "quit", .click = click },
        };
    }

    fn onTrayClick(self: *AppState, item: *nanoui.menu.Item) void {
        if (tray_mod.actionForId(item.id)) |action| self.handleAction(action);
    }

    fn onTrayIconClick(ctx: *anyopaque, _: *nanoui.Tray) void {
        const self: *AppState = @ptrCast(@alignCast(ctx));
        self.ensureWindow() catch {};
    }

    fn refreshTray(self: *AppState) void {
        const icon = self.tray orelse return;
        self.theme = themeFrom(&self.config);
        const tip = tray_mod.tooltip(self.allocator, self.paused) catch return;
        defer self.allocator.free(tip);
        icon.setTooltip(tip);
        const pixels = tray_mod.iconPixels(self.allocator, self.theme) catch return;
        defer self.allocator.free(pixels);
        icon.setImage(pixels, tray_mod.icon_size, tray_mod.icon_size, 1.0, false);
        const menu = self.trayMenu();
        icon.updateMenu(&menu) catch {};
    }

    fn drainActions(self: *AppState) void {
        var pending: std.ArrayList(tray_mod.AppAction) = .empty;
        defer pending.deinit(self.allocator);
        self.actions.drain(&pending) catch return;
        for (pending.items) |action| self.handleAction(action);
    }

    fn handleAction(self: *AppState, action: tray_mod.AppAction) void {
        switch (action) {
            .show_launcher => {
                self.show_settings = false;
                self.ensureWindow() catch {};
            },
            .keystroke_mode => _ = self.mode.switchTo(.keystroke),
            .bubble_mode => _ = self.mode.switchTo(.bubble),
            .toggle_mode => _ = self.mode.toggle(),
            .toggle_sound => {
                self.config.sound.enabled = !self.config.sound.enabled;
                self.repository.save(&self.config) catch {};
            },
            .toggle_visual => {
                self.config.show_visual = !self.config.show_visual;
                self.repository.save(&self.config) catch {};
                if (!self.config.show_visual) self.bubbles.reset();
            },
            .open_settings => {
                self.show_settings = true;
                self.ensureWindow() catch {};
            },
            .toggle_pause => {
                self.paused = self.router.toggleCapture() == .paused;
                self.refreshTray();
            },
            .quit => if (self.app) |app| app.quit(),
        }
    }

    fn view(self: *AppState, c: *ui.Context) void {
        if (self.service) |service| {
            service.setWaker(.{ .ctx = @ptrCast(c), .wake = wakeContext });
        }
        self.drainActions();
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
        if (ui.button(c, "Done", .{ .variant = .primary }).clicked) {
            self.show_settings = false;
            self.repository.save(&self.config) catch {};
            self.refreshTray();
        }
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
    var arena = std.heap.ArenaAllocator.init(init.gpa);
    defer arena.deinit();
    const scratch = arena.allocator();
    const args = try init.minimal.args.toSlice(scratch);
    const parsed = cli.parse(args);
    const stdout = std.Io.File.stdout();

    if (parsed.help) {
        try stdout.writeStreamingAll(init.io, cli.help_text);
        return;
    }
    if (parsed.version) {
        try stdout.writeStreamingAll(init.io, "hibiki " ++ cli.version ++ "\n");
        return;
    }
    if (parsed.daemon) {
        try daemon.detach(init.gpa, args);
        return;
    }

    var actions = tray_mod.ActionQueue.init(init.gpa);
    defer actions.deinit();

    var inbound: ?*single_instance.Service = null;
    if (single_instance.Service.spawn(init.gpa, &actions)) |service| {
        inbound = service;
    } else |err| switch (err) {
        error.NameOwned => {
            _ = try single_instance.forward(scratch, args[1..]);
            return;
        },
        else => {},
    }

    var state = try AppState.init(init.gpa, init.io, init.environ_map, &actions);
    defer state.deinit();
    state.service = inbound;
    for (parsed.actionSlice()) |action| try actions.push(action);

    const app = try nanoui.App.create(init, .{ .name = "Hibiki" });
    state.app = app;
    defer app.destroy();
    defer {
        if (inbound) |service| {
            service.deinit();
            inbound = null;
            state.service = null;
        }
    }

    const tip = tray_mod.tooltip(init.gpa, false) catch null;
    defer if (tip) |text| init.gpa.free(text);
    const menu = state.trayMenu();
    state.tray = app.newTray(.{
        .title = "Hibiki",
        .tooltip = tip orelse "Hibiki Visualizer - Running",
        .menu = &menu,
        .on_click = .{ .ctx = @ptrCast(&state), .func = &AppState.onTrayIconClick },
    }) catch null;
    state.refreshTray();

    if (parsed.no_ui) {
        if (inbound) |service| service.setWaker(.{ .ctx = @ptrCast(&state), .wake = wakeMain });
    }
    if (!parsed.no_ui) try state.ensureWindow();
    try app.run();
}

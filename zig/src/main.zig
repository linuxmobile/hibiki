//! Hibiki native application entry point.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const combo = @import("input/combo.zig");
const config = @import("domain/config.zig");
const settings_view = @import("ui/settings_view.zig");
const mode_model = @import("ui/mode.zig");
const overlay = @import("ui/overlay.zig");
const keystroke_pills = @import("ui/keystroke_pills.zig");
const gtk_theme = @import("ui/gtk_theme.zig");
const launcher = @import("ui/launcher.zig");
const launcher_view = @import("ui/launcher_view.zig");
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

fn windowTheme(cfg: *const config.KeystrokeConfig) ui.Theme {
    var theme = if (themeFrom(cfg) == .dark) ui.Theme.dark_theme else ui.Theme.light;
    theme.font = cfg.font_family;
    theme.mono_font = cfg.font_family;
    return theme;
}

fn drainOnMain(ctx: ?*anyopaque) callconv(.c) void {
    const state: *AppState = @ptrCast(@alignCast(ctx orelse return));
    state.drainActions();
    state.pumpInput();
}

fn wakeMain(ctx: *anyopaque) void {
    _ = nanoui.App.onMain(ctx, drainOnMain);
}

fn gtkColor(rgb: [3]u8) ui.Color {
    return .{
        .r = @as(f32, @floatFromInt(rgb[0])) / 255,
        .g = @as(f32, @floatFromInt(rgb[1])) / 255,
        .b = @as(f32, @floatFromInt(rgb[2])) / 255,
    };
}

fn nowNs(io: std.Io) u128 {
    return @as(u128, @intCast(std.Io.Timestamp.now(io, .awake).nanoseconds));
}

fn syncExpired(ctx: ?*anyopaque) callconv(.c) void {
    const state: *AppState = @ptrCast(@alignCast(ctx orelse return));
    state.syncOverlays(nowNs(state.io));
}

fn windowClosed(ctx: *anyopaque, _: *nanoui.Window) void {
    const state: *AppState = @ptrCast(@alignCast(ctx));
    state.window = null;
    state.syncOverlays(nowNs(state.io));
}

fn setWindowVisible(window: *nanoui.Window, visible: bool) void {
    if (window.isVisible() == visible) return;
    if (visible) window.show() else window.hide();
}

fn requestWindowFrame(window: *nanoui.Window) void {
    if (window.surface) |surface| surface.requestFrame();
}

const AppState = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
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
    settings_view: settings_view.View = .{},
    app: ?*nanoui.App = null,
    window: ?*nanoui.Window = null,
    keystroke_window: ?*nanoui.Window = null,
    bubble_window: ?*nanoui.Window = null,
    keystroke_geometry: overlay.Geometry = .{},
    bubble_geometry: overlay.Geometry = .{},
    gtk_shell: ?ui.Color = null,
    gtk_ink: ?ui.Color = null,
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
            .io = io,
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
        self.settings_view.deinit();
        self.xkb.deinit();
        self.runtime.deinit();
        self.allocator.destroy(self.runtime);
        self.config.deinit(self.allocator);
        self.repository.deinit();
    }

    fn ensureWindow(self: *AppState) !void {
        if (self.window) |window| {
            window.show();
        } else {
            const app = self.app orelse return error.NoApp;
            self.window = try app.newWindow(.{
                .title = "Hibiki",
                .width = 900,
                .height = 975,
                .theme = windowTheme(&self.config),
                .on_close = .{ .ctx = @ptrCast(self), .func = &windowClosed },
                .content = .{ .view = .init(self, AppState.view) },
            });
        }
        self.syncOverlays(nowNs(self.io));
    }

    fn ensureOverlayWindows(self: *AppState) !void {
        const app = self.app orelse return error.NoApp;
        if (self.keystroke_window == null) {
            const geometry = overlay.Geometry.fromPosition(self.config.position, self.config.margin);
            self.keystroke_geometry = geometry;
            self.keystroke_window = try app.newWindow(.{
                .title = "Hibiki Keystrokes",
                .width = 900,
                .height = 140,
                .min_width = 1,
                .min_height = 1,
                .decorations = false,
                .resizable = false,
                .transparent = true,
                .visible = false,
                .theme = windowTheme(&self.config),
                .skip_taskbar = true,
                .layer_shell = .{
                    .layer = .overlay,
                    .namespace = "hibiki",
                    .keyboard = .none,
                    .anchor_top = geometry.anchor_top,
                    .anchor_right = geometry.anchor_right,
                    .anchor_bottom = geometry.anchor_bottom,
                    .anchor_left = geometry.anchor_left,
                    .margin_top = geometry.margin_top,
                    .margin_right = geometry.margin_right,
                    .margin_bottom = geometry.margin_bottom,
                    .margin_left = geometry.margin_left,
                    .exclusive_zone = 0,
                },
                .content = .{ .view = .init(self, AppState.keystrokeView) },
            });
        }
        if (self.bubble_window == null) {
            const geometry = overlay.Geometry.fromPosition(self.config.bubble.position, self.config.margin);
            self.bubble_geometry = geometry;
            self.bubble_window = try app.newWindow(.{
                .title = "Hibiki Bubbles",
                .width = 560,
                .height = 360,
                .min_width = 1,
                .min_height = 1,
                .decorations = false,
                .resizable = false,
                .transparent = true,
                .visible = false,
                .theme = windowTheme(&self.config),
                .skip_taskbar = true,
                .layer_shell = .{
                    .layer = .overlay,
                    .namespace = "hibiki-bubble",
                    .keyboard = .none,
                    .anchor_top = geometry.anchor_top,
                    .anchor_right = geometry.anchor_right,
                    .anchor_bottom = geometry.anchor_bottom,
                    .anchor_left = geometry.anchor_left,
                    .margin_top = geometry.margin_top,
                    .margin_right = geometry.margin_right,
                    .margin_bottom = geometry.margin_bottom,
                    .margin_left = geometry.margin_left,
                    .exclusive_zone = 0,
                },
                .content = .{ .view = .init(self, AppState.bubbleView) },
            });
        }
    }

    fn reloadOverlays(self: *AppState) !void {
        const keystroke = overlay.Geometry.fromPosition(self.config.position, self.config.margin);
        const bubble = overlay.Geometry.fromPosition(self.config.bubble.position, self.config.margin);
        if (self.keystroke_window) |window| {
            if (!self.keystroke_geometry.eql(keystroke)) {
                window.close();
                self.keystroke_window = null;
            }
        }
        if (self.bubble_window) |window| {
            if (!self.bubble_geometry.eql(bubble)) {
                window.close();
                self.bubble_window = null;
            }
        }
        try self.ensureOverlayWindows();
        self.syncOverlays(nowNs(self.io));
    }

    fn onLauncherAction(ctx: *anyopaque, action: launcher.LauncherAction) void {
        const self: *AppState = @ptrCast(@alignCast(ctx));
        switch (action) {
            .keystroke_mode => self.selectMode(.keystroke),
            .bubble_mode => self.selectMode(.bubble),
            .settings => self.show_settings = true,
        }
    }

    fn selectMode(self: *AppState, mode: config.DisplayMode) void {
        _ = self.mode.switchTo(mode);
        self.show_settings = false;
        if (self.window) |window| window.hide();
        self.syncOverlays(nowNs(self.io));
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
            .keystroke_mode => self.selectMode(.keystroke),
            .bubble_mode => self.selectMode(.bubble),
            .toggle_mode => self.selectMode(self.mode.toggle()),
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
        settings_view.applyTheme(c, self.config.keystroke_theme);
        self.drainActions();
        ui.column(c, .{
            .width = .fill,
            .height = .fill,
            .align_items = .center,
            .justify = .center,
            .gap = 8,
        });
        defer ui.end(c);

        if (self.show_settings) {
            self.renderSettings(c);
            return;
        }
        launcher_view.render(c, c.alloc(), &self.config, .{
            .ctx = self,
            .on_action = onLauncherAction,
        });
    }

    fn keystrokeView(self: *AppState, c: *ui.Context) void {
        const now_ns = nowNs(self.io);
        const entries = self.tracker.displayed();
        if (!overlay.keystrokeVisible(entries, now_ns, self.timeoutNs())) {
            _ = nanoui.App.onMain(@ptrCast(self), syncExpired);
            return;
        }
        c.frameIn(0.05);
        keystroke_pills.renderKeystrokes(c, c.alloc(), &self.tracker, .{
            .position = self.config.position,
            .background = self.config.background,
            .foreground = self.config.foreground,
            .opacity = self.config.opacity,
            .shell_override = if (self.config.background == null) self.gtk_shell else null,
            .ink_override = if (self.config.foreground == null) self.gtk_ink else null,
            .super_icon = self.config.super_key_icon,
            .io = self.io,
            .font_family = self.config.font_family,
        });
    }

    fn bubbleView(self: *AppState, c: *ui.Context) void {
        const now_ns = nowNs(self.io);
        const entries = self.bubbles.entries();
        if (!overlay.bubbleVisible(entries, now_ns, self.timeoutNs())) {
            _ = nanoui.App.onMain(@ptrCast(self), syncExpired);
            return;
        }
        c.frameIn(0.05);
        keystroke_pills.renderBubbles(c, c.alloc(), entries, .{
            .position = self.config.bubble.position,
            .background = self.config.bubble.background,
            .foreground = self.config.bubble.foreground,
            .opacity = self.config.bubble.opacity,
            .shell_override = if (self.config.bubble.background == null) self.gtk_shell else null,
            .ink_override = if (self.config.bubble.foreground == null) self.gtk_ink else null,
        });
    }

    fn timeoutNs(self: *const AppState) u128 {
        return @as(u128, self.config.display_timeout_ms) * std.time.ns_per_ms;
    }

    fn pumpInput(self: *AppState) void {
        self.runtime.drain(&self.signals) catch return;
        defer self.signals.clearRetainingCapacity();
        if (self.signals.items.len == 0) return;
        const now_ns = nowNs(self.io);
        for (self.signals.items) |signal| self.processSignal(signal, now_ns);
        self.syncOverlays(now_ns);
    }

    fn launcherVisible(self: *AppState) bool {
        const window = self.window orelse return false;
        return window.isVisible();
    }

    fn syncOverlays(self: *AppState, now_ns: u128) void {
        const keystroke_window = self.keystroke_window orelse return;
        const bubble_window = self.bubble_window orelse return;
        self.tracker.removeExpired(now_ns);
        self.bubbles.removeExpired(now_ns);
        if (self.launcherVisible()) {
            setWindowVisible(keystroke_window, false);
            setWindowVisible(bubble_window, false);
            return;
        }
        const timeout = self.timeoutNs();
        const show_keys = self.mode.mode == .keystroke and self.config.show_visual and
            overlay.keystrokeVisible(self.tracker.displayed(), now_ns, timeout);
        const show_bubbles = self.mode.mode == .bubble and self.config.show_visual and
            overlay.bubbleVisible(self.bubbles.entries(), now_ns, timeout);
        setWindowVisible(keystroke_window, show_keys);
        setWindowVisible(bubble_window, show_bubbles);
        if (show_keys) requestWindowFrame(keystroke_window);
        if (show_bubbles) requestWindowFrame(bubble_window);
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
                self.selectMode(target);
                self.router.resetHotkeyState();
            },
            .state_changed => {},
            .ignored => {},
            .dispatch => {
                if (self.launcherVisible()) return;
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
        self.settings_view.render(c, self.allocator, &self.config);
        if (!self.settings_view.close_requested) return;
        self.settings_view.close_requested = false;
        self.show_settings = false;
        self.repository.save(&self.config) catch {};
        self.router.updateConfig(.{
            .capture = self.config.keystroke_hotkey,
            .focus = self.config.bubble.hotkey,
            .pause = self.config.pause_hotkey,
            .toggle_focus = self.config.toggle_focus_hotkey,
            .toggle_mode = self.config.toggle_mode_hotkey,
        });
        self.refreshTray();
        self.reloadOverlays() catch {};
        if (self.window) |window| window.hide();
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
    const symbol_ranges = &[_][2]u21{ .{ 0xe000, 0xf8ff }, .{ 0xf0000, 0xffffd } };
    if (std.Io.Dir.cwd().readFileAlloc(init.io, "/usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf", init.gpa, .limited(16 * 1024 * 1024)) catch null) |font_bytes| {
        defer init.gpa.free(font_bytes);
        ui.registerFontFace(init.gpa, .{
            .family = "HibikiSymbols",
            .bytes = font_bytes,
            .ranges = symbol_ranges,
        }) catch {};
    } else {
        ui.registerFontFace(init.gpa, .{
            .family = "HibikiSymbols",
            .local = "JetBrainsMono Nerd Font",
            .ranges = symbol_ranges,
        }) catch {};
    }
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

    if (inbound) |service| service.setWaker(.{ .ctx = @ptrCast(&state), .wake = wakeMain });
    state.runtime.queue.setWaker(.{ .ctx = @ptrCast(&state), .wake = wakeMain });
    try state.ensureOverlayWindows();
    if (cli.showLauncherOnStart(parsed)) try state.ensureWindow();
    if (gtk_theme.accent()) |palette| {
        state.gtk_shell = gtkColor(palette.background);
        state.gtk_ink = gtkColor(palette.foreground);
    }
    if (parsed.action_count > 0) wakeMain(@ptrCast(&state));
    try app.run();
}

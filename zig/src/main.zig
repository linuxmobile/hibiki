//! Hibiki native application entry point.
const std = @import("std");
const nanoui = @import("nanoui");
const ui = nanoui.ui;
const combo = @import("input/combo.zig");
const config = @import("domain/config.zig");
const settings_view = @import("ui/settings_view.zig");
const font_families = @import("ui/font_families.zig");
const pointer_passthrough = @import("ui/pointer_passthrough.zig");
const mode_model = @import("ui/mode.zig");
const overlay = @import("ui/overlay.zig");
const keystroke_pills = @import("ui/keystroke_pills.zig");
const gtk_theme = @import("ui/gtk_theme.zig");
const launcher = @import("ui/launcher.zig");
const launcher_view = @import("ui/launcher_view.zig");
const routing = @import("services/routing.zig");
const keymap = @import("input/keymap.zig");
const states = @import("domain/state.zig");
const app_runtime = @import("app_runtime.zig");
const evdev = @import("input/evdev.zig");
const XkbState = @import("input/xkb.zig").XkbState;
const compositor_mod = @import("compositor/mod.zig");
const settings_service = @import("services/settings.zig");
const audio_player = @import("services/audio_player.zig");
const tray_mod = @import("services/tray.zig");
const single_instance = @import("services/single_instance.zig");
const cli = @import("cli.zig");
const daemon = @import("daemon.zig");
const theme_mod = @import("ui/icons.zig");

const feedback_duration_ns: u128 = 1500 * std.time.ns_per_ms;

fn findMandara(
    io: std.Io,
    allocator: std.mem.Allocator,
    environ: *const std.process.Environ.Map,
) !?[:0]u8 {
    const path_value = environ.get("PATH") orelse return null;
    var components = std.mem.splitScalar(u8, path_value, ':');
    while (components.next()) |directory| {
        if (directory.len == 0) continue;
        const candidate = try std.fs.path.join(allocator, &.{ directory, "mandara" });
        defer allocator.free(candidate);
        std.Io.Dir.cwd().access(io, candidate, .{}) catch continue;
        return try allocator.dupeSentinel(u8, candidate, 0);
    }
    return null;
}

fn notifyViaMandara(
    io: std.Io,
    allocator: std.mem.Allocator,
    environ: *const std.process.Environ.Map,
    text: []const u8,
) bool {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();
    const executable = (findMandara(io, scratch, environ) catch return false) orelse return false;

    const parts = [_][]const u8{ "mandara", "msg", "osd", "show", "Hibiki", text };
    var argv: [parts.len + 1]?[*:0]const u8 = undefined;
    for (parts, 0..) |part, index| {
        argv[index] = (scratch.dupeSentinel(u8, part, 0) catch return false).ptr;
    }
    argv[parts.len] = null;

    const env_block = environ.createPosixBlock(scratch, .{}) catch return false;
    const pid_result = std.os.linux.fork();
    switch (std.posix.errno(pid_result)) {
        .SUCCESS => {},
        else => return false,
    }
    const child_pid: std.os.linux.pid_t = @intCast(pid_result);
    if (child_pid == 0) {
        const null_fd_result = std.os.linux.open("/dev/null", .{ .ACCMODE = .RDWR }, 0);
        if (std.posix.errno(null_fd_result) == .SUCCESS) {
            const null_fd: std.posix.fd_t = @intCast(null_fd_result);
            _ = std.os.linux.dup2(null_fd, 0);
            _ = std.os.linux.dup2(null_fd, 1);
            _ = std.os.linux.dup2(null_fd, 2);
            if (null_fd > 2) _ = std.os.linux.close(null_fd);
        }
        _ = std.os.linux.execve(executable.ptr, @ptrCast(&argv), env_block.slice.ptr);
        std.os.linux.exit_group(127);
    }

    var wait_status: i32 = 0;
    _ = std.os.linux.waitpid(child_pid, &wait_status, 0);
    const status: u32 = @bitCast(wait_status);
    if (std.posix.W.IFEXITED(status)) return std.posix.W.EXITSTATUS(status) == 0;
    return false;
}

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

fn fontFamily(raw: []const u8) []const u8 {
    if (std.mem.eql(u8, raw, "Sans")) return "Noto Sans";
    if (std.mem.eql(u8, raw, "Serif")) return "Noto Serif";
    if (std.mem.eql(u8, raw, "Monospace")) return "Noto Sans Mono";
    return raw;
}

fn windowTheme(cfg: *const config.KeystrokeConfig) ui.Theme {
    var theme = if (themeFrom(cfg) == .dark) ui.Theme.dark_theme else ui.Theme.light;
    const family = fontFamily(cfg.font_family);
    theme.font = family;
    theme.mono_font = family;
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

fn syncFeedbackExpired(ctx: ?*anyopaque) callconv(.c) void {
    const state: *AppState = @ptrCast(@alignCast(ctx orelse return));
    const now_ns = nowNs(state.io);
    if (now_ns < state.feedback_until_ns) return;
    state.feedback_text = null;
    state.syncOverlays(now_ns);
}

fn windowClosed(ctx: *anyopaque, _: *nanoui.Window) void {
    const state: *AppState = @ptrCast(@alignCast(ctx));
    state.window = null;
    if (state.show_settings) state.commitSettings();
    state.syncOverlays(nowNs(state.io));
}

fn setWindowVisible(window: *nanoui.Window, visible: bool) void {
    if (window.isVisible() == visible) return;
    if (visible) window.show() else window.hide();
}

fn requestWindowFrame(window: *nanoui.Window) void {
    if (window.surface) |surface| surface.requestFrame();
}

fn frameAt(c: *ui.Context, now_ns: u128, deadline_ns: u128) void {
    const remaining_ns = (deadline_ns -| now_ns) +| 2 * std.time.ns_per_ms;
    const seconds: f32 = @floatCast(
        @as(f64, @floatFromInt(remaining_ns)) / @as(f64, std.time.ns_per_s),
    );
    c.frameIn(seconds);
}

const AppState = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    environ: *const std.process.Environ.Map,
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
    font_list: font_families.List = .{},
    font_faces: ?font_families.Registrar = null,
    sound_player: ?*audio_player.Player = null,
    settings_view: settings_view.View = .{},
    app: ?*nanoui.App = null,
    window: ?*nanoui.Window = null,
    keystroke_window: ?*nanoui.Window = null,
    bubble_window: ?*nanoui.Window = null,
    feedback_window: ?*nanoui.Window = null,
    passthrough_done: [3]bool = .{ false, false, false },
    passthrough_pending: bool = false,
    keystroke_geometry: overlay.Geometry = .{},
    bubble_geometry: overlay.Geometry = .{},
    gtk_shell: ?ui.Color = null,
    gtk_ink: ?ui.Color = null,
    gtk_modifier_shell: ?ui.Color = null,
    gtk_modifier_ink: ?ui.Color = null,
    tray: ?*nanoui.Tray = null,
    tray_menu_paused: ?bool = null,
    service: ?*single_instance.Service = null,
    paused: bool = false,
    theme: theme_mod.Theme = .dark,
    feedback_text: ?[]const u8 = null,
    feedback_until_ns: u128 = 0,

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

        var font_list = font_families.load(allocator, io);
        errdefer font_list.deinit(allocator);
        var font_faces = font_families.Registrar.init(allocator, io);
        errdefer font_faces.deinit();
        font_faces.registerFamily(fontFamily(value.font_family));
        font_faces.registerFamily(fontFamily(value.bubble.font_family));

        var settings = settings_view.View{ .fonts = font_list.items };
        errdefer settings.deinit(allocator);
        settings.refreshPacks(allocator, io, value.sound.folder);
        var player = try audio_player.Player.init(allocator, io);
        errdefer player.deinit();
        player.configure(&value.sound);

        return .{
            .allocator = allocator,
            .io = io,
            .environ = environ,
            .config = value,
            .repository = repository,
            .runtime = runtime,
            .xkb = xkb,
            .router = router,
            .compositor = compositor_mod.detect(compositor_mod.DetectionEnv.fromGlobal(environ)),
            .bubbles = mode_model.BubbleController.init(value.display_timeout_ms),
            .actions = actions,
            .font_list = font_list,
            .font_faces = font_faces,
            .settings_view = settings,
            .sound_player = player,
            .theme = themeFrom(&value),
        };
    }

    fn deinit(self: *AppState) void {
        self.signals.deinit(self.allocator);
        self.settings_view.deinit(self.allocator);
        if (self.sound_player) |player| player.deinit();
        self.font_list.deinit(self.allocator);
        if (self.font_faces) |*faces| faces.deinit();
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
        if (self.feedback_window == null) {
            const geometry = overlay.Geometry.fromPosition(.bottom_center, 24);
            self.feedback_window = try app.newWindow(.{
                .title = "Hibiki Feedback",
                .width = 560,
                .height = 80,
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
                    .namespace = "hibiki-osd",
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
                .content = .{ .view = .init(self, AppState.feedbackView) },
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
                self.passthrough_done[0] = false;
            }
        }
        if (self.bubble_window) |window| {
            if (!self.bubble_geometry.eql(bubble)) {
                window.close();
                self.bubble_window = null;
                self.passthrough_done[1] = false;
            }
        }
        try self.ensureOverlayWindows();
        self.syncOverlays(nowNs(self.io));
    }

    fn onLauncherAction(ctx: *anyopaque, action: launcher.LauncherAction) void {
        const self: *AppState = @ptrCast(@alignCast(ctx));
        switch (action) {
            .keystroke_mode => _ = self.selectMode(.keystroke),
            .bubble_mode => _ = self.selectMode(.bubble),
            .settings => {
                self.show_settings = true;
                self.updateInputGrab();
                self.syncOverlays(nowNs(self.io));
            },
        }
    }

    fn showFeedback(self: *AppState, text: []const u8, now_ns: u128) void {
        if (notifyViaMandara(self.io, self.allocator, self.environ, text)) {
            self.feedback_text = null;
            return;
        }
        self.feedback_text = text;
        self.feedback_until_ns = now_ns + feedback_duration_ns;
        nanoui.App.after(1500, @ptrCast(self), syncFeedbackExpired);
    }

    fn hidesMainOnModeSwitch(self: *const AppState) bool {
        return !self.show_settings;
    }

    fn selectMode(self: *AppState, mode: config.DisplayMode) bool {
        const hide_main = self.hidesMainOnModeSwitch();
        const changed = self.mode.switchTo(mode);
        if (hide_main) {
            if (self.window) |window| window.hide();
        }
        if (changed) {
            self.syncOverlays(nowNs(self.io));
            self.showFeedback(
                if (mode == .keystroke) "Keystroke Mode" else "Bubble Mode",
                nowNs(self.io),
            );
            return hide_main;
        }
        self.syncOverlays(nowNs(self.io));
        return hide_main;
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
        const menu_is_current = if (self.tray_menu_paused) |value| value == self.paused else false;
        if (!menu_is_current) {
            const menu = self.trayMenu();
            icon.updateMenu(&menu) catch {};
            self.tray_menu_paused = self.paused;
        }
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
            .keystroke_mode => _ = self.selectMode(.keystroke),
            .bubble_mode => _ = self.selectMode(.bubble),
            .toggle_mode => _ = self.selectMode(self.mode.toggle()),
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
                self.updateInputGrab();
                self.syncOverlays(nowNs(self.io));
            },
            .toggle_pause => {
                self.paused = self.router.toggleCapture() == .paused;
                self.updateInputGrab();
                self.showFeedback(if (self.paused) "Paused" else "Resumed", nowNs(self.io));
                self.refreshTray();
            },
            .quit => {
                self.runtime.setGrabbed(false);
                if (self.app) |app| app.quit();
            },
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

    fn applyPassthroughOnMain(ctx: ?*anyopaque) callconv(.c) void {
        const self: *AppState = @ptrCast(@alignCast(ctx orelse return));
        self.passthrough_pending = false;
        self.applyOverlayPassthrough();
    }

    fn scheduleOverlayPassthrough(self: *AppState) void {
        if (self.passthrough_pending) return;
        if (self.passthrough_done[0] and self.passthrough_done[1] and self.passthrough_done[2]) return;
        self.passthrough_pending = true;
        if (!nanoui.App.onMain(@ptrCast(self), applyPassthroughOnMain)) {
            self.passthrough_pending = false;
        }
    }

    fn applyOverlayPassthrough(self: *AppState) void {
        if (!self.passthrough_done[0]) {
            self.passthrough_done[0] = pointer_passthrough.apply(self.keystroke_window);
        }
        if (!self.passthrough_done[1]) {
            self.passthrough_done[1] = pointer_passthrough.apply(self.bubble_window);
        }
        if (!self.passthrough_done[2]) {
            self.passthrough_done[2] = pointer_passthrough.apply(self.feedback_window);
        }
    }

    fn keystrokeView(self: *AppState, c: *ui.Context) void {
        const now_ns = nowNs(self.io);
        const entries = self.tracker.displayed();
        if (!overlay.keystrokeVisible(entries, now_ns, self.timeoutNs())) {
            _ = nanoui.App.onMain(@ptrCast(self), syncExpired);
            return;
        }
        self.scheduleOverlayPassthrough();
        const timeout_ns = self.timeoutNs();
        var expiry: ?u128 = null;
        for (entries) |entry| {
            const at = entry.last_active_ns + timeout_ns;
            if (at > now_ns and (expiry == null or at < expiry.?)) expiry = at;
        }
        if (expiry) |at| frameAt(c, now_ns, at);
        keystroke_pills.renderKeystrokes(c, c.alloc(), &self.tracker, .{
            .position = self.config.position,
            .background = self.config.background,
            .foreground = self.config.foreground,
            .opacity = self.config.opacity,
            .shell_override = if (self.config.background == null) self.gtk_shell else null,
            .ink_override = if (self.config.foreground == null) self.gtk_ink else null,
            .modifier_shell_override = if (self.config.background == null) self.gtk_modifier_shell else null,
            .modifier_ink_override = if (self.config.background == null and self.config.foreground == null) self.gtk_modifier_ink else null,
            .super_icon = self.config.super_key_icon,
            .io = self.io,
            .font_family = fontFamily(self.config.font_family),
            .font_size = self.config.font_size,
            .corner_radius = self.config.corner_radius,
        });
    }

    fn bubbleView(self: *AppState, c: *ui.Context) void {
        const now_ns = nowNs(self.io);
        const entries = self.bubbles.entries();
        if (!overlay.bubbleVisible(entries, now_ns, self.timeoutNs())) {
            _ = nanoui.App.onMain(@ptrCast(self), syncExpired);
            return;
        }
        self.scheduleOverlayPassthrough();
        frameAt(c, now_ns, entries[entries.len - 1].last_active_ns + self.timeoutNs());
        keystroke_pills.renderBubbles(c, c.alloc(), entries, .{
            .position = self.config.bubble.position,
            .background = self.config.bubble.background,
            .foreground = self.config.bubble.foreground,
            .opacity = self.config.bubble.opacity,
            .shell_override = if (self.config.bubble.background == null) self.gtk_shell else null,
            .ink_override = if (self.config.bubble.foreground == null) self.gtk_ink else null,
            .font_family = fontFamily(self.config.bubble.font_family),
            .font_size = self.config.bubble.font_size,
            .corner_radius = self.config.bubble.corner_radius,
        });
    }

    fn feedbackView(self: *AppState, c: *ui.Context) void {
        const text = self.feedback_text orelse return;
        self.scheduleOverlayPassthrough();
        ui.column(c, .{
            .width = .fill,
            .height = .fill,
            .align_items = .center,
            .justify = .center,
        });
        defer ui.end(c);
        ui.row(c, .{
            .background = ui.Color.hex(0x000000).alpha(0.85),
            .radius = 24,
            .padding = .{ .top = 12, .right = 24, .bottom = 12, .left = 24 },
            .align_items = .center,
            .justify = .center,
        });
        defer ui.end(c);
        ui.text(c, text, .{ .size = 20, .weight = .bold, .color = ui.Color.white });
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
        if (self.show_settings) return false;
        const window = self.window orelse return false;
        return window.isVisible();
    }

    fn updateInputGrab(self: *AppState) void {
        self.runtime.setGrabbed(
            self.mode.mode == .bubble and
                self.router.capture == .active and
                self.router.focus == .focused and
                !self.show_settings and
                !self.launcherVisible(),
        );
    }

    fn syncOverlays(self: *AppState, now_ns: u128) void {
        self.updateInputGrab();
        if (self.feedback_text != null and now_ns >= self.feedback_until_ns) {
            self.feedback_text = null;
        }
        const show_feedback = self.feedback_text != null;
        const keystroke_window = self.keystroke_window orelse return;
        const bubble_window = self.bubble_window orelse return;
        const feedback_window = self.feedback_window orelse return;
        self.tracker.removeExpired(now_ns);
        self.bubbles.removeExpired(now_ns);
        if (self.launcherVisible()) {
            setWindowVisible(keystroke_window, false);
            setWindowVisible(bubble_window, false);
            setWindowVisible(feedback_window, false);
            return;
        }
        const timeout = self.timeoutNs();
        const show_keys = self.mode.mode == .keystroke and self.config.show_visual and
            overlay.keystrokeVisible(self.tracker.displayed(), now_ns, timeout);
        const show_bubbles = self.mode.mode == .bubble and
            self.config.show_visual and
            overlay.bubbleVisible(self.bubbles.entries(), now_ns, timeout);
        setWindowVisible(keystroke_window, show_keys);
        setWindowVisible(bubble_window, show_bubbles);
        setWindowVisible(feedback_window, show_feedback);
        if (show_keys) requestWindowFrame(keystroke_window);
        if (show_bubbles) requestWindowFrame(bubble_window);
        if (show_feedback) requestWindowFrame(feedback_window);
    }

    fn handleHotkeyResult(
        self: *AppState,
        result: routing.RoutingResult,
        previous_capture: states.CaptureState,
        now_ns: u128,
    ) bool {
        switch (result) {
            .switch_mode => |target| {
                _ = self.selectMode(target);
                self.router.resetHotkeyState();
                return true;
            },
            .state_changed => {
                self.paused = self.router.capture == .paused;
                const text: []const u8 =
                    if (previous_capture == .paused and self.router.capture == .active)
                        "Resumed"
                    else switch (self.router.capture) {
                        .paused => "Paused",
                        .active => if (self.router.focus == .focused) "Focused" else "Unfocused",
                    };
                self.updateInputGrab();
                self.showFeedback(text, now_ns);
                self.refreshTray();
                return true;
            },
            else => return false,
        }
    }

    fn processSignal(self: *AppState, signal: evdev.KeySignal, now_ns: u128) void {
        const pressed = signal.kind == .pressed;
        if (pressed and !signal.is_repeat) {
            if (self.sound_player) |player| player.playKey(signal.code);
            self.xkb.updateKey(signal.code, true);
        } else if (!pressed) {
            self.xkb.updateKey(signal.code, false);
        }

        const previous_capture = self.router.capture;
        const result = self.router.process(.{
            .code = signal.code,
            .pressed = pressed,
            .enable_focus_toggle = self.config.toggle_focus_hotkey.len > 0,
            .mode = self.mode.mode,
        });
        if (signal.is_repeat) {
            const is_hotkey = switch (result) {
                .switch_mode, .state_changed => true,
                else => false,
            };
            if (is_hotkey) return;
        }
        if (self.handleHotkeyResult(result, previous_capture, now_ns)) return;
        switch (result) {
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
                        .char = if (!signal.is_repeat) self.xkb.keyChar(signal.code) else null,
                    });
                } else {
                    self.tracker.releaseKey(.{ .code = signal.code, .now_ns = now_ns });
                }
            },
            else => {},
        }
    }

    fn saveConfig(self: *AppState) void {
        self.repository.save(&self.config) catch {};
    }

    fn applyConfig(self: *AppState) void {
        if (self.font_faces) |*faces| {
            faces.registerFamily(fontFamily(self.config.font_family));
            faces.registerFamily(fontFamily(self.config.bubble.font_family));
        }
        if (self.sound_player) |player| player.configure(&self.config.sound);
        self.settings_view.refreshPacks(self.allocator, self.io, self.config.sound.folder);
        self.router.updateConfig(.{
            .capture = self.config.keystroke_hotkey,
            .focus = self.config.bubble.hotkey,
            .pause = self.config.pause_hotkey,
            .toggle_focus = self.config.toggle_focus_hotkey,
            .toggle_mode = self.config.toggle_mode_hotkey,
        });
        self.tracker.updateOptions(.{
            .separate_duplicate_keys = self.config.separate_duplicate_keys,
            .combine_modifier_keys = self.config.combine_modifier_keys,
            .max_combo_keys = self.config.max_combo_keys,
            .max_keys = self.config.max_keys,
            .display_timeout_ns = @as(u128, self.config.display_timeout_ms) * std.time.ns_per_ms,
            .unify_words = self.config.unify_words,
            .max_word_length = @min(self.config.max_word_length, combo.max_word_chars),
            .backspace_edits_word = self.config.backspace_edits_word,
        });
        self.bubbles.display_timeout_ns =
            @as(u128, self.config.bubble.timeout_ms) * std.time.ns_per_ms;
        const theme = windowTheme(&self.config);
        if (self.window) |window| window.theme = theme;
        if (self.keystroke_window) |window| window.theme = theme;
        if (self.bubble_window) |window| window.theme = theme;
        if (self.feedback_window) |window| window.theme = theme;
        self.refreshTray();
        self.reloadOverlays() catch {};
        self.updateInputGrab();
    }

    fn commitSettings(self: *AppState) void {
        self.settings_view.close_requested = false;
        self.show_settings = false;
        self.saveConfig();
        self.applyConfig();
        if (self.window) |window| window.hide();
    }

    fn renderSettings(self: *AppState, c: *ui.Context) void {
        self.settings_view.render(c, self.allocator, &self.config);
        if (self.settings_view.close_requested) {
            self.commitSettings();
            return;
        }
        if (!c.changed) return;
        self.saveConfig();
        self.applyConfig();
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
    if (std.Io.Dir.cwd().readFileAlloc(init.io, "/usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf", scratch, .limited(16 * 1024 * 1024)) catch null) |font_bytes| {
        ui.registerFontFace(scratch, .{
            .family = "HibikiSymbols",
            .bytes = font_bytes,
            .ranges = symbol_ranges,
        }) catch {};
    } else {
        ui.registerFontFace(scratch, .{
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
    if (state.tray != null) state.tray_menu_paused = false;
    state.refreshTray();

    if (inbound) |service| service.setWaker(.{ .ctx = @ptrCast(&state), .wake = wakeMain });
    state.runtime.queue.setWaker(.{ .ctx = @ptrCast(&state), .wake = wakeMain });
    state.applyConfig();
    try state.ensureOverlayWindows();
    if (cli.showLauncherOnStart(parsed)) try state.ensureWindow();
    if (gtk_theme.colors()) |palette| {
        state.gtk_shell = gtkColor(palette.background);
        state.gtk_ink = gtkColor(palette.foreground);
        if (palette.accent_background) |rgb| state.gtk_modifier_shell = gtkColor(rgb);
        if (palette.accent_foreground) |rgb| state.gtk_modifier_ink = gtkColor(rgb);
    }
    if (parsed.action_count > 0) wakeMain(@ptrCast(&state));
    try app.run();
}

fn testState(allocator: std.mem.Allocator, show_settings: bool) !AppState {
    const runtime = try allocator.create(app_runtime.Runtime);
    runtime.* = .{ .allocator = allocator, .queue = .{ .allocator = allocator } };
    var state: AppState = undefined;
    state.allocator = allocator;
    state.io = std.testing.io;
    state.runtime = runtime;
    state.router = .{};
    state.mode = .{};
    state.tracker = combo.Tracker.init(.{});
    _ = state.mode.switchTo(.bubble);
    state.show_settings = show_settings;
    state.window = null;
    state.keystroke_window = null;
    state.bubble_window = null;
    state.feedback_window = null;
    state.feedback_text = null;
    state.feedback_until_ns = 0;
    state.font_faces = null;
    state.sound_player = null;
    return state;
}

test "mode switch keeps the settings window open" {
    var state = try testState(std.testing.allocator, true);
    defer std.testing.allocator.destroy(state.runtime);

    try std.testing.expect(!state.selectMode(.bubble));
    try std.testing.expect(state.show_settings);
}

test "mode switch still hides the launcher" {
    var state = try testState(std.testing.allocator, false);
    defer std.testing.allocator.destroy(state.runtime);

    try std.testing.expect(state.selectMode(.bubble));
    try std.testing.expect(!state.show_settings);
}

test "mode actions keep the settings window open" {
    var state = try testState(std.testing.allocator, true);
    defer std.testing.allocator.destroy(state.runtime);

    state.handleAction(.bubble_mode);
    try std.testing.expect(state.show_settings);
    try std.testing.expectEqual(config.DisplayMode.bubble, state.mode.mode);
}

test "mode switch hides the launcher but not settings" {
    var state = try testState(std.testing.allocator, false);
    defer std.testing.allocator.destroy(state.runtime);
    try std.testing.expect(state.hidesMainOnModeSwitch());
    state.show_settings = true;
    try std.testing.expect(!state.hidesMainOnModeSwitch());
}

test "only focused bubble mode grabs the keyboard" {
    var state = try testState(std.testing.allocator, false);
    defer std.testing.allocator.destroy(state.runtime);

    state.updateInputGrab();
    try std.testing.expect(state.runtime.grab.load(.acquire));

    _ = state.mode.switchTo(.keystroke);
    state.updateInputGrab();
    try std.testing.expect(!state.runtime.grab.load(.acquire));

    _ = state.mode.switchTo(.bubble);
    state.updateInputGrab();
    try std.testing.expect(state.runtime.grab.load(.acquire));

    state.router.focus = .unfocused;
    state.updateInputGrab();
    try std.testing.expect(!state.runtime.grab.load(.acquire));
}

test "open settings always releases the input grab" {
    var state = try testState(std.testing.allocator, false);
    defer std.testing.allocator.destroy(state.runtime);

    state.show_settings = true;
    state.updateInputGrab();
    try std.testing.expect(!state.runtime.grab.load(.acquire));

    state.show_settings = false;
    state.updateInputGrab();
    try std.testing.expect(state.runtime.grab.load(.acquire));
}

test "unfocused bubble mode keeps settings open and tracks keystrokes" {
    const allocator = std.testing.allocator;
    var state = try testState(allocator, true);
    defer allocator.destroy(state.runtime);
    state.config = try config.KeystrokeConfig.init(allocator);
    defer state.config.deinit(allocator);
    state.xkb = try XkbState.init(allocator, null);
    defer state.xkb.deinit();

    try std.testing.expectEqual(config.DisplayMode.bubble, state.mode.mode);
    state.router.focus = .unfocused;

    _ = state.mode.switchTo(.keystroke);
    state.updateInputGrab();
    try std.testing.expect(!state.runtime.grab.load(.acquire));

    try std.testing.expectEqual(@as(usize, 0), state.tracker.displayed().len);
    state.processSignal(.{ .code = keymap.key_a, .kind = .pressed }, 1_000_000_000);
    try std.testing.expectEqual(@as(usize, 1), state.tracker.displayed().len);
    try std.testing.expect(state.show_settings);
}

test "one ctrl+b press focuses from unfocused" {
    var engine = routing.Engine{};
    engine.focus = .unfocused;
    engine.hotkeys.configure(.{
        .capture = "",
        .focus = "",
        .pause = "",
        .toggle_focus = "<Control>b",
        .toggle_mode = "",
    });

    const options: routing.Engine.ProcessOptions = .{
        .code = keymap.key_b,
        .pressed = true,
        .enable_focus_toggle = true,
        .mode = .bubble,
    };
    _ = engine.process(.{ .code = keymap.key_leftctrl, .pressed = true, .enable_focus_toggle = true, .mode = .bubble });
    const result = engine.process(options);
    switch (result) {
        .state_changed => |changed| try std.testing.expectEqual(states.FocusState.focused, changed.focus),
        else => try std.testing.expect(false),
    }
}

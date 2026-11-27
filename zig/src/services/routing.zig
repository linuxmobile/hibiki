//! Mode, capture and focus routing for input events.
const std = @import("std");
const config = @import("../domain/config.zig");
const states = @import("../domain/state.zig");
const hotkey = @import("hotkey.zig");

const CaptureState = states.CaptureState;
const FocusState = states.FocusState;
const DisplayMode = config.DisplayMode;

pub const RoutingResult = union(enum) {
    ignored,
    dispatch: struct { code: u16, pressed: bool },
    state_changed: struct { capture: CaptureState, focus: FocusState },
    switch_mode: DisplayMode,
};

pub const Engine = struct {
    hotkeys: hotkey.Manager = .{},
    capture: CaptureState = .active,
    focus: FocusState = .focused,

    pub const ProcessOptions = struct {
        code: u16,
        pressed: bool,
        enable_focus_toggle: bool,
        mode: DisplayMode,
    };

    pub fn toggleCapture(self: *Engine) CaptureState {
        self.capture = switch (self.capture) {
            .active => .paused,
            .paused => .active,
        };
        return self.capture;
    }

    pub fn toggleFocus(self: *Engine) FocusState {
        self.focus = switch (self.focus) {
            .focused => .unfocused,
            .unfocused => .focused,
        };
        return self.focus;
    }

    pub fn process(self: *Engine, options: ProcessOptions) RoutingResult {
        if (self.hotkeys.process(options.code, options.pressed)) |command| {
            switch (command) {
                .activate_keystroke_mode => {
                    if (options.mode != .keystroke) return .{ .switch_mode = .keystroke };
                    return .ignored;
                },
                .activate_bubble_mode => {
                    if (options.mode != .bubble) return .{ .switch_mode = .bubble };
                    return .ignored;
                },
                .toggle_mode => {
                    const target: DisplayMode = switch (options.mode) {
                        .keystroke => .bubble,
                        .bubble => .keystroke,
                    };
                    return .{ .switch_mode = target };
                },
                .toggle_pause => return .{
                    .state_changed = .{ .capture = self.toggleCapture(), .focus = self.focus },
                },
                .toggle_focus => {
                    if (!options.enable_focus_toggle or options.mode != .bubble) return .{
                        .dispatch = .{ .code = options.code, .pressed = options.pressed },
                    };
                    return .{
                        .state_changed = .{ .capture = self.capture, .focus = self.toggleFocus() },
                    };
                },
                else => {},
            }
        }

        if (options.enable_focus_toggle and options.mode == .bubble and
            options.pressed and options.code == @import("../input/keymap.zig").key_esc and
            self.focus == .focused)
        {
            self.focus = .unfocused;
            return .{ .state_changed = .{ .capture = self.capture, .focus = self.focus } };
        }

        if (self.capture == .paused) return .ignored;
        if (self.focus == .unfocused and options.mode == .bubble) return .ignored;
        return .{ .dispatch = .{ .code = options.code, .pressed = options.pressed } };
    }

    pub fn updateConfig(self: *Engine, engine_config: hotkey.Manager.Config) void {
        self.hotkeys.configure(engine_config);
    }

    pub fn resetHotkeyState(self: *Engine) void {
        self.hotkeys.reset();
    }

    pub fn resetModeState(self: *Engine) void {
        self.capture = .active;
        self.focus = .focused;
    }
};

fn expectDispatch(result: RoutingResult, code: u16, pressed: bool) !void {
    switch (result) {
        .dispatch => |dispatch| {
            try std.testing.expectEqual(code, dispatch.code);
            try std.testing.expectEqual(pressed, dispatch.pressed);
        },
        else => try std.testing.expect(false),
    }
}

fn expectSwitchMode(result: RoutingResult, mode: DisplayMode) !void {
    switch (result) {
        .switch_mode => |target| try std.testing.expectEqual(mode, target),
        else => try std.testing.expect(false),
    }
}

fn expectIgnored(result: RoutingResult) !void {
    switch (result) {
        .ignored => {},
        else => try std.testing.expect(false),
    }
}

test "initial routing state dispatches events" {
    var engine = Engine{};
    try expectDispatch(
        engine.process(.{
            .code = @import("../input/keymap.zig").key_a,
            .pressed = true,
            .enable_focus_toggle = true,
            .mode = .keystroke,
        }),
        @import("../input/keymap.zig").key_a,
        true,
    );
}

test "hotkeys switch modes and toggle state" {
    var engine = Engine{};
    engine.updateConfig(.{
        .capture = "<Shift><Control>k",
        .focus = "<Shift><Control>b",
        .pause = "<Control>p",
        .toggle_focus = "<Control>b",
        .toggle_mode = "<Shift><Control>t",
    });
    const keys = @import("../input/keymap.zig");
    const options = struct {
        fn press(code: u16, mode: DisplayMode) Engine.ProcessOptions {
            return .{
                .code = code,
                .pressed = true,
                .enable_focus_toggle = true,
                .mode = mode,
            };
        }
    };

    _ = engine.process(options.press(keys.key_leftshift, .keystroke));
    _ = engine.process(options.press(keys.key_leftctrl, .keystroke));
    try expectIgnored(engine.process(options.press(keys.key_k, .keystroke)));

    engine.resetHotkeyState();
    _ = engine.process(options.press(keys.key_leftshift, .keystroke));
    _ = engine.process(options.press(keys.key_leftctrl, .keystroke));
    try expectSwitchMode(engine.process(options.press(keys.key_b, .keystroke)), .bubble);

    engine.resetHotkeyState();
    _ = engine.process(options.press(keys.key_leftshift, .bubble));
    _ = engine.process(options.press(keys.key_leftctrl, .bubble));
    try expectIgnored(engine.process(options.press(keys.key_b, .bubble)));

    engine.resetHotkeyState();
    _ = engine.process(options.press(keys.key_leftshift, .bubble));
    _ = engine.process(options.press(keys.key_leftctrl, .bubble));
    try expectSwitchMode(engine.process(options.press(keys.key_k, .bubble)), .keystroke);

    engine.resetHotkeyState();
    _ = engine.process(options.press(keys.key_leftshift, .keystroke));
    _ = engine.process(options.press(keys.key_leftctrl, .keystroke));
    try expectSwitchMode(engine.process(options.press(keys.key_t, .keystroke)), .bubble);

    engine.resetHotkeyState();
    _ = engine.process(options.press(keys.key_leftshift, .bubble));
    _ = engine.process(options.press(keys.key_leftctrl, .bubble));
    try expectSwitchMode(engine.process(options.press(keys.key_t, .bubble)), .keystroke);
}

test "pause and focus shortcuts change engine state" {
    var engine = Engine{};
    engine.updateConfig(.{
        .capture = "",
        .focus = "",
        .pause = "<Control>p",
        .toggle_focus = "<Control>b",
        .toggle_mode = "",
    });

    _ = engine.hotkeys.process(@import("../input/keymap.zig").key_leftctrl, true);
    const paused = engine.process(.{
        .code = @import("../input/keymap.zig").key_p,
        .pressed = true,
        .enable_focus_toggle = true,
        .mode = .keystroke,
    });
    switch (paused) {
        .state_changed => |changed| {
            try std.testing.expectEqual(CaptureState.paused, changed.capture);
            try std.testing.expectEqual(FocusState.focused, changed.focus);
        },
        else => try std.testing.expect(false),
    }

    const keystroke_b = engine.process(.{
        .code = @import("../input/keymap.zig").key_b,
        .pressed = true,
        .enable_focus_toggle = true,
        .mode = .keystroke,
    });
    switch (keystroke_b) {
        .dispatch => |event| try std.testing.expectEqual(@import("../input/keymap.zig").key_b, event.code),
        else => try std.testing.expect(false),
    }
    try std.testing.expectEqual(FocusState.focused, engine.focus);

    engine.resetHotkeyState();
    _ = engine.hotkeys.process(@import("../input/keymap.zig").key_leftctrl, true);
    const bubble_b = engine.process(.{
        .code = @import("../input/keymap.zig").key_b,
        .pressed = true,
        .enable_focus_toggle = true,
        .mode = .bubble,
    });
    switch (bubble_b) {
        .state_changed => |changed| try std.testing.expectEqual(FocusState.unfocused, changed.focus),
        else => try std.testing.expect(false),
    }

    engine.resetModeState();
    try std.testing.expectEqual(CaptureState.active, engine.capture);
    try std.testing.expectEqual(FocusState.focused, engine.focus);
}

test "escape unfocuses bubble mode and paused capture ignores keys" {
    var engine = Engine{};
    const keys = @import("../input/keymap.zig");
    const bubble = Engine.ProcessOptions{
        .code = keys.key_esc,
        .pressed = true,
        .enable_focus_toggle = true,
        .mode = .bubble,
    };

    switch (engine.process(bubble)) {
        .state_changed => |changed| try std.testing.expectEqual(FocusState.unfocused, changed.focus),
        else => try std.testing.expect(false),
    }
    try expectIgnored(engine.process(bubble));

    engine.resetModeState();
    try std.testing.expectEqual(CaptureState.paused, engine.toggleCapture());
    try expectIgnored(engine.process(.{
        .code = keys.key_a,
        .pressed = true,
        .enable_focus_toggle = true,
        .mode = .keystroke,
    }));
}

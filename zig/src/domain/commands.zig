//! User-facing commands dispatched by the application.
const std = @import("std");
const state = @import("state.zig");

pub const Command = union(enum) {
    activate_keystroke_mode,
    activate_bubble_mode,
    toggle_mode,
    toggle_pause,
    toggle_focus,
    set_capture_state: state.CaptureState,
    set_focus_state: state.FocusState,
};

test "commands carry capture and focus states" {
    const command = Command{ .set_capture_state = .paused };
    try std.testing.expectEqual(state.CaptureState.paused, command.set_capture_state);

    const focus = Command{ .set_focus_state = .focused };
    try std.testing.expectEqual(state.FocusState.focused, focus.set_focus_state);
    try std.testing.expect(Command.toggle_mode != Command.toggle_pause);
}

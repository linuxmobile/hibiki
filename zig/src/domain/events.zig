//! Events emitted by input processing and hotkey matching.
const std = @import("std");

pub const KeyDisplay = struct {
    display_name: []const u8,
    pressed: bool = true,
    is_repeat: bool = false,
};

pub const ControlCommand = enum {
    toggle_global_capture,
    toggle_input_focus,
};

pub const CommandEvent = union(enum) {
    text_input: KeyDisplay,
    control_hotkey: ControlCommand,
};

test "command events distinguish text from control" {
    const text = CommandEvent{ .text_input = .{ .display_name = "A" } };
    try std.testing.expectEqualStrings("A", text.text_input.display_name);

    const hotkey = CommandEvent{ .control_hotkey = .toggle_global_capture };
    try std.testing.expectEqual(ControlCommand.toggle_global_capture, hotkey.control_hotkey);
}

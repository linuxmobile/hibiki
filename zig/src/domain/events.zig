//! Events emitted by input processing and hotkey matching.
const std = @import("std");
const keymap = @import("../input/keymap.zig");

pub const KeyDisplay = keymap.KeyDisplay;

pub const ControlCommand = enum {
    toggle_global_capture,
    toggle_input_focus,
};

pub const CommandEvent = union(enum) {
    text_input: KeyDisplay,
    control_hotkey: ControlCommand,
};

test "command events distinguish text from control" {
    var display = try KeyDisplay.init(std.testing.allocator, keymap.key_a, true);
    defer display.deinit(std.testing.allocator);
    const text = CommandEvent{ .text_input = display };
    try std.testing.expectEqualStrings("A", text.text_input.display_name);

    const hotkey = CommandEvent{ .control_hotkey = .toggle_global_capture };
    try std.testing.expectEqual(ControlCommand.toggle_global_capture, hotkey.control_hotkey);
}

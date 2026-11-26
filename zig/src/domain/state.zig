//! Application state vocabulary and transition errors.
const std = @import("std");

pub const SystemState = enum {
    focused,
    unfocused,
    paused,
    resumed,
};

pub const CaptureState = enum {
    active,
    paused,
};

pub const FocusState = enum {
    focused,
    unfocused,
};

pub const InputTarget = enum {
    chat_bubble,
    system_transparent,
};

pub const ServiceStatus = enum {
    active,
    paused,
};

pub const StateTransitionError = union(enum) {
    invalid_transition: struct {
        from: []const u8,
        to: []const u8,
    },
    immutable: []const u8,

    pub fn deinit(self: *StateTransitionError, allocator: std.mem.Allocator) void {
        switch (self.*) {
            .invalid_transition => |transition| {
                allocator.free(transition.from);
                allocator.free(transition.to);
            },
            .immutable => |message| allocator.free(message),
        }
    }
};

test "capture and focus states are distinct" {
    try std.testing.expect(CaptureState.active != CaptureState.paused);
    try std.testing.expect(FocusState.focused != FocusState.unfocused);
    try std.testing.expectEqual(SystemState.focused, .focused);
    try std.testing.expectEqual(InputTarget.chat_bubble, .chat_bubble);
    try std.testing.expectEqual(ServiceStatus.active, .active);
}

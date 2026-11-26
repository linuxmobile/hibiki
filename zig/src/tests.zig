//! Unit test entry point for the Zig port.

test {
    _ = @import("compositor/mod.zig");
    _ = @import("compositor/hyprland.zig");
}

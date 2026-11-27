//! Unit test entry point for the Zig port.

test {
    _ = @import("main.zig");
    _ = @import("compositor/mod.zig");
    _ = @import("compositor/hyprland.zig");
    _ = @import("compositor/sway.zig");
    _ = @import("compositor/socket.zig");
    _ = @import("compositor/niri.zig");
    _ = @import("compositor/umbriel.zig");
    _ = @import("domain/state.zig");
    _ = @import("domain/commands.zig");
    _ = @import("domain/events.zig");
    _ = @import("domain/audio.zig");
    _ = @import("domain/config.zig");
    _ = @import("domain/config_loader.zig");
    _ = @import("input/keymap.zig");
    _ = @import("input/combo.zig");
    _ = @import("input/xkb.zig");
    _ = @import("input/layout.zig");
    _ = @import("input/evdev.zig");
    _ = @import("services/hotkey.zig");
    _ = @import("services/routing.zig");
    _ = @import("services/settings.zig");
    _ = @import("services/audio.zig");
    _ = @import("services/portal.zig");
    _ = @import("ui/bubble_model.zig");
    _ = @import("ui/mode.zig");
    _ = @import("ui/overlay.zig");
    _ = @import("ui/keystroke_pills.zig");
    _ = @import("ui/gtk_theme.zig");
    _ = @import("ui/icons.zig");
    _ = @import("ui/launcher.zig");
    _ = @import("ui/launcher_view.zig");
    _ = @import("ui/settings_model.zig");
    _ = @import("ui/settings_view.zig");
    _ = @import("ui/font_families.zig");
    _ = @import("ui/pointer_passthrough.zig");
    _ = @import("ui/offscreen_tests.zig");
    _ = @import("app_runtime.zig");
    _ = @import("services/tray.zig");
    _ = @import("services/audio_player.zig");
    _ = @import("services/single_instance.zig");
    _ = @import("cli.zig");
    _ = @import("daemon.zig");
}

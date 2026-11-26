//! Command-line flags and their tray actions.
const std = @import("std");
const AppAction = @import("services/tray.zig").AppAction;
pub const version = @import("app_options").version;
pub const max_actions = 9;

pub const help_text =
    \\Hibiki - keystroke and bubble visualizer for Wayland
    \\
    \\USAGE:
    \\    hibiki [OPTIONS]
    \\
    \\OPTIONS:
    \\    -n, --no-ui             Skip the launcher and start in keystroke mode
    \\    -d, --daemon            Run in the background (detached, no UI)
    \\    -k, --keystroke-toggle  Switch to keystroke mode
    \\    -b, --bubble-toggle     Switch to bubble mode
    \\        --keystroke         Alias for --keystroke-toggle
    \\        --bubble            Alias for --bubble-toggle
    \\    -t, --toggle            Toggle between keystroke and bubble mode
    \\    -p, --pause-toggle      Pause or resume key capture
    \\        --sound-toggle      Enable or disable key sounds
    \\        --visual-toggle     Show or hide the on-screen visualizer
    \\        --settings          Open the settings window
    \\        --launcher          Show the launcher window
    \\        --quit              Quit the running instance
    \\    -v, --verbose           Show detailed logs (info/debug)
    \\    -h, --help              Print this help and exit
    \\    -V, --version           Print the version and exit
    \\
    \\All control options are forwarded to an already-running instance, so they can
    \\be bound to compositor shortcuts. Use `hibiki --daemon` to start Hibiki
    \\silently in the background.
    \\
    \\    bind = SUPER, K, exec, hibiki --keystroke-toggle
    \\    bind = SUPER, B, exec, hibiki --bubble-toggle
    \\    bind = SUPER, P, exec, hibiki --pause-toggle
    \\    bind = SUPER, S, exec, hibiki --sound-toggle
    \\
;

pub const Parsed = struct {
    help: bool = false,
    version: bool = false,
    verbose: bool = false,
    daemon: bool = false,
    no_ui: bool = false,
    actions: [max_actions]AppAction = undefined,
    action_count: usize = 0,

    pub fn actionSlice(self: *const Parsed) []const AppAction {
        return self.actions[0..self.action_count];
    }
};

/// A launch with no explicit command opens the launcher; --no-ui suppresses it.
pub fn showLauncherOnStart(parsed: Parsed) bool {
    if (parsed.no_ui) return false;
    return parsed.action_count == 0;
}

fn has(args: []const []const u8, first: []const u8, second: []const u8) bool {
    for (args) |arg| {
        if (std.mem.eql(u8, arg, first) or std.mem.eql(u8, arg, second)) return true;
    }
    return false;
}

fn append(result: *Parsed, action: AppAction) void {
    std.debug.assert(result.action_count < result.actions.len);
    result.actions[result.action_count] = action;
    result.action_count += 1;
}

pub fn parse(args: []const []const u8) Parsed {
    var result = Parsed{};
    result.help = has(args, "-h", "--help");
    result.version = has(args, "-V", "--version");
    result.verbose = has(args, "-v", "--verbose");
    result.daemon = has(args, "-d", "--daemon");
    result.no_ui = has(args, "-n", "--no-ui");

    if (has(args, "-k", "--keystroke-toggle") or has(args, "--keystroke", "--keystroke")) {
        append(&result, .keystroke_mode);
    }
    if (has(args, "-b", "--bubble-toggle") or has(args, "--bubble", "--bubble")) {
        append(&result, .bubble_mode);
    }
    if (has(args, "-t", "--toggle")) append(&result, .toggle_mode);
    if (has(args, "-p", "--pause-toggle")) append(&result, .toggle_pause);
    if (has(args, "--settings", "--settings")) append(&result, .open_settings);
    if (has(args, "--launcher", "--launcher")) append(&result, .show_launcher);
    if (has(args, "--quit", "--quit")) append(&result, .quit);
    if (has(args, "--sound-toggle", "--sound-toggle")) append(&result, .toggle_sound);
    if (has(args, "--visual-toggle", "--visual-toggle")) append(&result, .toggle_visual);
    return result;
}

test "no flags has no actions" {
    const parsed = parse(&.{});
    try std.testing.expectEqual(@as(usize, 0), parsed.action_count);
    try std.testing.expect(!parsed.help and !parsed.version);
}

test "mode flags map to actions" {
    const keystroke = parse(&.{"-k"});
    try std.testing.expectEqual(@as(usize, 1), keystroke.action_count);
    try std.testing.expectEqual(AppAction.keystroke_mode, keystroke.actions[0]);

    const alias = parse(&.{"--bubble"});
    try std.testing.expectEqual(AppAction.bubble_mode, alias.actions[0]);

    const toggle = parse(&.{"--toggle"});
    try std.testing.expectEqual(AppAction.toggle_mode, toggle.actions[0]);
}

test "control flags map to actions in Rust order" {
    const parsed = parse(&.{ "--settings", "--pause-toggle", "--sound-toggle", "--visual-toggle" });
    try std.testing.expectEqual(@as(usize, 4), parsed.action_count);
    try std.testing.expectEqual(AppAction.toggle_pause, parsed.actions[0]);
    try std.testing.expectEqual(AppAction.open_settings, parsed.actions[1]);
    try std.testing.expectEqual(AppAction.toggle_sound, parsed.actions[2]);
    try std.testing.expectEqual(AppAction.toggle_visual, parsed.actions[3]);
}

test "launcher quit and daemon flags" {
    const parsed = parse(&.{ "-n", "-d", "--launcher", "--quit", "--verbose" });
    try std.testing.expect(parsed.no_ui);
    try std.testing.expect(parsed.daemon);
    try std.testing.expect(parsed.verbose);
    try std.testing.expectEqual(@as(usize, 2), parsed.action_count);
    try std.testing.expectEqual(AppAction.show_launcher, parsed.actions[0]);
    try std.testing.expectEqual(AppAction.quit, parsed.actions[1]);
}

test "startup opens the launcher only without --no-ui or commands" {
    try std.testing.expect(showLauncherOnStart(parse(&.{})));
    try std.testing.expect(showLauncherOnStart(parse(&.{"--verbose"})));
    try std.testing.expect(!showLauncherOnStart(parse(&.{"-n"})));
    try std.testing.expect(!showLauncherOnStart(parse(&.{"--no-ui"})));
    try std.testing.expect(!showLauncherOnStart(parse(&.{"--quit"})));
    try std.testing.expect(!showLauncherOnStart(parse(&.{"--launcher"})));
}

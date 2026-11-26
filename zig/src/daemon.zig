//! Detached background startup for `--daemon`.
const std = @import("std");

extern "c" fn fork() c_int;

fn isDaemonFlag(arg: []const u8) bool {
    return std.mem.eql(u8, arg, "-d") or std.mem.eql(u8, arg, "--daemon");
}

fn isNoUiFlag(arg: []const u8) bool {
    return std.mem.eql(u8, arg, "-n") or std.mem.eql(u8, arg, "--no-ui");
}

/// Child arguments: drop `--daemon`, keep every other option, force `--no-ui`.
pub fn childArgs(allocator: std.mem.Allocator, args: []const []const u8) !std.ArrayList([:0]u8) {
    var result: std.ArrayList([:0]u8) = .empty;
    errdefer {
        for (result.items) |item| allocator.free(item);
        result.deinit(allocator);
    }

    var has_no_ui = false;
    for (args) |arg| {
        if (isDaemonFlag(arg)) continue;
        if (isNoUiFlag(arg)) has_no_ui = true;
        try result.append(allocator, try allocator.dupeSentinel(u8, arg, 0));
    }
    if (!has_no_ui) try result.append(allocator, try allocator.dupeSentinel(u8, "--no-ui", 0));
    return result;
}

fn selfPath(allocator: std.mem.Allocator) ![]u8 {
    var buffer: [4096]u8 = undefined;
    const length = std.c.readlink("/proc/self/exe", &buffer, buffer.len);
    if (length <= 0 or length >= @as(isize, @intCast(buffer.len))) return error.SelfPathFailed;
    return allocator.dupe(u8, buffer[0..@intCast(length)]);
}

/// Fork a session leader with no terminal, then replace it with this binary.
pub fn detach(allocator: std.mem.Allocator, args: []const []const u8) !void {
    const path = try selfPath(allocator);
    defer allocator.free(path);
    const path_z = try allocator.dupeSentinel(u8, path, 0);
    defer allocator.free(path_z);

    var owned = try childArgs(allocator, args[1..]);
    defer {
        for (owned.items) |item| allocator.free(item);
        owned.deinit(allocator);
    }

    var argv: std.ArrayList(?[*:0]const u8) = .empty;
    defer argv.deinit(allocator);
    try argv.append(allocator, path_z.ptr);
    for (owned.items) |item| try argv.append(allocator, item.ptr);
    try argv.append(allocator, null);

    const pid = fork();
    if (pid < 0) return error.ForkFailed;
    if (pid > 0) return;

    if (std.c.setsid() == -1) std.c._exit(1);
    const null_fd = std.c.open("/dev/null", .{ .ACCMODE = .RDWR });
    if (null_fd >= 0) {
        for (0..3) |fd| _ = std.c.dup2(null_fd, @intCast(fd));
        if (null_fd > 2) _ = std.os.linux.close(@intCast(null_fd));
    }

    _ = std.c.execve(
        path_z.ptr,
        @ptrCast(argv.items.ptr),
        @ptrCast(std.c.environ),
    );
    std.c._exit(1);
}

test "daemon child keeps control flags and adds no-ui" {
    const allocator = std.testing.allocator;
    var args = try childArgs(allocator, &.{ "--daemon", "--keystroke-toggle", "-v" });
    defer {
        for (args.items) |item| allocator.free(item);
        args.deinit(allocator);
    }
    try std.testing.expectEqual(@as(usize, 3), args.items.len);
    try std.testing.expectEqualStrings("--keystroke-toggle", args.items[0]);
    try std.testing.expectEqualStrings("-v", args.items[1]);
    try std.testing.expectEqualStrings("--no-ui", args.items[2]);
}

test "daemon child does not duplicate no-ui" {
    const allocator = std.testing.allocator;
    var args = try childArgs(allocator, &.{ "-d", "-n", "--quit" });
    defer {
        for (args.items) |item| allocator.free(item);
        args.deinit(allocator);
    }
    try std.testing.expectEqual(@as(usize, 2), args.items.len);
    try std.testing.expectEqualStrings("-n", args.items[0]);
    try std.testing.expectEqualStrings("--quit", args.items[1]);
}

//! Single-instance command forwarding on the session bus.
//!
//! The first process owns `dev.linuxmobile.hibiki` and answers `Command`
//! calls by queueing the requested actions. Later processes send their argv
//! there and exit, matching GApplication's `HANDLES_COMMAND_LINE` behaviour.
const std = @import("std");
const cli = @import("../cli.zig");
const tray = @import("tray.zig");

const DBusConnection = opaque {};
const DBusMessage = opaque {};

const iter_size = if (@sizeOf(usize) == 8) 72 else 56;
const MessageIter = extern struct {
    storage: [iter_size]u8 align(@alignOf(usize)) = undefined,
};

const VTable = extern struct {
    unregister_function: ?*const fn (?*DBusConnection, ?*anyopaque) callconv(.c) void = null,
    message_function: *const fn (?*DBusConnection, ?*DBusMessage, ?*anyopaque) callconv(.c) c_int,
    pad1: ?*anyopaque = null,
    pad2: ?*anyopaque = null,
    pad3: ?*anyopaque = null,
    pad4: ?*anyopaque = null,
};

extern "c" fn dbus_bus_get_private(type_: c_int, dbus_error: ?*anyopaque) ?*DBusConnection;
extern "c" fn dbus_connection_unref(connection: *DBusConnection) void;
extern "c" fn dbus_connection_close(connection: *DBusConnection) void;
extern "c" fn dbus_bus_request_name(connection: *DBusConnection, name: [*:0]const u8, flags: c_uint, dbus_error: ?*anyopaque) c_int;
extern "c" fn dbus_bus_release_name(connection: *DBusConnection, name: [*:0]const u8, dbus_error: ?*anyopaque) c_int;
extern "c" fn dbus_connection_register_object_path(connection: *DBusConnection, path: [*:0]const u8, vtable: *const VTable, user_data: ?*anyopaque) c_int;
extern "c" fn dbus_connection_read_write_dispatch(connection: *DBusConnection, timeout_ms: c_int) c_int;
extern "c" fn dbus_connection_send(connection: *DBusConnection, message: *DBusMessage, serial: ?*u32) c_int;
extern "c" fn dbus_connection_send_with_reply_and_block(connection: *DBusConnection, message: *DBusMessage, timeout_ms: c_int, dbus_error: ?*anyopaque) ?*DBusMessage;
extern "c" fn dbus_message_unref(message: *DBusMessage) void;
extern "c" fn dbus_message_new_method_call(destination: [*:0]const u8, path: [*:0]const u8, interface: [*:0]const u8, method: [*:0]const u8) ?*DBusMessage;
extern "c" fn dbus_message_new_method_return(message: *DBusMessage) ?*DBusMessage;
extern "c" fn dbus_message_is_method_call(message: *DBusMessage, interface: [*:0]const u8, method: [*:0]const u8) c_int;
extern "c" fn dbus_message_iter_init(message: *DBusMessage, iterator: *MessageIter) c_int;
extern "c" fn dbus_message_iter_init_append(message: *DBusMessage, iterator: *MessageIter) void;
extern "c" fn dbus_message_iter_get_arg_type(iterator: *MessageIter) c_int;
extern "c" fn dbus_message_iter_get_basic(iterator: *MessageIter, value: *anyopaque) void;
extern "c" fn dbus_message_iter_recurse(iterator: *MessageIter, sub: *MessageIter) void;
extern "c" fn dbus_message_iter_next(iterator: *MessageIter) c_int;
extern "c" fn dbus_message_iter_append_basic(iterator: *MessageIter, type_: c_int, value: ?*const anyopaque) c_int;
extern "c" fn dbus_message_iter_open_container(iterator: *MessageIter, type_: c_int, signature: ?[*:0]const u8, sub: *MessageIter) c_int;
extern "c" fn dbus_message_iter_close_container(iterator: *MessageIter, sub: *MessageIter) c_int;

const bus_session: c_int = 0;
const primary_owner: c_int = 1;
const type_array: c_int = 'a';
const type_string: c_int = 's';
const handled: c_int = 0;
const not_handled: c_int = 1;

const bus_name: [*:0]const u8 = "dev.linuxmobile.hibiki";
const object_path: [*:0]const u8 = "/dev/linuxmobile/hibiki";
const interface: [*:0]const u8 = "dev.linuxmobile.Hibiki";
const command_method: [*:0]const u8 = "Command";
const introspect_interface: [*:0]const u8 = "org.freedesktop.DBus.Introspectable";
const introspect_method: [*:0]const u8 = "Introspect";

const introspection: [:0]const u8 =
    \\<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"
    \\ "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
    \\<node>
    \\  <interface name="dev.linuxmobile.Hibiki">
    \\    <method name="Command">
    \\      <arg type="as" direction="in"/>
    \\    </method>
    \\  </interface>
    \\</node>
    \\
;

pub const Waker = struct {
    ctx: *anyopaque,
    wake: *const fn (*anyopaque) void,
};

pub const Service = struct {
    allocator: std.mem.Allocator,
    connection: *DBusConnection,
    queue: *tray.ActionQueue,
    waker: ?Waker = null,
    waker_mutex: std.atomic.Mutex = .unlocked,
    stop: std.atomic.Value(bool) = .init(false),
    thread: ?std.Thread = null,

    pub fn spawn(allocator: std.mem.Allocator, queue: *tray.ActionQueue) !*Service {
        const connection = dbus_bus_get_private(bus_session, null) orelse return error.DBusUnavailable;
        errdefer {
            dbus_connection_close(connection);
            dbus_connection_unref(connection);
        }

        const service = try allocator.create(Service);
        errdefer allocator.destroy(service);
        service.* = .{
            .allocator = allocator,
            .connection = connection,
            .queue = queue,
        };

        if (dbus_bus_request_name(connection, bus_name, 0, null) != primary_owner) {
            return error.NameOwned;
        }

        const vtable = VTable{ .message_function = onMessage };
        if (dbus_connection_register_object_path(connection, object_path, &vtable, @ptrCast(service)) == 0) {
            _ = dbus_bus_release_name(connection, bus_name, null);
            return error.RegisterFailed;
        }

        service.thread = try std.Thread.spawn(.{}, dispatchLoop, .{service});
        return service;
    }

    pub fn deinit(self: *Service) void {
        self.stop.store(true, .release);
        if (self.thread) |thread| thread.join();
        _ = dbus_bus_release_name(self.connection, bus_name, null);
        dbus_connection_close(self.connection);
        dbus_connection_unref(self.connection);
        self.allocator.destroy(self);
    }

    pub fn setWaker(self: *Service, waker: Waker) void {
        while (!self.waker_mutex.tryLock()) std.Thread.yield() catch {};
        defer self.waker_mutex.unlock();
        self.waker = waker;
    }

    fn notify(self: *Service) void {
        while (!self.waker_mutex.tryLock()) std.Thread.yield() catch {};
        const waker = self.waker;
        self.waker_mutex.unlock();
        if (waker) |value| value.wake(value.ctx);
    }

    fn dispatchLoop(self: *Service) void {
        while (!self.stop.load(.acquire)) {
            if (dbus_connection_read_write_dispatch(self.connection, 50) == 0) break;
        }
    }
};

fn sendReply(connection: *DBusConnection, message: *DBusMessage, text: ?[:0]const u8) void {
    const reply = dbus_message_new_method_return(message) orelse return;
    defer dbus_message_unref(reply);
    if (text) |value| {
        var iterator: MessageIter = .{};
        dbus_message_iter_init_append(reply, &iterator);
        const z: [*:0]const u8 = value.ptr;
        _ = dbus_message_iter_append_basic(&iterator, type_string, @ptrCast(&z));
    }
    _ = dbus_connection_send(connection, reply, null);
}

fn onMessage(connection: ?*DBusConnection, raw_message: ?*DBusMessage, user_data: ?*anyopaque) callconv(.c) c_int {
    const service: *Service = @ptrCast(@alignCast(user_data orelse return not_handled));
    const message = raw_message orelse return not_handled;
    const conn = connection orelse return not_handled;

    if (dbus_message_is_method_call(message, introspect_interface, introspect_method) != 0) {
        sendReply(conn, message, introspection);
        return handled;
    }
    if (dbus_message_is_method_call(message, interface, command_method) == 0) return not_handled;

    var args: std.ArrayList([]const u8) = .empty;
    defer args.deinit(service.allocator);

    var iterator: MessageIter = .{};
    if (dbus_message_iter_init(message, &iterator) == 0 or
        dbus_message_iter_get_arg_type(&iterator) != type_array)
    {
        sendReply(conn, message, null);
        return handled;
    }

    var array: MessageIter = .{};
    dbus_message_iter_recurse(&iterator, &array);
    while (dbus_message_iter_get_arg_type(&array) == type_string) {
        var value: ?[*:0]const u8 = null;
        dbus_message_iter_get_basic(&array, @ptrCast(&value));
        if (value) |pointer| {
            const arg = std.mem.span(pointer);
            args.append(service.allocator, arg) catch {
                sendReply(conn, message, "error");
                return handled;
            };
        }
        if (dbus_message_iter_next(&array) == 0) break;
    }

    const parsed = cli.parse(args.items);
    const show_launcher = cli.showLauncherOnStart(parsed);
    if (show_launcher) {
        service.queue.push(.show_launcher) catch {
            sendReply(conn, message, "error");
            return handled;
        };
    }
    for (parsed.actionSlice()) |action| {
        service.queue.push(action) catch {
            sendReply(conn, message, "error");
            return handled;
        };
    }
    if (show_launcher or parsed.action_count > 0) service.notify();
    sendReply(conn, message, null);
    return handled;
}

/// Send argv to the primary instance; false means no bus or no running app.
pub fn forward(allocator: std.mem.Allocator, args: []const []const u8) !bool {
    const connection = dbus_bus_get_private(bus_session, null) orelse return false;
    defer {
        dbus_connection_close(connection);
        dbus_connection_unref(connection);
    }

    const message = dbus_message_new_method_call(bus_name, object_path, interface, command_method) orelse
        return error.OutOfMemory;
    defer dbus_message_unref(message);

    var iterator: MessageIter = .{};
    dbus_message_iter_init_append(message, &iterator);
    var array: MessageIter = .{};
    if (dbus_message_iter_open_container(&iterator, type_array, "s", &array) == 0) return error.OutOfMemory;
    for (args) |arg| {
        const z = try allocator.dupeSentinel(u8, arg, 0);
        defer allocator.free(z);
        const pointer: [*:0]const u8 = z.ptr;
        _ = dbus_message_iter_append_basic(&array, type_string, @ptrCast(&pointer));
    }
    if (dbus_message_iter_close_container(&iterator, &array) == 0) return error.OutOfMemory;

    const reply = dbus_connection_send_with_reply_and_block(connection, message, 1000, null) orelse
        return false;
    dbus_message_unref(reply);
    return true;
}

test "forwarded argv is parsed with the same action order" {
    const parsed = cli.parse(&.{ "--settings", "--pause-toggle" });
    try std.testing.expectEqual(@as(usize, 2), parsed.action_count);
    try std.testing.expectEqual(tray.AppAction.toggle_pause, parsed.actions[0]);
    try std.testing.expectEqual(tray.AppAction.open_settings, parsed.actions[1]);
}

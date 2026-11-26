//! evdev keyboard discovery, raw event decoding and grab/repeat state.
const std = @import("std");
const builtin = @import("builtin");
const keymap = @import("keymap.zig");

const linux = std.os.linux;
const ev_key: u8 = 1;
const event_bits_len: usize = 32;
const name_len: usize = 128;
const pressed_code_limit: usize = 256;

const ev_key_code: u16 = 30;
const ev_z_code: u16 = 44;
const ev_space_code: u16 = 57;

pub const ControlCommand = enum { grab, ungrab };
pub const GrabAction = enum { none, grab, ungrab };
pub const SignalKind = enum { pressed, released };

pub const Config = struct {
    all_keyboards: bool = true,
    ignored_keys: []const u16 = &.{},
};

pub const Device = struct {
    path: []const u8,
    name: []const u8,

    pub fn deinit(self: *Device, allocator: std.mem.Allocator) void {
        allocator.free(self.path);
        allocator.free(self.name);
    }
};

pub const RawEvent = struct {
    type: u16,
    code: u16,
    value: i32,
};

pub const KeySignal = struct {
    code: u16,
    kind: SignalKind,
    is_repeat: bool = false,
};

pub fn isEventName(name: []const u8) bool {
    if (!std.mem.startsWith(u8, name, "event")) return false;
    return name.len > "event".len;
}

pub fn isVirtual(name: []const u8) bool {
    if (name.len < 7) return false;
    for (name[0 .. name.len - 6], 0..) |_, index| {
        if (std.ascii.eqlIgnoreCase(name[index .. index + 7], "virtual")) return true;
    }
    return false;
}

fn bitIsSet(bits: []const u8, code: usize) bool {
    const byte_index = code / 8;
    if (byte_index >= bits.len) return false;
    return (bits[byte_index] & (@as(u8, 1) << @intCast(code % 8))) != 0;
}

pub fn isKeyboard(event_bits: []const u8, key_bits: []const u8) bool {
    if (!bitIsSet(event_bits, ev_key)) return false;
    return bitIsSet(key_bits, ev_key_code) and
        bitIsSet(key_bits, ev_z_code) and
        bitIsSet(key_bits, ev_space_code);
}

pub fn selectPrimary(devices: []const Device) ?Device {
    for (devices) |device| {
        if (!isVirtual(device.name)) return device;
    }
    if (devices.len == 0) return null;
    return devices[0];
}

pub const raw_event_size: usize = @sizeOf(usize) * 2 + 8;

pub fn decodeRawEvent(bytes: []const u8) ?RawEvent {
    if (bytes.len < raw_event_size) return null;
    const header_len = @sizeOf(usize) * 2;
    const type_ptr: *const [2]u8 = @ptrCast(bytes[header_len..].ptr);
    const code_ptr: *const [2]u8 = @ptrCast(bytes[header_len + 2 ..].ptr);
    const value_ptr: *const [4]u8 = @ptrCast(bytes[header_len + 4 ..].ptr);
    const endian = builtin.cpu.arch.endian();
    return .{
        .type = std.mem.readInt(u16, type_ptr, endian),
        .code = std.mem.readInt(u16, code_ptr, endian),
        .value = std.mem.readInt(i32, value_ptr, endian),
    };
}

pub const PressedKeys = struct {
    codes: [pressed_code_limit]bool = @splat(false),
    count: usize = 0,

    pub fn contains(self: *const PressedKeys, code: u16) bool {
        if (code >= pressed_code_limit) return false;
        return self.codes[code];
    }

    pub fn insert(self: *PressedKeys, code: u16) void {
        if (code >= pressed_code_limit) return;
        if (self.codes[code]) return;
        self.codes[code] = true;
        self.count += 1;
    }

    pub fn remove(self: *PressedKeys, code: u16) void {
        if (code >= pressed_code_limit) return;
        if (!self.codes[code]) return;
        self.codes[code] = false;
        self.count -= 1;
    }

    pub fn process(
        self: *PressedKeys,
        event: RawEvent,
        ignored_keys: []const u16,
    ) ?KeySignal {
        if (event.type != ev_key) return null;
        if (isIgnored(event.code, ignored_keys)) return null;

        return switch (event.value) {
            1 => blk: {
                self.insert(event.code);
                break :blk .{ .code = event.code, .kind = .pressed };
            },
            0 => blk: {
                self.remove(event.code);
                break :blk .{ .code = event.code, .kind = .released };
            },
            2 => .{ .code = event.code, .kind = .pressed, .is_repeat = true },
            else => null,
        };
    }

    pub fn reconcileStuck(
        self: *PressedKeys,
        key_state: []const u8,
        allocator: std.mem.Allocator,
        out: *std.ArrayList(KeySignal),
    ) !void {
        if (self.count == 0) return;
        for (0..pressed_code_limit) |code| {
            if (!self.codes[code]) continue;
            if (bitIsSet(key_state, code)) continue;
            self.remove(@intCast(code));
            try out.append(allocator, .{ .code = @intCast(code), .kind = .released });
        }
    }
};

fn isIgnored(code: u16, ignored_keys: []const u16) bool {
    for (ignored_keys) |ignored| {
        if (ignored == code) return true;
    }
    return false;
}

pub const GrabController = struct {
    grabbed: bool = false,
    pending: bool = false,

    pub fn command(self: *GrabController, control: ControlCommand) GrabAction {
        switch (control) {
            .grab => {
                if (self.grabbed) return .none;
                self.pending = true;
                return .none;
            },
            .ungrab => {
                self.pending = false;
                if (!self.grabbed) return .none;
                self.grabbed = false;
                return .ungrab;
            },
        }
    }

    pub fn retry(self: *GrabController, pressed_count: usize) GrabAction {
        if (!self.pending or self.grabbed or pressed_count > 0) return .none;
        return .grab;
    }

    pub fn markGrabbed(self: *GrabController) void {
        self.grabbed = true;
        self.pending = false;
    }
};

fn ioctlRequest(direction: u32, number: u8, size: usize) u32 {
    return (direction << 30) | (@as(u32, @intCast(size)) << 16) |
        (@as(u32, 'E') << 8) | @as(u32, number);
}

fn eviocgname(len: usize) u32 {
    return ioctlRequest(2, 0x06, len);
}

fn eviocgkey(len: usize) u32 {
    return ioctlRequest(2, 0x18, len);
}

fn eviocgbit(event_type: u8, len: usize) u32 {
    return ioctlRequest(2, 0x20 + event_type, len);
}

const eviocgrab = ioctlRequest(1, 0x90, @sizeOf(c_int));

fn grabArg(grabbed: bool) usize {
    return if (grabbed) 1 else 0;
}

test "EVIOCGRAB encodes an int-sized write" {
    try std.testing.expectEqual(@as(u32, 0x40044590), eviocgrab);
    try std.testing.expectEqual(@as(usize, 1), grabArg(true));
    try std.testing.expectEqual(@as(usize, 0), grabArg(false));
}

fn ioctlCall(fd: linux.fd_t, request: u32, arg: usize) !void {
    const result = linux.ioctl(fd, request, arg);
    const err = linux.errno(result);
    if (err == .SUCCESS) return;
    return switch (err) {
        .BUSY => error.DeviceBusy,
        else => error.IoctlFailed,
    };
}

fn deviceName(allocator: std.mem.Allocator, fd: linux.fd_t) ![]u8 {
    var buffer: [name_len]u8 = undefined;
    try ioctlCall(fd, eviocgname(buffer.len), @intFromPtr(&buffer));
    const length = std.mem.indexOfScalar(u8, &buffer, 0) orelse buffer.len;
    return try allocator.dupe(u8, buffer[0..length]);
}

fn inspectDevice(
    allocator: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
) !?Device {
    var file = try std.Io.Dir.openFileAbsolute(io, path, .{});
    defer file.close(io);

    var event_bits: [event_bits_len]u8 = @splat(0);
    var key_bits: [event_bits_len]u8 = @splat(0);
    try ioctlCall(
        file.handle,
        eviocgbit(0, event_bits.len),
        @intFromPtr(&event_bits),
    );
    try ioctlCall(
        file.handle,
        eviocgbit(ev_key, key_bits.len),
        @intFromPtr(&key_bits),
    );
    if (!isKeyboard(&event_bits, &key_bits)) return null;

    return .{
        .path = try allocator.dupe(u8, path),
        .name = try deviceName(allocator, file.handle),
    };
}

pub fn discoverKeyboards(
    allocator: std.mem.Allocator,
    io: std.Io,
    input_dir: []const u8,
) ![]Device {
    var devices: std.ArrayList(Device) = .empty;
    errdefer {
        for (devices.items) |*device| device.deinit(allocator);
        devices.deinit(allocator);
    }

    var dir = try std.Io.Dir.openDirAbsolute(io, input_dir, .{ .iterate = true });
    defer dir.close(io);

    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (!isEventName(entry.name)) continue;
        const path = try std.fs.path.join(allocator, &.{ input_dir, entry.name });
        errdefer allocator.free(path);

        const found = try inspectDevice(allocator, io, path) orelse {
            allocator.free(path);
            continue;
        };
        try devices.append(allocator, found);
        allocator.free(path);
    }

    return try devices.toOwnedSlice(allocator);
}

pub const Reader = struct {
    file: std.Io.File,
    io: std.Io,
    keys: PressedKeys = .{},

    pub fn open(io: std.Io, device: Device) !Reader {
        return .{
            .file = try std.Io.Dir.openFileAbsolute(io, device.path, .{}),
            .io = io,
        };
    }

    pub fn close(self: *Reader) void {
        self.file.close(self.io);
    }

    pub fn setGrab(self: *Reader, grabbed: bool) !void {
        try ioctlCall(self.file.handle, eviocgrab, grabArg(grabbed));
    }

    pub fn readSignals(
        self: *Reader,
        allocator: std.mem.Allocator,
        buffer: []u8,
        ignored_keys: []const u16,
        out: *std.ArrayList(KeySignal),
    ) !void {
        std.debug.assert(buffer.len >= raw_event_size);
        const bytes_read = try std.posix.read(self.file.handle, buffer);
        var activity = false;
        var offset: usize = 0;
        while (offset + raw_event_size <= bytes_read) : (offset += raw_event_size) {
            const raw = decodeRawEvent(buffer[offset .. offset + raw_event_size]) orelse continue;
            if (raw.type != ev_key or isIgnored(raw.code, ignored_keys)) continue;
            activity = true;
            if (self.keys.process(raw, ignored_keys)) |signal| {
                try out.append(allocator, signal);
            }
        }

        if (!activity) return;
        var key_state: [event_bits_len]u8 = @splat(0);
        if (ioctlCall(self.file.handle, eviocgkey(key_state.len), @intFromPtr(&key_state))) |_| {
            self.keys.reconcileStuck(&key_state, allocator, out) catch {};
        } else |_| {}
    }
};

test "filter event device names and virtual keyboards" {
    try std.testing.expect(isEventName("event5"));
    try std.testing.expect(!isEventName("mouse0"));
    try std.testing.expect(!isEventName("event"));
    try std.testing.expect(isVirtual("Virtual Keyboard"));
    try std.testing.expect(!isVirtual("AT Translated Set 2 keyboard"));
}

test "keyboard capability requires letter keys" {
    var event_bits: [event_bits_len]u8 = @splat(0);
    var key_bits: [event_bits_len]u8 = @splat(0);
    try std.testing.expect(!isKeyboard(&event_bits, &key_bits));

    event_bits[0] |= 1 << ev_key;
    try std.testing.expect(!isKeyboard(&event_bits, &key_bits));
    key_bits[ev_key_code / 8] |= 1 << @intCast(ev_key_code % 8);
    try std.testing.expect(!isKeyboard(&event_bits, &key_bits));
    key_bits[ev_z_code / 8] |= 1 << @intCast(ev_z_code % 8);
    key_bits[ev_space_code / 8] |= 1 << @intCast(ev_space_code % 8);
    try std.testing.expect(isKeyboard(&event_bits, &key_bits));
}

test "select primary keyboard skips virtual devices" {
    const devices = [_]Device{
        .{ .path = "virtual", .name = "Virtual Keyboard" },
        .{ .path = "event3", .name = "Real Keyboard" },
    };
    try std.testing.expectEqualStrings("event3", selectPrimary(&devices).?.path);
    try std.testing.expect(selectPrimary(&.{}) == null);
}

test "decode a raw evdev event" {
    var bytes: [raw_event_size]u8 = @splat(0);
    const header_len = @sizeOf(usize) * 2;
    const type_ptr: *[2]u8 = @ptrCast(bytes[header_len..].ptr);
    const code_ptr: *[2]u8 = @ptrCast(bytes[header_len + 2 ..].ptr);
    const value_ptr: *[4]u8 = @ptrCast(bytes[header_len + 4 ..].ptr);
    const endian = builtin.cpu.arch.endian();
    std.mem.writeInt(u16, type_ptr, ev_key, endian);
    std.mem.writeInt(u16, code_ptr, keymap.key_a, endian);
    std.mem.writeInt(i32, value_ptr, 1, endian);

    const raw = decodeRawEvent(&bytes).?;
    try std.testing.expectEqual(@as(u16, ev_key), raw.type);
    try std.testing.expectEqual(keymap.key_a, raw.code);
    try std.testing.expectEqual(@as(i32, 1), raw.value);
    try std.testing.expect(decodeRawEvent(bytes[0..4]) == null);
}

test "pressed keys mirror press, release and repeat events" {
    var keys = PressedKeys{};
    const ignored = [_]u16{keymap.key_f};

    const press = keys.process(.{ .type = ev_key, .code = keymap.key_a, .value = 1 }, &ignored).?;
    try std.testing.expectEqual(SignalKind.pressed, press.kind);
    try std.testing.expect(!press.is_repeat);
    try std.testing.expectEqual(@as(usize, 1), keys.count);

    const repeat = keys.process(.{ .type = ev_key, .code = keymap.key_a, .value = 2 }, &ignored).?;
    try std.testing.expect(repeat.is_repeat);
    try std.testing.expectEqual(@as(usize, 1), keys.count);

    try std.testing.expect(keys.process(.{ .type = ev_key, .code = keymap.key_f, .value = 1 }, &ignored) == null);
    try std.testing.expect(keys.process(.{ .type = 0, .code = keymap.key_b, .value = 1 }, &ignored) == null);

    const release = keys.process(.{ .type = ev_key, .code = keymap.key_a, .value = 0 }, &ignored).?;
    try std.testing.expectEqual(SignalKind.released, release.kind);
    try std.testing.expectEqual(@as(usize, 0), keys.count);
}

test "stuck keys are released when the kernel disagrees" {
    var keys = PressedKeys{};
    keys.insert(keymap.key_a);
    keys.insert(keymap.key_b);

    var key_state: [event_bits_len]u8 = @splat(0);
    key_state[keymap.key_b / 8] |= 1 << @intCast(keymap.key_b % 8);

    var signals: std.ArrayList(KeySignal) = .empty;
    defer signals.deinit(std.testing.allocator);
    try keys.reconcileStuck(&key_state, std.testing.allocator, &signals);

    try std.testing.expectEqual(@as(usize, 1), signals.items.len);
    try std.testing.expectEqual(keymap.key_a, signals.items[0].code);
    try std.testing.expectEqual(SignalKind.released, signals.items[0].kind);
    try std.testing.expect(keys.contains(keymap.key_b));
}

test "grab commands are deferred until keys are released" {
    var controller = GrabController{};
    try std.testing.expectEqual(GrabAction.none, controller.command(.grab));
    try std.testing.expect(controller.pending);
    try std.testing.expectEqual(GrabAction.none, controller.retry(1));
    try std.testing.expectEqual(GrabAction.grab, controller.retry(0));
    controller.markGrabbed();

    try std.testing.expectEqual(GrabAction.none, controller.command(.grab));
    try std.testing.expectEqual(GrabAction.ungrab, controller.command(.ungrab));
    try std.testing.expect(!controller.grabbed);
    try std.testing.expect(!controller.pending);
}

//! Background evdev readers feeding the UI thread through a locked queue.
const std = @import("std");
const evdev = @import("input/evdev.zig");

const input_dir = "/dev/input";
const poll_interval_ms: i32 = 100;

pub const Waker = struct {
    ctx: *anyopaque,
    wake: *const fn (*anyopaque) void,
};

pub const SharedQueue = struct {
    allocator: std.mem.Allocator,
    mutex: std.atomic.Mutex = .unlocked,
    items: std.ArrayList(evdev.KeySignal) = .empty,
    waker: ?Waker = null,
    waker_mutex: std.atomic.Mutex = .unlocked,

    pub fn setWaker(self: *SharedQueue, waker: Waker) void {
        while (!self.waker_mutex.tryLock()) std.Thread.yield() catch {};
        defer self.waker_mutex.unlock();
        self.waker = waker;
    }

    fn lock(self: *SharedQueue) void {
        while (!self.mutex.tryLock()) {
            std.Thread.yield() catch {};
        }
    }

    fn unlock(self: *SharedQueue) void {
        self.mutex.unlock();
    }

    pub fn push(self: *SharedQueue, signals: []const evdev.KeySignal) !void {
        {
            self.lock();
            defer self.unlock();
            try self.items.appendSlice(self.allocator, signals);
        }
        while (!self.waker_mutex.tryLock()) std.Thread.yield() catch {};
        const waker = self.waker;
        self.waker_mutex.unlock();
        if (waker) |w| w.wake(w.ctx);
    }

    pub fn drain(self: *SharedQueue, out: *std.ArrayList(evdev.KeySignal)) !void {
        self.lock();
        defer self.unlock();
        try out.appendSlice(self.allocator, self.items.items);
        self.items.clearRetainingCapacity();
    }
};

fn listen(
    reader: *evdev.Reader,
    queue: *SharedQueue,
    stop: *std.atomic.Value(bool),
    grab: *std.atomic.Value(bool),
    grab_epoch: *std.atomic.Value(u32),
    allocator: std.mem.Allocator,
) void {
    var buffer: [64 * evdev.raw_event_size]u8 = undefined;
    var is_grabbed = false;
    var seen_epoch = grab_epoch.load(.acquire);
    while (!stop.load(.acquire)) {
        const epoch = grab_epoch.load(.acquire);
        const wanted = grab.load(.acquire);
        const changed = epoch != seen_epoch;
        if (!wanted and (changed or is_grabbed)) {
            if (reader.setGrab(false)) {
                is_grabbed = false;
                seen_epoch = epoch;
            } else |_| {}
        } else if (wanted and (changed or !is_grabbed)) {
            if (reader.keys.count == 0) {
                if (reader.setGrab(true)) {
                    is_grabbed = true;
                    seen_epoch = epoch;
                } else |_| {}
            } else if (changed) {
                seen_epoch = epoch;
            }
        }

        var descriptors = [_]std.posix.pollfd{.{
            .fd = reader.file.handle,
            .events = 1,
            .revents = 0,
        }};
        _ = std.posix.poll(&descriptors, poll_interval_ms) catch break;
        if ((descriptors[0].revents & 1) == 0) continue;

        var signals: std.ArrayList(evdev.KeySignal) = .empty;
        defer signals.deinit(allocator);
        reader.readSignals(allocator, &buffer, &.{}, &signals) catch continue;
        queue.push(signals.items) catch continue;
    }
}

pub const Runtime = struct {
    allocator: std.mem.Allocator,
    queue: SharedQueue,
    stop: std.atomic.Value(bool) = .init(false),
    grab: std.atomic.Value(bool) = .init(false),
    grab_epoch: std.atomic.Value(u32) = .init(0),
    threads: std.ArrayList(std.Thread) = .empty,
    readers: std.ArrayList(evdev.Reader) = .empty,
    devices: []evdev.Device = &.{},

    pub fn setGrabbed(self: *Runtime, grabbed: bool) void {
        const was_grabbed = self.grab.swap(grabbed, .acq_rel);
        if (was_grabbed != grabbed) _ = self.grab_epoch.fetchAdd(1, .acq_rel);
        if (!grabbed) {
            for (self.readers.items) |*reader| reader.setGrab(false) catch {};
        }
    }

    pub fn start(
        allocator: std.mem.Allocator,
        io: std.Io,
        all_keyboards: bool,
    ) !*Runtime {
        const runtime = try allocator.create(Runtime);
        runtime.* = .{
            .allocator = allocator,
            .queue = .{ .allocator = allocator },
        };
        errdefer {
            runtime.deinit();
            allocator.destroy(runtime);
        }

        const discovered = try evdev.discoverKeyboards(allocator, io, input_dir);
        runtime.devices = discovered;
        if (discovered.len == 0) return runtime;

        var selected: []const evdev.Device = discovered;
        var primary: ?evdev.Device = null;
        if (!all_keyboards) {
            primary = evdev.selectPrimary(discovered);
            if (primary == null) return runtime;
            selected = &.{primary.?};
        }

        for (selected) |device| {
            var reader = try evdev.Reader.open(io, device);
            errdefer reader.close();
            try runtime.readers.append(allocator, reader);
        }

        for (runtime.readers.items) |*reader| {
            const thread = try std.Thread.spawn(
                .{},
                listen,
                .{ reader, &runtime.queue, &runtime.stop, &runtime.grab, &runtime.grab_epoch, allocator },
            );
            try runtime.threads.append(allocator, thread);
        }
        return runtime;
    }

    pub fn drain(self: *Runtime, out: *std.ArrayList(evdev.KeySignal)) !void {
        try self.queue.drain(out);
    }

    pub fn deinit(self: *Runtime) void {
        self.grab.store(false, .release);
        if (self.threads.items.len > 0) {
            self.stop.store(true, .release);
            for (self.threads.items) |thread| thread.join();
        }
        for (self.readers.items) |*reader| {
            reader.setGrab(false) catch {};
            reader.close();
        }
        for (self.devices) |device| {
            var owned = device;
            owned.deinit(self.allocator);
        }
        self.threads.deinit(self.allocator);
        self.readers.deinit(self.allocator);
        self.queue.items.deinit(self.allocator);
        if (self.devices.len > 0) self.allocator.free(self.devices);
    }
};

test "runtime exposes a shared grab request" {
    var runtime = Runtime{
        .allocator = std.testing.allocator,
        .queue = .{ .allocator = std.testing.allocator },
    };
    defer runtime.queue.items.deinit(std.testing.allocator);
    try std.testing.expect(!runtime.grab.load(.acquire));
    try std.testing.expectEqual(@as(u32, 0), runtime.grab_epoch.load(.acquire));
    runtime.setGrabbed(true);
    try std.testing.expect(runtime.grab.load(.acquire));
    try std.testing.expectEqual(@as(u32, 1), runtime.grab_epoch.load(.acquire));
    runtime.setGrabbed(false);
    try std.testing.expect(!runtime.grab.load(.acquire));
    try std.testing.expectEqual(@as(u32, 2), runtime.grab_epoch.load(.acquire));
}

test "shared queue transfers signals between threads" {
    var queue = SharedQueue{ .allocator = std.testing.allocator };
    defer queue.items.deinit(std.testing.allocator);

    const signal = evdev.KeySignal{ .code = 30, .kind = .pressed };
    try queue.push(&.{signal});

    var received: std.ArrayList(evdev.KeySignal) = .empty;
    defer received.deinit(std.testing.allocator);
    try queue.drain(&received);
    try std.testing.expectEqual(@as(usize, 1), received.items.len);
    try std.testing.expectEqual(@as(u16, 30), received.items[0].code);
    try std.testing.expectEqual(@as(usize, 0), queue.items.items.len);
}

test "push wakes the registered listener" {
    const Probe = struct {
        calls: usize = 0,

        fn wake(ctx: *anyopaque) void {
            const probe: *@This() = @ptrCast(@alignCast(ctx));
            probe.calls += 1;
        }
    };

    var probe = Probe{};
    var queue = SharedQueue{ .allocator = std.testing.allocator };
    defer queue.items.deinit(std.testing.allocator);
    queue.setWaker(.{ .ctx = &probe, .wake = &Probe.wake });

    try queue.push(&.{evdev.KeySignal{ .code = 30, .kind = .pressed }});
    try std.testing.expectEqual(@as(usize, 1), probe.calls);
}

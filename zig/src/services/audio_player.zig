//! PulseAudio playback of mechanical keyboard sound packs.
const std = @import("std");
const builtin = @import("builtin");
const app_config = @import("../domain/config.zig");
const mechvibes = @import("../domain/audio.zig");
const keymap = @import("../input/keymap.zig");
const audio = @import("audio.zig");

const pa = struct {
    const SampleSpec = extern struct {
        format: c_int,
        rate: u32,
        channels: u8,
    };

    const BufferAttr = extern struct {
        maxlength: u32,
        tlength: u32,
        prebuf: u32,
        minreq: u32,
        fragsize: u32,
    };

    extern "pulse-simple" fn pa_simple_new(
        server: ?[*:0]const u8,
        name: [*:0]const u8,
        dir: c_int,
        dev: ?[*:0]const u8,
        stream_name: [*:0]const u8,
        ss: *const SampleSpec,
        map: ?*const anyopaque,
        attr: ?*const BufferAttr,
        error_code: ?*c_int,
    ) ?*anyopaque;
    extern "pulse-simple" fn pa_simple_write(
        s: *anyopaque,
        data: ?*const anyopaque,
        bytes: usize,
        error_code: ?*c_int,
    ) c_int;
    extern "pulse-simple" fn pa_simple_free(s: *anyopaque) void;

    const playback: c_int = 1;
    const sample_s16ne: c_int = if (builtin.cpu.arch.endian() == .little) 3 else 4;
};

pub fn defineFor(config: *const mechvibes.MechvibesConfig, code: u16) ?*const mechvibes.KeyDefine {
    var raw_buf: [16]u8 = undefined;
    const raw = std.fmt.bufPrint(&raw_buf, "{d}", .{code}) catch return null;
    if (config.defines.getPtr(raw)) |define| return define;
    if (keymap.mapEvdevToMechvibes(code)) |mapped| {
        var mapped_buf: [16]u8 = undefined;
        const name = std.fmt.bufPrint(&mapped_buf, "{d}", .{mapped}) catch return null;
        if (config.defines.getPtr(name)) |define| return define;
    }
    if (config.defines.getPtr("30")) |define| return define;
    return null;
}

const Loaded = struct {
    config: mechvibes.MechvibesConfig,
    buffers: std.StringHashMap(audio.AudioBuffer),

    fn deinit(self: *Loaded, allocator: std.mem.Allocator) void {
        freeBuffers(allocator, &self.buffers);
        self.config.deinit(allocator);
    }
};

fn freeBuffers(allocator: std.mem.Allocator, buffers: *std.StringHashMap(audio.AudioBuffer)) void {
    var iterator = buffers.iterator();
    while (iterator.next()) |entry| {
        allocator.free(entry.key_ptr.*);
        allocator.free(entry.value_ptr.samples);
    }
    buffers.deinit();
}

const Chunk = struct { samples: []i16 };

pub const Player = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    pack_id: ?[]u8 = null,
    loaded: ?Loaded = null,
    enabled: bool = false,
    volume: f32 = 1,
    spec: pa.SampleSpec = .{ .format = pa.sample_s16ne, .rate = 48000, .channels = 2 },
    spec_ready: bool = false,
    queue_mutex: std.atomic.Mutex = .unlocked,
    queue: std.ArrayList(Chunk) = .empty,
    stop: std.atomic.Value(bool) = .init(false),
    workers: [4]?std.Thread = .{ null, null, null, null },

    pub fn init(allocator: std.mem.Allocator, io: std.Io) !*Player {
        const self = try allocator.create(Player);
        self.* = .{ .allocator = allocator, .io = io };
        for (&self.workers) |*slot| {
            slot.* = std.Thread.spawn(.{}, workerLoop, .{self}) catch {
                self.stop.store(true, .release);
                for (&self.workers) |*other| {
                    if (other.*) |thread| thread.join();
                }
                allocator.destroy(self);
                return error.ThreadSpawnFailed;
            };
        }
        return self;
    }

    pub fn deinit(self: *Player) void {
        self.stop.store(true, .release);
        for (&self.workers) |*slot| {
            if (slot.*) |thread| thread.join();
            slot.* = null;
        }
        self.lockQueue();
        for (self.queue.items) |chunk| self.allocator.free(chunk.samples);
        self.queue.deinit(self.allocator);
        self.queue_mutex.unlock();
        self.unloadPack();
        self.allocator.destroy(self);
    }

    fn lockQueue(self: *Player) void {
        while (!self.queue_mutex.tryLock()) std.Thread.yield() catch {};
    }

    fn openHandle(spec: pa.SampleSpec) ?*anyopaque {
        const bytes_per_ms = spec.rate * spec.channels * 2 / 1000;
        const attr = pa.BufferAttr{
            .maxlength = bytes_per_ms * 8000,
            .tlength = bytes_per_ms * 20,
            .prebuf = 0,
            .minreq = bytes_per_ms * 10,
            .fragsize = 0,
        };
        return pa.pa_simple_new(
            null,
            "hibiki",
            pa.playback,
            null,
            "Keystrokes",
            &spec,
            null,
            &attr,
            null,
        );
    }

    fn workerLoop(self: *Player) void {
        while (true) {
            self.lockQueue();
            while (self.queue.items.len == 0 and !self.stop.load(.acquire)) {
                self.queue_mutex.unlock();
                std.Io.sleep(self.io, std.Io.Duration.fromMilliseconds(1), .awake) catch {};
                self.lockQueue();
            }
            if (self.stop.load(.acquire) and self.queue.items.len == 0) {
                self.queue_mutex.unlock();
                break;
            }
            const chunk = self.queue.orderedRemove(0);
            const spec = self.spec;
            const spec_ready = self.spec_ready;
            self.queue_mutex.unlock();

            if (!spec_ready) {
                self.allocator.free(chunk.samples);
                continue;
            }
            const handle = openHandle(spec) orelse {
                self.allocator.free(chunk.samples);
                continue;
            };
            _ = pa.pa_simple_write(handle, @ptrCast(chunk.samples.ptr), chunk.samples.len * 2, null);
            pa.pa_simple_free(handle);
            self.allocator.free(chunk.samples);
        }
    }

    fn unloadPack(self: *Player) void {
        if (self.loaded) |*loaded| {
            loaded.deinit(self.allocator);
            self.loaded = null;
        }
        if (self.pack_id) |id| self.allocator.free(id);
        self.pack_id = null;
    }

    fn loadPack(self: *Player, id: []const u8, folder: ?[]const u8) !void {
        const home = if (std.c.getenv("HOME")) |raw| std.mem.span(raw) else "";
        const user_dir = if (home.len > 0)
            try std.fs.path.join(self.allocator, &.{ home, ".local", "share", "hibiki", "sounds" })
        else
            "";
        defer if (user_dir.len > 0) self.allocator.free(user_dir);
        const candidates = try audio.packCandidates(self.allocator, id, folder, user_dir);
        defer {
            for (candidates) |candidate| self.allocator.free(candidate);
            self.allocator.free(candidates);
        }
        const builtin_roots = try audio.builtinDirs(self.allocator, self.io);
        defer {
            for (builtin_roots) |root| self.allocator.free(root);
            self.allocator.free(builtin_roots);
        }
        var dirs: std.ArrayList([]const u8) = .empty;
        defer {
            for (dirs.items) |dir| self.allocator.free(dir);
            dirs.deinit(self.allocator);
        }
        for (builtin_roots) |root| {
            const builtin_path = try std.fs.path.join(self.allocator, &.{ root, id });
            try dirs.append(self.allocator, builtin_path);
        }
        for (candidates) |candidate| try dirs.append(self.allocator, try self.allocator.dupe(u8, candidate));

        for (dirs.items) |dir| {
            const loaded = self.loadFromDir(dir) catch continue;
            if (loaded) |value| {
                self.setLoaded(value.config, value.buffers);
                return;
            }
        }
    }

    fn loadFromDir(self: *Player, dir: []const u8) !?Loaded {
        const config_path = try audio.safeJoin(self.allocator, dir, "config.json");
        defer self.allocator.free(config_path);
        const bytes = try std.Io.Dir.cwd().readFileAlloc(self.io, config_path, self.allocator, .limited(256 << 10));
        defer self.allocator.free(bytes);
        var parsed = try mechvibes.parse(self.allocator, bytes, dir);
        errdefer parsed.deinit(self.allocator);
        var buffers = std.StringHashMap(audio.AudioBuffer).init(self.allocator);
        errdefer freeBuffers(self.allocator, &buffers);
        switch (parsed.key_define_type) {
            .single => {
                const buffer = try self.readBuffer(dir, parsed.sound);
                errdefer self.allocator.free(buffer.samples);
                const key = try self.allocator.dupe(u8, "main");
                errdefer self.allocator.free(key);
                try buffers.put(key, buffer);
            },
            .multi => {
                var iterator = parsed.defines.valueIterator();
                while (iterator.next()) |define| {
                    const name = switch (define.*) {
                        .multi => |value| value orelse continue,
                        else => continue,
                    };
                    if (buffers.contains(name)) continue;
                    const buffer = self.readBuffer(dir, name) catch continue;
                    const key = self.allocator.dupe(u8, name) catch {
                        self.allocator.free(buffer.samples);
                        continue;
                    };
                    buffers.put(key, buffer) catch {
                        self.allocator.free(key);
                        self.allocator.free(buffer.samples);
                        continue;
                    };
                }
            },
        }
        const owned_path = try self.allocator.dupe(u8, dir);
        errdefer self.allocator.free(owned_path);
        self.allocator.free(parsed.path);
        parsed.path = owned_path;
        return .{ .config = parsed, .buffers = buffers };
    }

    fn readBuffer(self: *Player, dir: []const u8, relative: []const u8) !audio.AudioBuffer {
        const path = try audio.safeJoin(self.allocator, dir, relative);
        defer self.allocator.free(path);
        const bytes = try std.Io.Dir.cwd().readFileAlloc(self.io, path, self.allocator, .limited(64 << 20));
        defer self.allocator.free(bytes);
        return try audio.decode(self.allocator, bytes);
    }

    fn setLoaded(self: *Player, config: mechvibes.MechvibesConfig, buffers: std.StringHashMap(audio.AudioBuffer)) void {
        self.loaded = .{ .config = config, .buffers = buffers };
    }

    pub fn configure(self: *Player, sound: *const app_config.SoundConfig) void {
        self.enabled = sound.enabled;
        self.volume = std.math.clamp(sound.volume, 0, 1);
        if (!sound.enabled) {
            self.lockQueue();
            defer self.queue_mutex.unlock();
            for (self.queue.items) |chunk| self.allocator.free(chunk.samples);
            self.queue.clearRetainingCapacity();
            self.spec_ready = false;
            return;
        }
        if (self.pack_id == null or !std.mem.eql(u8, self.pack_id.?, sound.sound_pack)) {
            self.unloadPack();
            self.loadPack(sound.sound_pack, sound.folder) catch return;
            if (self.loaded == null) return;
            self.pack_id = self.allocator.dupe(u8, sound.sound_pack) catch return;
        }
        var iterator = self.loaded.?.buffers.valueIterator();
        const reference = iterator.next() orelse return;
        self.lockQueue();
        defer self.queue_mutex.unlock();
        self.spec = .{
            .format = pa.sample_s16ne,
            .rate = reference.sample_rate,
            .channels = @intCast(reference.channels),
        };
        self.spec_ready = true;
    }

    pub fn playKey(self: *Player, code: u16) void {
        if (!self.enabled) return;
        const loaded = self.loaded orelse return;
        const define = defineFor(&loaded.config, code) orelse return;
        switch (define.*) {
            .single => |times| {
                if (times.len < 2) return;
                const buffer = loaded.buffers.get("main") orelse return;
                const rate: u64 = buffer.sample_rate;
                const channels: u64 = buffer.channels;
                const start = @min(@as(u64, times[0]) * rate / 1000 * channels, buffer.samples.len);
                const end = @min(start + @as(u64, times[1]) * rate / 1000 * channels, buffer.samples.len);
                if (start >= end) return;
                self.enqueue(self.prepareChunk(&buffer, @intCast(start), @intCast(end)) orelse return);
            },
            .multi => |name| {
                const filename = name orelse return;
                const buffer = loaded.buffers.get(filename) orelse return;
                self.enqueue(self.prepareChunk(&buffer, 0, buffer.samples.len) orelse return);
            },
        }
    }

    fn prepareChunk(self: *Player, buffer: *const audio.AudioBuffer, start: usize, end: usize) ?[]i16 {
        if (start >= end) return null;
        const samples = self.allocator.alloc(i16, end - start) catch return null;
        for (samples, 0..) |*destination, index| {
            const value = @as(f32, @floatFromInt(buffer.samples[start + index])) / 32767.0 * self.volume;
            destination.* = @intFromFloat(@round(std.math.clamp(value, -1, 1) * 32767.0));
        }
        return samples;
    }

    fn enqueue(self: *Player, samples: []i16) void {
        self.lockQueue();
        defer self.queue_mutex.unlock();
        self.queue.append(self.allocator, .{ .samples = samples }) catch {
            self.allocator.free(samples);
            return;
        };
        while (self.queue.items.len > 16) {
            const dropped = self.queue.orderedRemove(0);
            self.allocator.free(dropped.samples);
        }
    }
};

test "key defines fall back from raw code to mapped key to A" {
    const allocator = std.testing.allocator;
    var parsed = try mechvibes.parse(allocator,
        \\{"id":"x","name":"X","key_define_type":"single","includes_numpad":false,"sound":"sound.ogg","defines":{"57416":[100,20],"30":[200,30],"31":[1,2]}}
    , "x");
    defer parsed.deinit(allocator);
    try std.testing.expectEqual(@as(u64, 100), defineFor(&parsed, 103).?.single[0]);
    try std.testing.expectEqual(@as(u64, 200), defineFor(&parsed, 999).?.single[0]);
    try std.testing.expectEqual(@as(u64, 1), defineFor(&parsed, 31).?.single[0]);
}

test "key defines resolve multi-mode filenames" {
    const allocator = std.testing.allocator;
    var parsed = try mechvibes.parse(allocator,
        \\{"id":"x","name":"X","key_define_type":"multi","includes_numpad":false,"sound":"sound.ogg","defines":{"30":"a.wav","31":null}}
    , "x");
    defer parsed.deinit(allocator);
    try std.testing.expectEqualStrings("a.wav", defineFor(&parsed, 30).?.multi.?);
    try std.testing.expectEqual(@as(?[]const u8, null), defineFor(&parsed, 31).?.multi);
}

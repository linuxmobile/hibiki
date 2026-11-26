//! Sound buffers, audio decoding and sound-pack discovery primitives.
const std = @import("std");
const mechvibes = @import("../domain/audio.zig");

const vorbis = struct {
    const Info = extern struct {
        version: c_int,
        channels: c_int,
        rate: c_long,
    };

    const File = opaque {};

    const Callbacks = extern struct {
        read: *const fn (?*anyopaque, usize, usize, ?*anyopaque) callconv(.c) usize,
        seek: *const fn (?*anyopaque, i64, c_int, ?*anyopaque) callconv(.c) c_int,
        close: *const fn (?*anyopaque) callconv(.c) c_int,
        tell: *const fn (?*anyopaque) callconv(.c) c_long,
    };

    extern "vorbisfile" fn ov_open_callbacks(
        datasource: ?*anyopaque,
        vf: *File,
        initial: ?[*:0]const u8,
        ibytes: c_long,
        callbacks: Callbacks,
    ) c_int;
    extern "vorbisfile" fn ov_clear(vf: *File) c_int;
    extern "vorbisfile" fn ov_info(vf: *File, link: c_int) ?*Info;
    extern "vorbisfile" fn ov_read(
        vf: *File,
        buffer: [*]u8,
        length: c_int,
        bigendian: c_int,
        word: c_int,
        signed: c_int,
        bitstream: *c_int,
    ) c_long;
};

const MemorySource = struct {
    bytes: []const u8,
    offset: usize = 0,
};

fn oggRead(
    output: ?*anyopaque,
    size: usize,
    count: usize,
    datasource: ?*anyopaque,
) callconv(.c) usize {
    if (size == 0 or output == null or datasource == null) return 0;
    const source: *MemorySource = @ptrCast(@alignCast(datasource.?));
    const destination: [*]u8 = @ptrCast(output.?);
    if (source.offset >= source.bytes.len) return 0;

    const available = source.bytes.len - source.offset;
    const items = @min(count, available / size);
    const byte_count = items * size;
    @memcpy(destination[0..byte_count], source.bytes[source.offset..][0..byte_count]);
    source.offset += byte_count;
    return items;
}

fn oggSeek(
    datasource: ?*anyopaque,
    offset: i64,
    whence: c_int,
) callconv(.c) c_int {
    if (datasource == null) return -1;
    const source: *MemorySource = @ptrCast(@alignCast(datasource.?));
    var base: i64 = switch (whence) {
        0 => 0,
        1 => @intCast(source.offset),
        2 => @intCast(source.bytes.len),
        else => return -1,
    };
    base += offset;
    if (base < 0 or base > @as(i64, @intCast(source.bytes.len))) return -1;
    source.offset = @intCast(base);
    return 0;
}

fn oggClose(datasource: ?*anyopaque) callconv(.c) c_int {
    _ = datasource;
    return 0;
}

fn oggTell(datasource: ?*anyopaque) callconv(.c) c_long {
    if (datasource == null) return -1;
    const source: *MemorySource = @ptrCast(@alignCast(datasource.?));
    return @intCast(source.offset);
}

pub const AudioBuffer = struct {
    samples: []i16,
    sample_rate: u32,
    channels: u16,

    pub fn deinit(self: *AudioBuffer, allocator: std.mem.Allocator) void {
        allocator.free(self.samples);
    }

    pub fn source(self: *const AudioBuffer, options: SourceOptions) Source {
        const start = options.start_ms * self.sample_rate / 1000 * self.channels;
        const bounded_start = @min(start, self.samples.len);
        var end = self.samples.len;
        if (options.duration_ms) |duration_ms| {
            const length = duration_ms * self.sample_rate / 1000 * self.channels;
            end = @min(bounded_start + length, self.samples.len);
        }
        return .{
            .samples = self.samples,
            .position = bounded_start,
            .end = end,
            .sample_rate = self.sample_rate,
            .channels = self.channels,
        };
    }

    pub fn durationNs(self: *const AudioBuffer) u128 {
        const frames = self.samples.len / self.channels;
        return @as(u128, frames) * std.time.ns_per_s / self.sample_rate;
    }
};

pub const SourceOptions = struct {
    start_ms: u64 = 0,
    duration_ms: ?u64 = null,
};

pub const Source = struct {
    samples: []const i16,
    position: usize,
    end: usize,
    sample_rate: u32,
    channels: u16,

    pub fn nextSample(self: *Source) ?f32 {
        if (self.position >= self.end) return null;
        const sample = self.samples[self.position];
        self.position += 1;
        return @as(f32, @floatFromInt(sample)) / 32767.0;
    }

    pub fn remainingFrames(self: *const Source) usize {
        if (self.end <= self.position) return 0;
        return (self.end - self.position) / self.channels;
    }
};

fn readU16(bytes: []const u8) u16 {
    const ptr: *const [2]u8 = @ptrCast(bytes.ptr);
    return std.mem.readInt(u16, ptr, .little);
}

fn readU32(bytes: []const u8) u32 {
    const ptr: *const [4]u8 = @ptrCast(bytes.ptr);
    return std.mem.readInt(u32, ptr, .little);
}

pub fn decodeWav(allocator: std.mem.Allocator, bytes: []const u8) !AudioBuffer {
    if (bytes.len < 44) return error.InvalidWav;
    if (!std.mem.eql(u8, bytes[0..4], "RIFF") or !std.mem.eql(u8, bytes[8..12], "WAVE")) {
        return error.InvalidWav;
    }

    var offset: usize = 12;
    var format: ?u16 = null;
    var channels: u16 = 0;
    var sample_rate: u32 = 0;
    var bits_per_sample: u16 = 0;
    var data: ?[]const u8 = null;

    while (offset + 8 <= bytes.len) {
        const id = bytes[offset .. offset + 4];
        const length = readU32(bytes[offset + 4 .. offset + 8]);
        const payload_start = offset + 8;
        if (payload_start + length > bytes.len) return error.InvalidWav;
        const payload = bytes[payload_start .. payload_start + length];

        if (std.mem.eql(u8, id, "fmt ") and payload.len >= 16) {
            format = readU16(payload[0..2]);
            channels = readU16(payload[2..4]);
            sample_rate = readU32(payload[4..8]);
            bits_per_sample = readU16(payload[14..16]);
        } else if (std.mem.eql(u8, id, "data")) {
            data = payload;
        }
        offset = payload_start + length + (length % 2);
    }

    const samples_bytes = data orelse return error.InvalidWav;
    if (format == null or format.? != 1 or bits_per_sample != 16) return error.UnsupportedWav;
    if (channels == 0 or sample_rate == 0) return error.InvalidWav;
    if (samples_bytes.len % 2 != 0) return error.InvalidWav;

    const samples = try allocator.alloc(i16, samples_bytes.len / 2);
    errdefer allocator.free(samples);
    for (samples, 0..) |*sample, index| {
        sample.* = @bitCast(readU16(samples_bytes[index * 2 ..][0..2]));
    }
    return .{ .samples = samples, .sample_rate = sample_rate, .channels = channels };
}

pub fn decodeOgg(allocator: std.mem.Allocator, bytes: []const u8) !AudioBuffer {
    var source = MemorySource{ .bytes = bytes };
    var vf_storage: [8192]u8 align(16) = undefined;
    const vf: *vorbis.File = @ptrCast(&vf_storage);

    const opened = vorbis.ov_open_callbacks(
        &source,
        vf,
        null,
        0,
        .{
            .read = oggRead,
            .seek = oggSeek,
            .close = oggClose,
            .tell = oggTell,
        },
    );
    if (opened != 0) return error.InvalidOgg;
    defer _ = vorbis.ov_clear(vf);

    const info = vorbis.ov_info(vf, -1) orelse return error.InvalidOgg;
    var samples: std.ArrayList(i16) = .empty;
    errdefer samples.deinit(allocator);

    var pcm: [4096]u8 = undefined;
    var bitstream: c_int = 0;
    while (true) {
        const written = vorbis.ov_read(vf, &pcm, @intCast(pcm.len), 0, 2, 1, &bitstream);
        if (written <= 0) break;
        const count: usize = @intCast(written);
        if (count % 2 != 0) return error.InvalidOgg;
        var index: usize = 0;
        while (index < count) : (index += 2) {
            try samples.append(allocator, @bitCast(readU16(pcm[index..][0..2])));
        }
    }

    return .{
        .samples = try samples.toOwnedSlice(allocator),
        .sample_rate = @intCast(info.rate),
        .channels = @intCast(info.channels),
    };
}

pub fn decode(allocator: std.mem.Allocator, bytes: []const u8) !AudioBuffer {
    if (bytes.len >= 4 and std.mem.eql(u8, bytes[0..4], "RIFF")) {
        return decodeWav(allocator, bytes);
    }
    if (bytes.len >= 4 and std.mem.eql(u8, bytes[1..4], "Ogg")) {
        return decodeOgg(allocator, bytes);
    }
    return error.UnsupportedAudioFormat;
}

pub fn safeJoin(allocator: std.mem.Allocator, base: []const u8, sub: []const u8) ![]u8 {
    if (std.fs.path.isAbsolute(sub)) return error.ForbiddenPathComponent;
    var parts = std.mem.splitScalar(u8, sub, '/');
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, "..")) return error.ForbiddenPathComponent;
    }
    return std.fs.path.join(allocator, &.{ base, sub });
}

pub fn displayNameFromConfig(
    allocator: std.mem.Allocator,
    bytes: []const u8,
    fallback: []const u8,
) ![]u8 {
    var parsed = std.json.parseFromSlice(std.json.Value, allocator, bytes, .{}) catch {
        return allocator.dupe(u8, fallback);
    };
    defer parsed.deinit();
    if (parsed.value == .object) {
        if (parsed.value.object.get("name")) |value| {
            if (value == .string and value.string.len > 0) {
                return allocator.dupe(u8, value.string);
            }
        }
    }
    return allocator.dupe(u8, fallback);
}

pub fn packCandidates(
    allocator: std.mem.Allocator,
    id: []const u8,
    extra_dir: ?[]const u8,
    user_dir: []const u8,
) ![][]u8 {
    var result: std.ArrayList([]u8) = .empty;
    errdefer {
        for (result.items) |path| allocator.free(path);
        result.deinit(allocator);
    }

    if (extra_dir) |extra| {
        try result.append(allocator, try std.fs.path.join(allocator, &.{ extra, id }));
    }
    try result.append(allocator, try std.fs.path.join(allocator, &.{ user_dir, id }));
    const system_bases = [_][]const u8{
        "/usr/share/hibiki/sounds",
        "/usr/local/share/hibiki/sounds",
    };
    for (system_bases) |base| {
        try result.append(allocator, try std.fs.path.join(allocator, &.{ base, id }));
    }
    return try result.toOwnedSlice(allocator);
}

pub fn mixerAdd(destination: []i16, source: *Source, volume: f32) void {
    const gain = std.math.clamp(volume, 0.0, 1.0);
    for (destination) |*sample| {
        const next = source.nextSample() orelse break;
        const mixed = @as(f32, @floatFromInt(sample.*)) / 32767.0 + next * gain;
        sample.* = @intFromFloat(std.math.clamp(mixed, -1.0, 1.0) * 32767.0);
    }
}

fn wavFixture(allocator: std.mem.Allocator, samples: []const i16) ![]u8 {
    const data_len = samples.len * 2;
    var bytes = try allocator.alloc(u8, 44 + data_len);
    @memset(bytes, 0);
    @memcpy(bytes[0..4], "RIFF");
    std.mem.writeInt(u32, @ptrCast(bytes[4..8].ptr), @intCast(36 + data_len), .little);
    @memcpy(bytes[8..12], "WAVE");
    @memcpy(bytes[12..16], "fmt ");
    std.mem.writeInt(u32, @ptrCast(bytes[16..20].ptr), 16, .little);
    std.mem.writeInt(u16, @ptrCast(bytes[20..22].ptr), 1, .little);
    std.mem.writeInt(u16, @ptrCast(bytes[22..24].ptr), 2, .little);
    std.mem.writeInt(u32, @ptrCast(bytes[24..28].ptr), 48000, .little);
    std.mem.writeInt(u16, @ptrCast(bytes[34..36].ptr), 16, .little);
    @memcpy(bytes[36..40], "data");
    std.mem.writeInt(u32, @ptrCast(bytes[40..44].ptr), @intCast(data_len), .little);
    for (samples, 0..) |sample, index| {
        std.mem.writeInt(u16, @ptrCast(bytes[44 + index * 2 ..][0..2].ptr), @bitCast(sample), .little);
    }
    return bytes;
}

test "decode PCM WAV buffers and slice them" {
    const bytes = try wavFixture(std.testing.allocator, &.{ 0, 16384, -16384, 32767 });
    defer std.testing.allocator.free(bytes);

    var buffer = try decodeWav(std.testing.allocator, bytes);
    defer buffer.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(u32, 48000), buffer.sample_rate);
    try std.testing.expectEqual(@as(u16, 2), buffer.channels);
    try std.testing.expectEqualSlices(i16, &.{ 0, 16384, -16384, 32767 }, buffer.samples);

    var source = buffer.source(.{ .duration_ms = 1000 });
    try std.testing.expectEqual(@as(usize, 2), source.remainingFrames());
    try std.testing.expect(source.nextSample() != null);
}

test "pack paths reject traversal and read display names" {
    try std.testing.expectError(
        error.ForbiddenPathComponent,
        safeJoin(std.testing.allocator, "/sounds", "../secret"),
    );
    try std.testing.expectError(
        error.ForbiddenPathComponent,
        safeJoin(std.testing.allocator, "/sounds", "/etc/passwd"),
    );

    const path = try safeJoin(std.testing.allocator, "/sounds", "cherrymx/config.json");
    defer std.testing.allocator.free(path);
    try std.testing.expectEqualStrings("/sounds/cherrymx/config.json", path);

    const name = try displayNameFromConfig(
        std.testing.allocator,
        "{\"name\":\"Cherry MX\"}",
        "id",
    );
    defer std.testing.allocator.free(name);
    try std.testing.expectEqualStrings("Cherry MX", name);
}

test "pack candidate order prefers extra then user then system" {
    const paths = try packCandidates(std.testing.allocator, "pack", "/extra", "/user");
    defer {
        for (paths) |path| std.testing.allocator.free(path);
        std.testing.allocator.free(paths);
    }
    try std.testing.expectEqualStrings("/extra/pack", paths[0]);
    try std.testing.expectEqualStrings("/user/pack", paths[1]);
    try std.testing.expectEqualStrings("/usr/share/hibiki/sounds/pack", paths[2]);
}

test "mixer sums normalized samples with volume" {
    var destination: [4]i16 = @splat(0);
    var source = Source{
        .samples = &.{ 16384, 16384 },
        .position = 0,
        .end = 2,
        .sample_rate = 48000,
        .channels = 1,
    };
    mixerAdd(&destination, &source, 0.5);
    try std.testing.expect(destination[0] > 0);
    try std.testing.expectEqual(@as(i16, 0), destination[2]);
}

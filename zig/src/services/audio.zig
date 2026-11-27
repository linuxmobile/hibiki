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
        seek: *const fn (?*anyopaque, i64, c_int) callconv(.c) c_int,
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

pub const BuiltinPack = struct {
    id: []const u8,
    label: []const u8,
};

pub const builtin_dir = "src/assets/builtin-sounds";

pub fn builtinDirs(allocator: std.mem.Allocator, io: std.Io) ![][]u8 {
    var result: std.ArrayList([]u8) = .empty;
    errdefer {
        for (result.items) |path| allocator.free(path);
        result.deinit(allocator);
    }

    if (std.c.getenv("HIBIKI_BUILTIN_SOUNDS_DIR")) |raw| {
        const value = std.mem.span(raw);
        if (value.len > 0) try result.append(allocator, try allocator.dupe(u8, value));
    }
    if (std.c.getenv("HIBIKI_SOURCE_ASSETS_DIR")) |raw| {
        const value = std.mem.span(raw);
        if (value.len > 0) {
            try result.append(allocator, try std.fs.path.join(allocator, &.{ value, "builtin-sounds" }));
        }
    }

    var exe_buffer: [4096]u8 = undefined;
    if (std.Io.Dir.readLinkAbsolute(io, "/proc/self/exe", &exe_buffer)) |length| {
        if (std.fs.path.dirname(exe_buffer[0..length])) |exe_dir| {
            try result.append(allocator, try std.fs.path.join(allocator, &.{ exe_dir, "..", "..", "src", "assets", "builtin-sounds" }));
        }
    } else |_| {}

    try result.append(allocator, try allocator.dupe(u8, builtin_dir));
    try result.append(allocator, try allocator.dupe(u8, "/usr/share/hibiki/builtin-sounds"));
    try result.append(allocator, try allocator.dupe(u8, "/usr/local/share/hibiki/builtin-sounds"));
    return try result.toOwnedSlice(allocator);
}

pub const builtin_packs = [_]BuiltinPack{
    .{ .id = "cherrymx-blue-abs", .label = "CherryMX Blue - ABS keycaps" },
    .{ .id = "cherrymx-brown-abs", .label = "CherryMX Brown - ABS keycaps" },
    .{ .id = "cherrymx-red-abs", .label = "CherryMX Red - ABS keycaps" },
    .{ .id = "eg-oreo", .label = "EG Oreo" },
    .{ .id = "nk-cream", .label = "NK Cream" },
};

pub const PackInfo = struct {
    id: []const u8,
    label: []const u8,
    /// Null for a built-in pack described in `builtin_packs`.
    path: ?[]const u8 = null,
    /// Index into `builtin_packs` for a built-in pack.
    builtin: ?usize = null,
};

pub const PackList = struct {
    items: []PackInfo = &.{},

    pub fn deinit(self: *PackList, allocator: std.mem.Allocator) void {
        for (self.items) |pack| {
            if (pack.builtin == null) allocator.free(pack.id);
            if (pack.builtin == null) allocator.free(pack.label);
            if (pack.path) |path| allocator.free(path);
        }
        allocator.free(self.items);
        self.* = .{};
    }
};

fn scanPackDir(
    allocator: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
    seen: *std.StringHashMap(void),
    packs: *std.ArrayList(PackInfo),
) void {
    const dir = if (std.fs.path.isAbsolute(path))
        std.Io.Dir.openDirAbsolute(io, path, .{ .iterate = true }) catch return
    else
        std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch return;
    defer dir.close(io);
    var iterator = dir.iterate();
    while (iterator.next(io) catch null) |entry| {
        if (entry.kind != .directory) continue;
        const id = allocator.dupe(u8, entry.name) catch continue;
        if (seen.contains(id)) {
            allocator.free(id);
            continue;
        }
        const config_path = std.fs.path.join(allocator, &.{ path, entry.name, "config.json" }) catch {
            allocator.free(id);
            continue;
        };
        defer allocator.free(config_path);
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, config_path, allocator, .limited(256 << 10)) catch {
            allocator.free(id);
            continue;
        };
        defer allocator.free(bytes);
        const label = displayNameFromConfig(allocator, bytes, id) catch {
            allocator.free(id);
            continue;
        };
        const pack_path = std.fs.path.join(allocator, &.{ path, entry.name }) catch {
            allocator.free(id);
            allocator.free(label);
            continue;
        };
        seen.put(id, {}) catch {
            allocator.free(id);
            allocator.free(label);
            allocator.free(pack_path);
            continue;
        };
        packs.append(allocator, .{ .id = id, .label = label, .path = pack_path }) catch {
            allocator.free(id);
            allocator.free(label);
            allocator.free(pack_path);
            continue;
        };
    }
}

fn lessPack(_: void, a: PackInfo, b: PackInfo) bool {
    return std.ascii.lessThanIgnoreCase(a.label, b.label);
}

pub fn listPacks(allocator: std.mem.Allocator, io: std.Io, extra_dir: ?[]const u8) !PackList {
    var packs: std.ArrayList(PackInfo) = .empty;
    errdefer {
        for (packs.items) |pack| {
            if (pack.builtin == null) allocator.free(pack.id);
            if (pack.builtin == null) allocator.free(pack.label);
            if (pack.path) |path| allocator.free(path);
        }
        packs.deinit(allocator);
    }
    var seen = std.StringHashMap(void).init(allocator);
    defer seen.deinit();

    for (builtin_packs, 0..) |builtin, index| {
        seen.put(builtin.id, {}) catch {};
        try packs.append(allocator, .{
            .id = builtin.id,
            .label = builtin.label,
            .builtin = index,
        });
    }

    if (extra_dir) |extra| scanPackDir(allocator, io, extra, &seen, &packs);
    if (std.c.getenv("HIBIKI_SOUNDS_DIR")) |raw| {
        const path = std.mem.span(raw);
        if (path.len > 0) scanPackDir(allocator, io, path, &seen, &packs);
    }
    if (std.c.getenv("HOME")) |raw| {
        const path = std.fs.path.join(allocator, &.{ std.mem.span(raw), ".local", "share", "hibiki", "sounds" }) catch "";
        defer if (path.len > 0) allocator.free(path);
        if (path.len > 0) scanPackDir(allocator, io, path, &seen, &packs);
    }
    scanPackDir(allocator, io, "/usr/share/hibiki/sounds", &seen, &packs);
    scanPackDir(allocator, io, "/usr/local/share/hibiki/sounds", &seen, &packs);
    scanPackDir(allocator, io, "src/assets/sounds", &seen, &packs);

    std.mem.sort(PackInfo, packs.items, {}, lessPack);
    return .{ .items = try packs.toOwnedSlice(allocator) };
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

test "discovering packs includes every embedded built-in" {
    var list = try listPacks(std.testing.allocator, std.testing.io, null);
    defer list.deinit(std.testing.allocator);
    try std.testing.expect(list.items.len >= builtin_packs.len);
    var found_oreo = false;
    for (list.items) |pack| {
        if (std.mem.eql(u8, pack.id, "eg-oreo")) {
            found_oreo = true;
            try std.testing.expectEqualStrings("EG Oreo", pack.label);
        }
    }
    try std.testing.expect(found_oreo);
}

test "built-in dirs include an absolute executable-relative path" {
    const dirs = try builtinDirs(std.testing.allocator, std.testing.io);
    defer {
        for (dirs) |dir| std.testing.allocator.free(dir);
        std.testing.allocator.free(dirs);
    }
    var found = false;
    for (dirs) |dir| {
        if (std.fs.path.isAbsolute(dir) and std.mem.endsWith(u8, dir, "src/assets/builtin-sounds")) found = true;
    }
    try std.testing.expect(found);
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

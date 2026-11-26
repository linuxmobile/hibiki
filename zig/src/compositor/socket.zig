//! Line-oriented Unix socket helpers shared by compositor clients.
const std = @import("std");

pub const request_buffer_size = 1024;
pub const line_buffer_size = 64 * 1024;

pub fn socketExists(io: std.Io, path: []const u8) bool {
    if (path.len == 0) return false;
    std.Io.Dir.accessAbsolute(io, path, .{}) catch return false;
    return true;
}

pub fn dupeLine(allocator: std.mem.Allocator, line: []const u8) ![]u8 {
    return allocator.dupe(u8, std.mem.trimRight(u8, line, "\r"));
}

pub const LineClient = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    path: []const u8,

    pub fn requestLine(self: LineClient, request: []const u8) ![]u8 {
        const address = try std.Io.net.UnixAddress.init(self.path);
        const stream = try address.connect(self.io);
        defer stream.close(self.io);

        var write_buffer: [request_buffer_size]u8 = undefined;
        var writer = stream.writer(self.io, &write_buffer);
        try writer.writeAll(request);
        try writer.writeByte('\n');
        try writer.flush();

        var read_buffer: [line_buffer_size]u8 = undefined;
        var reader = stream.reader(self.io, &read_buffer);
        return dupeLine(self.allocator, try reader.takeDelimiterExclusive('\n'));
    }
};

pub const EventStream = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    stream: std.Io.net.Stream,
    read_buffer: []u8,
    write_buffer: []u8,
    reader: std.Io.Reader,
    writer: std.Io.Writer,

    pub fn connect(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !EventStream {
        const address = try std.Io.net.UnixAddress.init(path);
        const stream = try address.connect(io);
        errdefer stream.close(io);

        const read_buffer = try allocator.alloc(u8, line_buffer_size);
        errdefer allocator.free(read_buffer);
        const write_buffer = try allocator.alloc(u8, request_buffer_size);
        errdefer allocator.free(write_buffer);

        return .{
            .io = io,
            .allocator = allocator,
            .stream = stream,
            .read_buffer = read_buffer,
            .write_buffer = write_buffer,
            .reader = stream.reader(io, read_buffer),
            .writer = stream.writer(io, write_buffer),
        };
    }

    pub fn deinit(self: *EventStream) void {
        self.stream.close(self.io);
        self.allocator.free(self.read_buffer);
        self.allocator.free(self.write_buffer);
    }

    pub fn writeLine(self: *EventStream, line: []const u8) !void {
        try self.writer.writeAll(line);
        try self.writer.writeByte('\n');
        try self.writer.flush();
    }

    pub fn readLine(self: *EventStream) ![]u8 {
        return dupeLine(self.allocator, try self.reader.takeDelimiterExclusive('\n'));
    }
};

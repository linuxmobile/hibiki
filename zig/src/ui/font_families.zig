//! System font family discovery for the settings pickers.
const std = @import("std");
const ui = @import("nanoui").ui;

const generics = [_][]const u8{ "Sans", "Serif", "Monospace" };

const fallback = [_][]const u8{
    "Adwaita Sans",
    "Adwaita Mono",
    "DejaVu Sans",
    "DejaVu Sans Mono",
    "DejaVu Serif",
    "Liberation Sans",
    "Liberation Mono",
    "Liberation Serif",
    "Noto Sans",
    "Noto Sans Mono",
    "Noto Serif",
};

pub const List = struct {
    items: []const []const u8 = &.{},

    pub fn deinit(self: *List, allocator: std.mem.Allocator) void {
        for (self.items) |item| allocator.free(item);
        allocator.free(self.items);
        self.* = .{};
    }
};

pub fn registerOpenTypeFaces(allocator: std.mem.Allocator, io: std.Io) void {
    const result = std.process.run(allocator, io, .{
        .argv = &.{ "fc-list", "--format=%{family}\t%{weight}\t%{slant}\t%{file}\n" },
        .stdout_limit = .limited(1 << 20),
        .stderr_limit = .nothing,
    }) catch return;
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);
    switch (result.term) {
        .exited => |code| if (code != 0) return,
        else => return,
    }

    var seen = std.StringHashMap(void).init(allocator);
    defer seen.deinit();
    var lines = std.mem.splitScalar(u8, result.stdout, '\n');
    while (lines.next()) |line| {
        var fields = std.mem.splitScalar(u8, line, '\t');
        const families = fields.next() orelse continue;
        const weight_text = fields.next() orelse continue;
        const slant_text = fields.next() orelse continue;
        const file = fields.next() orelse continue;
        if (!std.ascii.eqlIgnoreCase(std.fs.path.extension(file), ".otf")) continue;
        if (seen.contains(file)) continue;
        seen.put(file, {}) catch continue;

        const weight = cssWeight(std.mem.trim(u8, weight_text, " \r"));
        const italic = !std.mem.eql(u8, std.mem.trim(u8, slant_text, " \r"), "0");
        {
            const bytes = std.Io.Dir.cwd().readFileAlloc(io, file, allocator, .limited(16 << 20)) catch continue;
            defer allocator.free(bytes);
            var names = std.mem.splitScalar(u8, families, ',');
            while (names.next()) |raw| {
                const name = std.mem.trim(u8, raw, " \r");
                if (name.len == 0) continue;
                ui.registerFontFace(allocator, .{
                    .family = name,
                    .bytes = bytes,
                    .weight = .{ weight, weight },
                    .italic = italic,
                    .order = 1,
                }) catch {};
            }
        }
    }
}

fn cssWeight(raw: []const u8) u16 {
    const fc_weight = std.fmt.parseInt(u16, raw, 10) catch return 400;
    return @intCast(@min(@as(u32, fc_weight) * 5, 1000));
}

pub fn load(allocator: std.mem.Allocator, io: std.Io) List {
    const result = std.process.run(allocator, io, .{
        .argv = &.{ "fc-list", "--format=%{family}\n" },
        .stdout_limit = .limited(1 << 20),
        .stderr_limit = .nothing,
    }) catch return copyFallback(allocator);
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);
    switch (result.term) {
        .exited => |code| if (code != 0) return copyFallback(allocator),
        else => return copyFallback(allocator),
    }
    return parse(allocator, result.stdout) catch copyFallback(allocator);
}

pub fn parse(allocator: std.mem.Allocator, output: []const u8) !List {
    var found: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (found.items) |item| allocator.free(item);
        found.deinit(allocator);
    }

    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |line| {
        var names = std.mem.splitScalar(u8, line, ',');
        while (names.next()) |raw| {
            const name = std.mem.trim(u8, raw, " \t\r");
            if (name.len == 0 or !supported(name)) continue;
            try found.append(allocator, try allocator.dupe(u8, name));
        }
    }

    for (generics) |name| {
        var present = false;
        for (found.items) |item| {
            if (std.mem.eql(u8, item, name)) {
                present = true;
                break;
            }
        }
        if (!present) try found.append(allocator, try allocator.dupe(u8, name));
    }

    std.mem.sort([]const u8, found.items, {}, lessThan);
    var write: usize = 0;
    for (found.items) |item| {
        if (write > 0 and std.mem.eql(u8, found.items[write - 1], item)) {
            allocator.free(item);
            continue;
        }
        found.items[write] = item;
        write += 1;
    }
    found.items.len = write;
    return .{ .items = try found.toOwnedSlice(allocator) };
}

fn supported(name: []const u8) bool {
    if (std.mem.startsWith(u8, name, "Noto Sans ") or
        std.mem.startsWith(u8, name, "Noto Serif "))
    {
        const allowed = [_][]const u8{
            "Noto Sans",
            "Noto Serif",
            "Noto Sans Mono",
            "Noto Serif Mono",
            "Noto Sans Display",
            "Noto Serif Display",
        };
        for (allowed) |item| {
            if (std.mem.eql(u8, name, item)) return true;
        }
        return false;
    }
    return true;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

fn copyFallback(allocator: std.mem.Allocator) List {
    var items = allocator.alloc([]const u8, fallback.len + generics.len) catch return .{};
    for (fallback, 0..) |name, index| {
        items[index] = allocator.dupe(u8, name) catch {
            allocator.free(items);
            return .{};
        };
    }
    for (generics, 0..) |name, index| {
        items[fallback.len + index] = allocator.dupe(u8, name) catch {
            allocator.free(items);
            return .{};
        };
    }
    return .{ .items = items };
}

test "parses family aliases, removes duplicates and filters Noto variants" {
    const allocator = std.testing.allocator;
    var list = try parse(
        allocator,
        "Adwaita Sans,DejaVu Sans\n" ++
            "DejaVu Sans\n" ++
            "Noto Sans Bengali,Noto Sans\n" ++
            "Noto Sans Mono\n" ++
            "Fira Sans\n",
    );
    defer list.deinit(allocator);

    try std.testing.expectEqual(@as(usize, 8), list.items.len);
    try std.testing.expectEqualStrings("Adwaita Sans", list.items[0]);
    try std.testing.expectEqualStrings("DejaVu Sans", list.items[1]);
    try std.testing.expectEqualStrings("Fira Sans", list.items[2]);
    try std.testing.expectEqualStrings("Monospace", list.items[3]);
    try std.testing.expectEqualStrings("Noto Sans", list.items[4]);
    try std.testing.expectEqualStrings("Noto Sans Mono", list.items[5]);
    try std.testing.expectEqualStrings("Sans", list.items[6]);
    try std.testing.expectEqualStrings("Serif", list.items[7]);
}

test "system font discovery returns a usable list" {
    var list = load(std.testing.allocator, std.testing.io);
    defer list.deinit(std.testing.allocator);
    try std.testing.expect(list.items.len > 0);
}

test "fontconfig weights map to CSS weights" {
    try std.testing.expectEqual(@as(u16, 400), cssWeight("80"));
    try std.testing.expectEqual(@as(u16, 500), cssWeight("100"));
    try std.testing.expectEqual(@as(u16, 1000), cssWeight("205"));
    try std.testing.expectEqual(@as(u16, 400), cssWeight("bogus"));
}

test "empty font output still offers generic aliases" {
    const allocator = std.testing.allocator;
    var list = try parse(allocator, "");
    defer list.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 3), list.items.len);
    try std.testing.expectEqualStrings("Monospace", list.items[0]);
    try std.testing.expectEqualStrings("Sans", list.items[1]);
    try std.testing.expectEqualStrings("Serif", list.items[2]);
}

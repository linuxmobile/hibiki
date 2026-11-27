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

const max_faces = 4;

const Face = struct {
    file: []const u8,
    fc_weight: u16,
    italic: bool,
};

fn familyMatches(families: []const u8, wanted: []const u8) bool {
    var names = std.mem.splitScalar(u8, families, ',');
    while (names.next()) |raw| {
        if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, raw, " \t\r"), wanted)) return true;
    }
    return false;
}

fn weightDistance(weight: u16, target: u16) u16 {
    return @intCast(@abs(@as(i32, weight) - @as(i32, target)));
}

/// At most one regular and one bold face, upright and italic, of the wanted
/// family. nanoui indexes TTF and TTC itself; only OTF needs a registered face.
fn selectFaces(output: []const u8, wanted: []const u8) [max_faces]?Face {
    var chosen: [max_faces]?Face = undefined;
    @memset(&chosen, null);
    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |line| {
        var fields = std.mem.splitScalar(u8, line, '\t');
        const families = fields.next() orelse continue;
        if (!familyMatches(families, wanted)) continue;
        _ = fields.next();
        _ = fields.next();
        const path = fields.next() orelse continue;
        const ext = std.fs.path.extension(path);
        if (std.ascii.eqlIgnoreCase(ext, ".ttf") or std.ascii.eqlIgnoreCase(ext, ".ttc")) return chosen;
    }

    lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |line| {
        var fields = std.mem.splitScalar(u8, line, '\t');
        const families = fields.next() orelse continue;
        const weight_text = fields.next() orelse continue;
        const slant_text = fields.next() orelse continue;
        const file = fields.next() orelse continue;
        if (!familyMatches(families, wanted)) continue;
        if (!std.ascii.eqlIgnoreCase(std.fs.path.extension(file), ".otf")) continue;
        const fc_weight = std.fmt.parseInt(u16, std.mem.trim(u8, weight_text, " \r"), 10) catch 80;
        const italic = !std.mem.eql(u8, std.mem.trim(u8, slant_text, " \r"), "0");
        const slot: usize = (if (italic) @as(usize, 2) else 0) + (if (fc_weight >= 150) @as(usize, 1) else 0);
        const target: u16 = if (slot % 2 == 0) 80 else 200;
        if (chosen[slot]) |current| {
            if (weightDistance(fc_weight, target) >= weightDistance(current.fc_weight, target)) continue;
        }
        var duplicate = false;
        for (chosen[0..slot]) |other| {
            if (other) |o| {
                if (std.mem.eql(u8, o.file, file)) {
                    duplicate = true;
                    break;
                }
            }
        }
        if (duplicate) continue;
        chosen[slot] = .{ .file = file, .fc_weight = fc_weight, .italic = italic };
    }
    return chosen;
}

/// Registers OTF families only when a view actually uses them, and never more
/// than four faces per family. Eagerly registering every font on the system
/// kept hundreds of megabytes of font data alive for the whole process.
pub const Registrar = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    seen: std.StringHashMap(void),

    pub fn init(allocator: std.mem.Allocator, io: std.Io) Registrar {
        return .{ .allocator = allocator, .io = io, .seen = std.StringHashMap(void).init(allocator) };
    }

    pub fn deinit(self: *Registrar) void {
        var it = self.seen.keyIterator();
        while (it.next()) |key| self.allocator.free(key.*);
        self.seen.deinit();
    }

    pub fn registerFamily(self: *Registrar, family: []const u8) void {
        if (family.len == 0 or self.seen.contains(family)) return;
        for (generics) |generic| {
            if (std.ascii.eqlIgnoreCase(generic, family)) return;
        }
        const name = self.allocator.dupe(u8, family) catch return;
        errdefer self.allocator.free(name);
        self.seen.put(name, {}) catch return;

        const pattern = std.fmt.allocPrint(self.allocator, ":family={s}", .{family}) catch return;
        defer self.allocator.free(pattern);
        const result = std.process.run(self.allocator, self.io, .{
            .argv = &.{ "fc-list", "--format=%{family}\t%{weight}\t%{slant}\t%{file}\n", pattern },
            .stdout_limit = .limited(256 << 10),
            .stderr_limit = .nothing,
        }) catch return;
        defer self.allocator.free(result.stdout);
        defer self.allocator.free(result.stderr);
        switch (result.term) {
            .exited => |code| if (code != 0) return,
            else => return,
        }

        const faces = selectFaces(result.stdout, family);
        for (faces) |maybe| {
            const face = maybe orelse continue;
            const bytes = std.Io.Dir.cwd().readFileAlloc(self.io, face.file, self.allocator, .limited(16 << 20)) catch continue;
            defer self.allocator.free(bytes);
            ui.registerFontFace(self.allocator, .{
                .family = name,
                .bytes = bytes,
                .weight = .{ faceWeight(face.fc_weight), faceWeight(face.fc_weight) },
                .italic = face.italic,
                .order = 1,
            }) catch {};
        }
    }
};

fn faceWeight(fc_weight: u16) u16 {
    return @intCast(@min(@as(u32, fc_weight) * 5, 1000));
}

fn cssWeight(raw: []const u8) u16 {
    const fc_weight = std.fmt.parseInt(u16, raw, 10) catch return 400;
    return faceWeight(fc_weight);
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

test "face selection keeps only the closest four OTF faces of one family" {
    const output =
        "Noto Sans\t80\t0\t/a.otf\n" ++
        "Noto Sans,Symbols\t80\t0\t/b.otf\n" ++
        "Noto Sans\t100\t0\t/c.otf\n" ++
        "Noto Sans\t200\t0\t/d.otf\n" ++
        "Noto Sans\t80\t1\t/e.otf\n" ++
        "Noto Sans\t200\t1\t/f.otf\n" ++
        "Other\t80\t0\t/g.otf\n";
    const faces = selectFaces(output, "Noto Sans");
    try std.testing.expectEqualStrings("/a.otf", faces[0].?.file);
    try std.testing.expectEqualStrings("/d.otf", faces[1].?.file);
    try std.testing.expectEqualStrings("/e.otf", faces[2].?.file);
    try std.testing.expectEqualStrings("/f.otf", faces[3].?.file);

    const aliased = selectFaces(output, "Symbols");
    try std.testing.expectEqualStrings("/b.otf", aliased[0].?.file);
    try std.testing.expect(aliased[1] == null);
}

test "families with indexed TTF faces need no registered OTF faces" {
    const output =
        "Noto Sans\t80\t0\t/a.otf\n" ++
        "Noto Sans\t80\t0\t/b.ttf\n";
    const faces = selectFaces(output, "Noto Sans");
    for (faces) |face| try std.testing.expect(face == null);
}

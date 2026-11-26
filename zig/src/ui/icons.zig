//! Freedesktop icon theme lookup and tray icon colors.
const std = @import("std");

pub const Theme = enum { light, dark };

pub const TrayColors = struct {
    foreground: []const u8,
    background: []const u8,
};

pub fn trayColors(theme: Theme) TrayColors {
    return switch (theme) {
        .dark => .{ .foreground = "#ffffff", .background = "#2e3436" },
        .light => .{ .foreground = "#2e3436", .background = "#ffffff" },
    };
}

pub fn parseHexColor(hex: []const u8) ?[3]u8 {
    if (hex.len != 7 or hex[0] != '#') return null;
    const nibble = struct {
        fn at(byte: u8) ?u8 {
            return std.fmt.charToDigit(byte, 16) catch null;
        }
    }.at;
    return .{
        (nibble(hex[1]) orelse return null) << 4 | (nibble(hex[2]) orelse return null),
        (nibble(hex[3]) orelse return null) << 4 | (nibble(hex[4]) orelse return null),
        (nibble(hex[5]) orelse return null) << 4 | (nibble(hex[6]) orelse return null),
    };
}

pub const Env = struct {
    data_home: ?[]const u8 = null,
    data_dirs: []const []const u8 = &.{},

    pub fn fromGlobal() Env {
        const data_home = std.process.getEnvVarOwned(std.heap.page_allocator, "XDG_DATA_HOME") catch null;
        const data_dirs_raw = std.process.getEnvVarOwned(
            std.heap.page_allocator,
            "XDG_DATA_DIRS",
        ) catch null;
        var dirs: std.ArrayList([]const u8) = .empty;
        if (data_dirs_raw) |raw| {
            var iterator = std.mem.splitScalar(u8, raw, ':');
            while (iterator.next()) |entry| {
                if (entry.len == 0) continue;
                dirs.append(std.heap.page_allocator, entry) catch {};
            }
        }
        return .{ .data_home = data_home, .data_dirs = dirs.items };
    }
};

pub const Index = struct {
    name: []u8 = &.{},
    inherits: std.ArrayList([]u8),
    directories: std.ArrayList([]u8),

    pub fn init() Index {
        return .{
            .inherits = .empty,
            .directories = .empty,
        };
    }

    pub fn deinit(self: *Index, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        for (self.inherits.items) |item| allocator.free(item);
        for (self.directories.items) |item| allocator.free(item);
        self.inherits.deinit(allocator);
        self.directories.deinit(allocator);
    }
};

fn commaList(allocator: std.mem.Allocator, text: []const u8) !std.ArrayList([]u8) {
    var result: std.ArrayList([]u8) = .empty;
    errdefer {
        for (result.items) |item| allocator.free(item);
        result.deinit(allocator);
    }
    var iterator = std.mem.splitScalar(u8, text, ',');
    while (iterator.next()) |raw| {
        const entry = std.mem.trim(u8, raw, " \t\r");
        if (entry.len == 0) continue;
        try result.append(allocator, try allocator.dupe(u8, entry));
    }
    return result;
}

pub fn parseIndex(allocator: std.mem.Allocator, contents: []const u8) !Index {
    var result = Index.init();
    errdefer result.deinit(allocator);

    var section: []const u8 = "";
    var lines = std.mem.splitScalar(u8, contents, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#' or line[0] == ';') continue;
        if (line[0] == '[' and line[line.len - 1] == ']') {
            section = line[1 .. line.len - 1];
            continue;
        }
        const equals = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        const key = std.mem.trim(u8, line[0..equals], " \t");
        const value = std.mem.trim(u8, line[equals + 1 ..], " \t");

        if (std.mem.eql(u8, section, "Icon Theme") or
            std.mem.startsWith(u8, section, "Icon Theme "))
        {
            if (std.mem.eql(u8, key, "Name")) {
                allocator.free(result.name);
                result.name = try allocator.dupe(u8, value);
            } else if (std.mem.eql(u8, key, "Inherits")) {
                var inherited = try commaList(allocator, value);
                defer inherited.deinit(allocator);
                for (inherited.items) |item| try result.inherits.append(allocator, item);
            } else if (std.mem.eql(u8, key, "Directories")) {
                var directories = try commaList(allocator, value);
                defer directories.deinit(allocator);
                for (directories.items) |item| try result.directories.append(allocator, item);
            }
        }
    }
    return result;
}

fn themeBases(
    allocator: std.mem.Allocator,
    env: Env,
    theme: []const u8,
    out: *std.ArrayList([]u8),
) !void {
    var bases: std.ArrayList([]const u8) = .empty;
    defer bases.deinit(allocator);
    if (env.data_home) |home| try bases.append(allocator, home);
    for (env.data_dirs) |dir| try bases.append(allocator, dir);

    for (bases.items) |base| {
        try out.append(allocator, try std.fs.path.join(allocator, &.{ base, "icons", theme }));
    }
}

pub fn themeDirs(
    allocator: std.mem.Allocator,
    env: Env,
    theme: []const u8,
    index: *const Index,
) ![][]u8 {
    var result: std.ArrayList([]u8) = .empty;
    errdefer {
        for (result.items) |item| allocator.free(item);
        result.deinit(allocator);
    }
    try themeBases(allocator, env, theme, &result);
    for (index.inherits.items) |parent| {
        try themeBases(allocator, env, parent, &result);
    }
    return try result.toOwnedSlice(allocator);
}

fn directorySize(name: []const u8) ?u32 {
    var iterator = std.mem.splitScalar(u8, name, 'x');
    const first = iterator.next() orelse return null;
    return std.fmt.parseInt(u32, first, 10) catch null;
}

pub fn iconCandidates(
    allocator: std.mem.Allocator,
    env: Env,
    theme: []const u8,
    index: *const Index,
    icon: []const u8,
    size: u32,
) ![][]u8 {
    const bases = try themeDirs(allocator, env, theme, index);
    defer {
        for (bases) |base| allocator.free(base);
        allocator.free(bases);
    }

    var result: std.ArrayList([]u8) = .empty;
    errdefer {
        for (result.items) |item| allocator.free(item);
        result.deinit(allocator);
    }
    for (bases) |base| {
        for (index.directories.items) |directory| {
            const rated = directorySize(directory) orelse continue;
            if (rated < size / 2 or rated > size * 2) continue;
            for ([_][]const u8{ ".svg", ".png" }) |extension| {
                const filename = try std.fmt.allocPrint(allocator, "{s}{s}", .{ icon, extension });
                defer allocator.free(filename);
                try result.append(allocator, try std.fs.path.join(
                    allocator,
                    &.{ base, directory, filename },
                ));
            }
        }
    }
    return try result.toOwnedSlice(allocator);
}

pub fn resolveIcon(
    allocator: std.mem.Allocator,
    io: std.Io,
    env: Env,
    theme: []const u8,
    index: *const Index,
    icon: []const u8,
    size: u32,
) !?[]u8 {
    const candidates = try iconCandidates(allocator, env, theme, index, icon, size);
    defer {
        for (candidates) |candidate| allocator.free(candidate);
        allocator.free(candidates);
    }
    for (candidates) |candidate| {
        std.Io.Dir.accessAbsolute(io, candidate, .{}) catch continue;
        return try allocator.dupe(u8, candidate);
    }
    return null;
}

test "tray icon colors follow the desktop theme" {
    try std.testing.expectEqualStrings("#ffffff", trayColors(.dark).foreground);
    try std.testing.expectEqualStrings("#2e3436", trayColors(.dark).background);
    try std.testing.expectEqualStrings("#2e3436", trayColors(.light).foreground);
    try std.testing.expectEqualStrings("#ffffff", trayColors(.light).background);
}

test "parse hex colors for tray icons" {
    try std.testing.expectEqual([3]u8{ 0x2e, 0x34, 0x36 }, parseHexColor("#2e3436").?);
    try std.testing.expect(parseHexColor("not-a-color") == null);
}

test "parse icon theme inheritance and directories" {
    const contents =
        \\[Icon Theme]
        \\Name=Adwaita
        \\Inherits=Freedesktop,hicolor
        \\Directories=16x16/apps,22x22/apps, scalable/apps
        \\
    ;
    var index = try parseIndex(std.testing.allocator, contents);
    defer index.deinit(std.testing.allocator);

    try std.testing.expectEqualStrings("Adwaita", index.name);
    try std.testing.expectEqual(@as(usize, 2), index.inherits.items.len);
    try std.testing.expectEqualStrings("Freedesktop", index.inherits.items[0]);
    try std.testing.expectEqual(@as(usize, 3), index.directories.items.len);
    try std.testing.expectEqualStrings("22x22/apps", index.directories.items[1]);
}

test "icon candidates search theme then inherited themes" {
    var index = try parseIndex(std.testing.allocator,
        \\[Icon Theme]
        \\Inherits=hicolor
        \\Directories=22x22/apps,64x64/apps
        \\
    );
    defer index.deinit(std.testing.allocator);

    const env = Env{ .data_home = "/home/user/.local/share", .data_dirs = &.{} };
    const paths = try iconCandidates(std.testing.allocator, env, "Adwaita", &index, "edit", 22);
    defer {
        for (paths) |path| std.testing.allocator.free(path);
        std.testing.allocator.free(paths);
    }

    try std.testing.expectEqualStrings(
        "/home/user/.local/share/icons/Adwaita/22x22/apps/edit.svg",
        paths[0],
    );
    var found_parent = false;
    for (paths) |path| {
        if (std.mem.indexOf(u8, path, "/icons/hicolor/")) |_| found_parent = true;
    }
    try std.testing.expect(found_parent);
}

//! GTK theme colors for the feedback pills, read from the active theme.
const std = @import("std");

pub const Palette = struct {
    background: [3]u8,
    foreground: [3]u8,
    accent_background: ?[3]u8 = null,
    accent_foreground: ?[3]u8 = null,
};

const Rgba = extern struct {
    r: f32,
    g: f32,
    b: f32,
    a: f32,
};

const InitCheck = *const fn () callconv(.c) c_int;
const LabelNew = *const fn ([*:0]const u8) callconv(.c) ?*anyopaque;
const WidgetStyleContext = *const fn (?*anyopaque) callconv(.c) ?*anyopaque;
const NewContext = *const fn () callconv(.c) ?*anyopaque;
const LookupColor = *const fn (?*anyopaque, [*:0]const u8, *Rgba) callconv(.c) c_int;
const Unref = *const fn (?*anyopaque) callconv(.c) void;

fn channels(value: Rgba) [3]u8 {
    const channel = struct {
        fn convert(v: f32) u8 {
            return @intFromFloat(@round(@min(@max(v, 0), 1) * 255));
        }
    }.convert;
    return .{ channel(value.r), channel(value.g), channel(value.b) };
}

pub fn colors() ?Palette {
    var gtk = std.DynLib.open("libgtk-4.so.1") catch return null;
    defer gtk.close();
    var gobject = std.DynLib.open("libgobject-2.0.so.0") catch null;
    defer {
        if (gobject) |*library| library.close();
    }

    const lookup_color = gtk.lookup(LookupColor, "gtk_style_context_lookup_color") orelse return null;
    var unref: ?Unref = null;
    if (gobject) |*library| unref = library.lookup(Unref, "g_object_unref");
    if (gtk.lookup(InitCheck, "gtk_init_check")) |init| {
        if (init() == 0) return null;
    }

    var widget: ?*anyopaque = null;
    var context: ?*anyopaque = null;
    if (gtk.lookup(LabelNew, "gtk_label_new")) |label_new| {
        if (gtk.lookup(WidgetStyleContext, "gtk_widget_get_style_context")) |style_context| {
            widget = label_new("");
            if (widget) |w| context = style_context(w);
        }
    }
    if (context == null) {
        if (gtk.lookup(NewContext, "gtk_style_context_new")) |new_context| {
            context = new_context();
        }
    }
    const style = context orelse return null;
    defer {
        if (widget) |w| {
            if (unref) |release| release(w);
        } else if (unref) |release| release(style);
    }

    var background = Rgba{ .r = 0, .g = 0, .b = 0, .a = 1 };
    if (lookup_color(style, "theme_bg_color", &background) == 0 and
        lookup_color(style, "theme_base_color", &background) == 0) return null;

    var foreground = Rgba{ .r = 1, .g = 1, .b = 1, .a = 1 };
    if (lookup_color(style, "card_fg_color", &foreground) == 0 and
        lookup_color(style, "theme_fg_color", &foreground) == 0) return null;

    var accent_background = Rgba{ .r = 0, .g = 0, .b = 0, .a = 1 };
    const has_accent_background =
        lookup_color(style, "accent_bg_color", &accent_background) != 0 or
        lookup_color(style, "theme_selected_bg_color", &accent_background) != 0;
    var accent_foreground = Rgba{ .r = 1, .g = 1, .b = 1, .a = 1 };
    const has_accent_foreground = lookup_color(style, "accent_fg_color", &accent_foreground) != 0;
    return .{
        .background = channels(background),
        .foreground = channels(foreground),
        .accent_background = if (has_accent_background) channels(accent_background) else null,
        .accent_foreground = if (has_accent_foreground) channels(accent_foreground) else null,
    };
}

test "rgba channels clamp to bytes" {
    try std.testing.expectEqual([3]u8{ 255, 128, 0 }, channels(.{ .r = 1, .g = 0.5, .b = 0, .a = 1 }));
}

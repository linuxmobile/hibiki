//! Pointer passthrough for the non-interactive layer-shell feedback windows.
const std = @import("std");
const nanoui = @import("nanoui");

const GetNative = *const fn (?*anyopaque) callconv(.c) ?*anyopaque;
const GetSurface = *const fn (?*anyopaque) callconv(.c) ?*anyopaque;
const SetInputRegion = *const fn (?*anyopaque, ?*anyopaque) callconv(.c) void;
const CreateRegion = *const fn () callconv(.c) ?*anyopaque;
const DestroyRegion = *const fn (?*anyopaque) callconv(.c) void;

/// An empty input region lets clicks through the whole overlay surface.
/// Returns false until the window has a realized GdkSurface.
pub fn apply(window: ?*nanoui.Window) bool {
    const win = window orelse return false;
    const widget = win.gtkwindow orelse return false;

    var cairo = std.DynLib.open("libcairo.so.2") catch return false;
    defer cairo.close();
    const create = cairo.lookup(CreateRegion, "cairo_region_create") orelse return false;
    const destroy = cairo.lookup(DestroyRegion, "cairo_region_destroy") orelse return false;
    const region = create() orelse return false;
    defer destroy(region);

    var gtk = std.DynLib.open("libgtk-4.so.1") catch return false;
    defer gtk.close();
    const get_native = gtk.lookup(GetNative, "gtk_widget_get_native") orelse return false;
    const get_surface = gtk.lookup(GetSurface, "gtk_native_get_surface") orelse return false;
    const set_region = gtk.lookup(SetInputRegion, "gdk_surface_set_input_region") orelse return false;
    const native = get_native(@ptrCast(widget)) orelse return false;
    const surface = get_surface(native) orelse return false;
    set_region(surface, region);
    return true;
}

test "passthrough refuses a missing window" {
    try std.testing.expect(!apply(null));
}

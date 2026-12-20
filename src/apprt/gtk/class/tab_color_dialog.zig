const std = @import("std");
const adw = @import("adw");
const glib = @import("glib");
const gobject = @import("gobject");
const gtk = @import("gtk");

const i18n = @import("../../../os/main.zig").i18n;
const ext = @import("../ext.zig");
const gresource = @import("../build/gresource.zig");
const Common = @import("../class.zig").Common;
const Tab = @import("tab.zig").Tab;
const TabColorSwatch = @import("tab_color_swatch.zig").TabColorSwatch;

/// The choices offered by the dialog, in order: no color, then every
/// Adwaita accent color.
const choices = choices: {
    const tags = std.meta.tags(adw.AccentColor);
    var result: [tags.len + 1]?adw.AccentColor = undefined;
    result[0] = null;
    for (tags, result[1..]) |tag, *choice| choice.* = tag;
    const final = result;
    break :choices &final;
};

/// Append one toggle button per color choice to `box`, with the button for
/// `current` active. Clicking a button calls `onPick` with `ctx` and the
/// button's color. `ctx` must outlive the buttons.
pub fn appendSwatchButtons(
    comptime Ctx: type,
    box: *gtk.Box,
    current: ?adw.AccentColor,
    ctx: *Ctx,
    comptime onPick: fn (*Ctx, ?adw.AccentColor) void,
) void {
    const Pick = struct {
        ctx: *Ctx,
        color: ?adw.AccentColor,

        fn clicked(_: *gtk.Button, ud: *@This()) callconv(.c) void {
            onPick(ud.ctx, ud.color);
        }

        fn destroy(ud: *@This()) callconv(.c) void {
            glib.ext.destroy(ud);
        }
    };

    var group: ?*gtk.ToggleButton = null;
    for (choices) |color| {
        const tooltip: [*:0]const u8 = if (color) |accent| switch (accent) {
            .blue => i18n._("Blue"),
            .teal => i18n._("Teal"),
            .green => i18n._("Green"),
            .yellow => i18n._("Yellow"),
            .orange => i18n._("Orange"),
            .red => i18n._("Red"),
            .pink => i18n._("Pink"),
            .purple => i18n._("Purple"),
            .slate => i18n._("Slate"),
            // `choices` holds only the named accent colors.
            _ => unreachable,
        } else i18n._("None");

        const swatch = TabColorSwatch.new(color);
        const button = gtk.ToggleButton.new();
        if (group) |g| {
            button.setGroup(g);
        } else {
            group = button;
        }
        button.setActive(@intFromBool(color == current));
        button.as(gtk.Button).setChild(swatch.as(gtk.Widget));
        button.as(gtk.Widget).addCssClass("flat");
        button.as(gtk.Widget).addCssClass("circular");
        button.as(gtk.Widget).setTooltipText(tooltip);

        var label_value = std.mem.zeroes(gobject.Value);
        gtk.AccessibleProperty.initValue(.label, &label_value);
        defer label_value.unset();
        label_value.setString(tooltip);
        var props = [_]gtk.AccessibleProperty{.label};
        button.as(gtk.Accessible).updatePropertyValue(1, &props, @ptrCast(&label_value));

        const ud = glib.ext.create(Pick);
        ud.* = .{
            .ctx = ctx,
            .color = color,
        };
        _ = gtk.Button.signals.clicked.connect(
            button.as(gtk.Button),
            *Pick,
            Pick.clicked,
            ud,
            .{ .destroyData = Pick.destroy },
        );

        box.append(button.as(gtk.Widget));
    }
}

/// Dialog to pick a per-tab color indicator.
pub const TabColorDialog = extern struct {
    const Self = @This();
    parent_instance: Parent,
    pub const Parent = adw.AlertDialog;
    pub const getGObjectType = gobject.ext.defineClass(Self, .{
        .name = "GhosttyTabColorDialog",
        .instanceInit = &init,
        .classInit = &Class.init,
        .parent_class = &Class.parent,
        .private = .{ .Type = Private, .offset = &Private.offset },
    });

    const Private = struct {
        tab: ?*Tab = null,
        swatches: *gtk.Box,

        pub var offset: c_int = 0;
    };

    fn init(self: *Self, _: *Class) callconv(.c) void {
        gtk.Widget.initTemplate(self.as(gtk.Widget));
    }

    pub fn new(tab: *Tab) *Self {
        const self = gobject.ext.newInstance(Self, .{});
        self.private().tab = tab.ref();
        self.populateSwatches();
        return self;
    }

    fn populateSwatches(self: *Self) void {
        const priv = self.private();
        const tab = priv.tab orelse return;
        appendSwatchButtons(Self, priv.swatches, tab.getTabColor(), self, colorPicked);
    }

    fn colorPicked(self: *Self, color: ?adw.AccentColor) void {
        if (self.private().tab) |tab| tab.setTabColor(color);
        self.as(adw.Dialog).forceClose();
    }

    pub fn present(self: *Self, parent_: *gtk.Widget) void {
        const parent: *gtk.Widget = if (ext.getAncestor(
            adw.ApplicationWindow,
            parent_,
        )) |window|
            window.as(gtk.Widget)
        else if (ext.getAncestor(
            adw.Window,
            parent_,
        )) |window|
            window.as(gtk.Widget)
        else
            parent_;

        self.as(adw.AlertDialog).choose(parent, null, null, null);
    }

    fn dispose(self: *Self) callconv(.c) void {
        const priv = self.private();
        if (priv.tab) |tab| {
            tab.unref();
            priv.tab = null;
        }

        gtk.Widget.disposeTemplate(
            self.as(gtk.Widget),
            getGObjectType(),
        );

        gobject.Object.virtual_methods.dispose.call(
            Class.parent,
            self.as(Parent),
        );
    }

    const C = Common(Self, Private);
    pub const as = C.as;
    pub const ref = C.ref;
    pub const unref = C.unref;
    const private = C.private;

    pub const Class = extern struct {
        parent_class: Parent.Class,
        var parent: *Parent.Class = undefined;
        pub const Instance = Self;

        fn init(class: *Class) callconv(.c) void {
            gobject.ext.ensureType(TabColorSwatch);

            gtk.Widget.Class.setTemplateFromResource(
                class.as(gtk.Widget.Class),
                comptime gresource.blueprint(.{
                    .major = 1,
                    .minor = 5,
                    .name = "tab-color-dialog",
                }),
            );

            class.bindTemplateChildPrivate("swatches", .{});

            gobject.Object.virtual_methods.dispose.implement(class, &dispose);
        }

        pub const as = C.Class.as;
        pub const bindTemplateChildPrivate = C.Class.bindTemplateChildPrivate;
        pub const bindTemplateCallback = C.Class.bindTemplateCallback;
    };
};

test "choices: none first, then every accent color once" {
    const testing = std.testing;
    const tags = std.meta.tags(adw.AccentColor);
    try testing.expectEqual(tags.len + 1, choices.len);
    try testing.expect(choices[0] == null);
    for (tags, choices[1..]) |tag, choice| {
        try testing.expectEqual(tag, choice.?);
    }
}

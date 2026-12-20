const std = @import("std");
const adw = @import("adw");
const gio = @import("gio");
const glib = @import("glib");
const gobject = @import("gobject");
const gtk = @import("gtk");

const gresource = @import("../build/gresource.zig");
const i18n = @import("../../../os/main.zig").i18n;
const ext = @import("../ext.zig");
const Common = @import("../class.zig").Common;
const Tab = @import("tab.zig").Tab;
const tab_color_dialog = @import("tab_color_dialog.zig");

const log = std.log.scoped(.gtk_ghostty_title_dialog);

pub const TitleDialog = extern struct {
    const Self = @This();
    parent_instance: Parent,
    pub const Parent = adw.AlertDialog;
    pub const getGObjectType = gobject.ext.defineClass(Self, .{
        .name = "GhosttyTitleDialog",
        .instanceInit = &init,
        .classInit = &Class.init,
        .parent_class = &Class.parent,
        .private = .{ .Type = Private, .offset = &Private.offset },
    });

    pub const properties = struct {
        pub const target = struct {
            pub const name = "target";
            const impl = gobject.ext.defineProperty(
                name,
                Self,
                Target,
                .{
                    .default = .surface,
                    .accessor = gobject.ext
                        .privateFieldAccessor(
                        Self,
                        Private,
                        &Private.offset,
                        "target",
                    ),
                },
            );
        };
        pub const @"initial-value" = struct {
            pub const name = "initial-value";
            pub const get = impl.get;
            pub const set = impl.set;
            const impl = gobject.ext.defineProperty(
                name,
                Self,
                ?[:0]const u8,
                .{
                    .default = null,
                    .accessor = C.privateStringFieldAccessor("initial_value"),
                },
            );
        };
    };

    pub const signals = struct {
        /// Set the title to the given value.
        pub const set = struct {
            pub const name = "set";
            pub const connect = impl.connect;
            const impl = gobject.ext.defineSignal(
                name,
                Self,
                &.{[*:0]const u8},
                void,
            );
        };
    };

    const Private = struct {
        /// The initial value of the entry field.
        initial_value: ?[:0]const u8 = null,

        /// The tab whose color the dialog also edits, if any. Picking a
        /// color applies it right away; cancelling restores `tab_color`.
        tab: ?*Tab = null,

        /// The tab's color when the dialog was created.
        tab_color: ?adw.AccentColor = null,

        // Template bindings
        target: Target,
        entry: *gtk.Entry,
        swatches: *gtk.Box,

        pub var offset: c_int = 0;
    };

    fn init(self: *Self, _: *Class) callconv(.c) void {
        gtk.Widget.initTemplate(self.as(gtk.Widget));
        _ = gtk.Widget.signals.map.connect(
            self.private().entry.as(gtk.Widget),
            *Self,
            entryMapped,
            self,
            .{},
        );
    }

    pub fn new(target: Target, initial_value: ?[:0]const u8) *Self {
        return gobject.ext.newInstance(Self, .{ .target = target, .@"initial-value" = initial_value });
    }

    /// A dialog for the title of `tab` that also offers the tab colors.
    pub fn newForTab(tab: *Tab, initial_value: ?[:0]const u8) *Self {
        const self = new(.tab, initial_value);
        const priv = self.private();
        priv.tab = tab.ref();
        priv.tab_color = tab.getTabColor();
        tab_color_dialog.appendSwatchButtons(
            Self,
            priv.swatches,
            priv.tab_color,
            self,
            colorPicked,
        );
        priv.swatches.as(gtk.Widget).setVisible(1);
        return self;
    }

    fn colorPicked(self: *Self, color: ?adw.AccentColor) void {
        const priv = self.private();
        if (priv.tab) |tab| tab.setTabColor(color);

        // Back to the entry, so typing and Enter still edit the title.
        _ = priv.entry.grabFocusWithoutSelecting();
    }

    pub fn present(self: *Self, parent_: *gtk.Widget) void {
        // If we have a window we can attach to, we prefer that.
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

        // Set our initial value
        const priv = self.private();
        if (priv.initial_value) |v| {
            priv.entry.getBuffer().setText(v, -1);
        }

        // Set the title for the dialog
        self.as(adw.AlertDialog).setHeading(priv.target.title());

        // Show it. We could also just use virtual methods to bind to
        // response but this is pretty simple.
        self.as(adw.AlertDialog).choose(
            parent,
            null,
            alertDialogReady,
            self,
        );
    }

    /// The template focuses the entry, but without selecting the title,
    /// and when the dialog is opened from a context menu the focus moves
    /// on to the default button once the menu has closed. Focus the entry
    /// once it is shown and things have settled, with the title selected
    /// so that typing replaces it.
    fn entryMapped(_: *gtk.Widget, self: *Self) callconv(.c) void {
        _ = glib.idleAddFull(
            glib.PRIORITY_DEFAULT_IDLE,
            focusEntry,
            self.ref(),
            unrefSelf,
        );
    }

    fn focusEntry(ud: ?*anyopaque) callconv(.c) c_int {
        const self: *Self = @ptrCast(@alignCast(ud orelse return 0));
        const entry = self.private().entry;
        _ = entry.as(gtk.Widget).grabFocus();
        entry.as(gtk.Editable).selectRegion(0, -1);
        return 0;
    }

    fn unrefSelf(ud: ?*anyopaque) callconv(.c) void {
        const self: *Self = @ptrCast(@alignCast(ud orelse return));
        self.unref();
    }

    fn alertDialogReady(
        _: ?*gobject.Object,
        result: *gio.AsyncResult,
        ud: ?*anyopaque,
    ) callconv(.c) void {
        const self: *Self = @ptrCast(@alignCast(ud));
        const priv = self.private();
        const response = self.as(adw.AlertDialog).chooseFinish(result);

        // If we didn't hit "okay" then we only undo a color preview.
        if (std.mem.orderZ(u8, "ok", response) != .eq) {
            if (priv.tab) |tab| tab.setTabColor(priv.tab_color);
            return;
        }

        // Emit our signal with the new title.
        const title = std.mem.span(priv.entry.getBuffer().getText());
        signals.set.impl.emit(
            self,
            null,
            .{title.ptr},
            null,
        );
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

    fn finalize(self: *Self) callconv(.c) void {
        const priv = self.private();
        if (priv.initial_value) |v| {
            glib.free(@ptrCast(@constCast(v)));
            priv.initial_value = null;
        }

        gobject.Object.virtual_methods.finalize.call(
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
            gtk.Widget.Class.setTemplateFromResource(
                class.as(gtk.Widget.Class),
                comptime gresource.blueprint(.{
                    .major = 1,
                    .minor = 5,
                    .name = "title-dialog",
                }),
            );

            // Signals
            signals.set.impl.register(.{});

            // Bindings
            class.bindTemplateChildPrivate("entry", .{});
            class.bindTemplateChildPrivate("swatches", .{});

            // Properties
            gobject.ext.registerProperties(class, &.{
                properties.@"initial-value".impl,
                properties.target.impl,
            });

            // Virtual methods
            gobject.Object.virtual_methods.dispose.implement(class, &dispose);
            gobject.Object.virtual_methods.finalize.implement(class, &finalize);
        }

        pub const as = C.Class.as;
        pub const bindTemplateChildPrivate = C.Class.bindTemplateChildPrivate;
        pub const bindTemplateCallback = C.Class.bindTemplateCallback;
    };
};

pub const Target = enum(c_int) {
    surface,
    tab,
    window,

    pub fn title(self: Target) [*:0]const u8 {
        return switch (self) {
            .surface => i18n._("Change Terminal Title"),
            .tab => i18n._("Change Tab Title"),
            .window => i18n._("Change Window Title"),
        };
    }

    pub const getGObjectType = gobject.ext.defineEnum(
        Target,
        .{ .name = "GhosttyTitleDialogTarget" },
    );
};

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2014-2025 elementary, Inc. (https://elementary.io)
 *
 * Authored by: Corentin Noël <corentin@elementary.io>
 *              Jeremy Wootten <jeremy@elementaryos.org>
 */

/** The updates view: a summary of what updates are doing, the updates themselves, then what is installed. */
public class AppCenter.Views.AppListUpdateView : Adw.NavigationPage {
    private Granite.HeaderLabel in_progress_header;
    private Granite.HeaderLabel installed_header;

    private Gtk.SizeGroup action_button_group;
    private AppCenterCore.UpdateSession session;

    construct {
        unowned var flatpak_backend = AppCenterCore.FlatpakBackend.get_default ();
        session = AppCenterCore.UpdateManager.get_default ().session;

        in_progress_header = new Granite.HeaderLabel (_("In Progress")) {
            margin_end = 6,
            margin_start = 6
        };

        installed_header = new Granite.HeaderLabel (_("Installed")) {
            margin_end = 6,
            margin_start = 6
        };

        var installed_sort_model = new Gtk.SortListModel (
            flatpak_backend.updated_packages,
            new Gtk.CustomSorter ((CompareDataFunc<GLib.Object>) AppCenterCore.Package.compare_newest_release)
        );

        // Whatever has a row among the updates is not listed a second time
        var outside_updates = new Gtk.CustomFilter ((item) => !session.has_package ((AppCenterCore.Package) item));
        session.items.items_changed.connect (() => outside_updates.changed (DIFFERENT));

        var model_store = new ListStore (typeof (ListModel));
        model_store.append (session.items);
        model_store.append (new Gtk.FilterListModel (flatpak_backend.working_packages, outside_updates));
        model_store.append (new Gtk.FilterListModel (installed_sort_model, outside_updates));

        var flatten_model = new Gtk.FlattenListModel (model_store);
        var selection_model = new Gtk.NoSelection (flatten_model);

        action_button_group = new Gtk.SizeGroup (Gtk.SizeGroupMode.BOTH);

        var item_factory = new Gtk.SignalListItemFactory ();
        item_factory.bind.connect (on_item_bind);
        item_factory.unbind.connect (on_item_unbind);

        var header_factory = new Gtk.SignalListItemFactory ();
        header_factory.bind.connect (on_header_bind);
        header_factory.unbind.connect (on_header_unbind);

        var list_view = new Gtk.ListView (selection_model, item_factory) {
            header_factory = header_factory,
            single_click_activate = true,
        };
        list_view.activate.connect (on_row_activated);

        var clamp = new Adw.ClampScrollable () {
            child = list_view,
            maximum_size = AppInfoView.MAX_WIDTH,
        };

        var scrolled = new Gtk.ScrolledWindow () {
            child = clamp,
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            vexpand = true
        };

        var summary_clamp = new Adw.Clamp () {
            child = new Widgets.UpdateSummaryCard (),
            maximum_size = AppInfoView.MAX_WIDTH
        };

        var content = new Gtk.Box (VERTICAL, 0);
        content.append (summary_clamp);
        content.append (scrolled);

        var automatic_updates_button = new Granite.SwitchModelButton (_("Automatically Update Apps"));

        var sources_menuitem = new Gtk.Button () {
            action_name = "app.show-sources",
            child = new Gtk.Label (_("Software Sources…")) { xalign = 0 }
        };
        sources_menuitem.add_css_class (Granite.STYLE_CLASS_MENUITEM);

        var menu_popover_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        menu_popover_box.append (automatic_updates_button);
        menu_popover_box.append (sources_menuitem);

        var menu_popover = new Gtk.Popover () {
            child = menu_popover_box
        };
        menu_popover.add_css_class (Granite.STYLE_CLASS_MENU);

        var menu_button = new Gtk.MenuButton () {
            icon_name = "open-menu",
            popover = menu_popover,
            primary = true,
            tooltip_markup = ("%s\n" + Granite.TOOLTIP_SECONDARY_TEXT_MARKUP).printf (
                _("Settings"),
                "F10"
            )
        };
        menu_button.add_css_class (Granite.STYLE_CLASS_LARGE_ICONS);

        var search_button = new Gtk.Button.from_icon_name ("edit-find") {
            action_name = "win.search",
            /// TRANSLATORS: the action of searching
            tooltip_text = C_("action", "Search")
        };
        search_button.add_css_class (Granite.STYLE_CLASS_LARGE_ICONS);

        var headerbar = new Gtk.HeaderBar () {
            title_widget = new Gtk.Grid () { visible = false }
        };
        headerbar.pack_start (new BackButton ());
        headerbar.pack_end (menu_button);
        headerbar.pack_end (search_button);

        var toolbarview = new Adw.ToolbarView () {
            content = content
        };
        toolbarview.add_top_bar (headerbar);
        toolbarview.add_css_class (Granite.STYLE_CLASS_VIEW);

        child = toolbarview;
        Marble.Flat.page (this);
        /// TRANSLATORS: the name of the Installed Apps view
        title = C_("view", "Installed");

        App.settings.bind (
            "automatic-updates",
            automatic_updates_button,
            "active",
            SettingsBindFlags.DEFAULT
        );
    }

    private void on_item_bind (Object obj) {
        var list_item = (Gtk.ListItem) obj;
        var update = list_item.get_item () as AppCenterCore.UpdateItem;

        // A developer tool has no page to open
        list_item.activatable = update == null || !update.is_tool;

        if (update != null) {
            var row = new Widgets.UpdateRow (action_button_group);
            row.bind (update);
            list_item.set_child (row);
        } else {
            var package = (AppCenterCore.Package) list_item.get_item ();
            list_item.set_child (new Widgets.InstalledPackageRowGrid (package, action_button_group));
        }
    }

    private void on_item_unbind (Object obj) {
        var list_item = (Gtk.ListItem) obj;
        var row = list_item.get_child () as Widgets.UpdateRow;
        if (row != null) {
            row.unbind ();
        }
    }

    private void on_header_bind (Object obj) {
        var header = (Gtk.ListHeader) obj;
        var package = header.item as AppCenterCore.Package;

        // The summary above is the heading of the updates
        if (package == null) {
            header.set_child (null);
        } else if (package.working) {
            header.set_child (in_progress_header);
        } else {
            header.set_child (installed_header);
        }
    }

    private void on_header_unbind (Object obj) {
        var list_item = (Gtk.ListHeader) obj;
        list_item.set_child (null);
    }

    private void on_row_activated (Gtk.ListView list_view, uint pos) {
        var object = list_view.model.get_item (pos);
        var update = object as AppCenterCore.UpdateItem;
        if (update != null && update.is_tool) {
            return;
        }

        var package = update != null ? update.package : (AppCenterCore.Package) object;
        activate_action_variant (MainWindow.ACTION_PREFIX + MainWindow.ACTION_SHOW_PACKAGE, package.uid);
    }
}

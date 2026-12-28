/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* The catalog of panel plugins, and the ones that are added */
public class AppCenter.PanelPluginsView : Adw.NavigationPage {
    /* Cards made at a time: each loads a screenshot */
    private const int PAGE_SIZE = 24;

    private const string[] CATEGORIES = {
        "Widgets", "Productivity", "System", "Desktop", "Appearance", "Hardware", "Developer Tools", "Kids", "Other"
    };

    private Gtk.ListBox installed_list;
    private Gtk.Box installed_box;
    private Gtk.FlowBox grid;
    private Gtk.SearchEntry search_entry;
    private Gtk.DropDown sort_order;
    private Gtk.CheckButton reviewed_only;
    private Gtk.Label heading;
    private Gtk.Label status;
    private Gtk.Button more_button;
    private Gtk.Label total;

    private GenericArray<AppCenterCore.PanelPlugins.Available> available;
    private GenericArray<AppCenterCore.PanelPlugins.Available> matching;
    private GenericSet<string> installed_ids = new GenericSet<string> (str_hash, str_equal);
    private string category = "";
    private int cards;
    private unowned AppCenterCore.PanelPlugins plugins;

    construct {
        title = _("Panel Plugins");
        add_css_class ("panel-plugins");
        plugins = AppCenterCore.PanelPlugins.get_default ();
        available = new GenericArray<AppCenterCore.PanelPlugins.Available> ();
        matching = new GenericArray<AppCenterCore.PanelPlugins.Available> ();

        var hero_title = new Gtk.Label (_("Make the panel yours")) { xalign = 0, wrap = true };
        hero_title.add_css_class ("plugin-hero-title");

        total = new Gtk.Label (_("Loading the marketplace…")) { xalign = 0, wrap = true };
        total.add_css_class ("plugin-hero-subtitle");

        search_entry = new Gtk.SearchEntry () {
            placeholder_text = _("Search plugins"),
            margin_top = 24,
            hexpand = true
        };
        search_entry.add_css_class ("plugin-search");
        search_entry.search_changed.connect (filter);

        var hero = new Gtk.Box (VERTICAL, 6);
        hero.add_css_class ("plugin-hero");
        hero.append (hero_title);
        hero.append (total);
        hero.append (search_entry);

        installed_list = new Gtk.ListBox () { selection_mode = NONE };
        installed_list.add_css_class (Granite.CssClass.CARD);

        installed_box = new Gtk.Box (VERTICAL, 9) { visible = false };
        installed_box.append (section_label (_("In your panel")));
        installed_box.append (installed_list);

        var chips = new Adw.WrapBox () { child_spacing = 6, line_spacing = 6 };
        var all_chip = chip (_("All"), "", null);
        chips.append (all_chip);
        foreach (unowned var name in CATEGORIES) {
            chips.append (chip (Widgets.PanelPluginParts.category_name (name), name, all_chip));
        }
        all_chip.active = true;

        heading = section_label (_("Popular"));
        heading.hexpand = true;

        reviewed_only = new Gtk.CheckButton.with_label (_("Reviewed only"));
        reviewed_only.toggled.connect (filter);

        sort_order = new Gtk.DropDown.from_strings ({
            _("Most popular"), _("Most starred"), _("Newest"), _("Recently updated")
        });
        sort_order.notify["selected"].connect (filter);

        var bar = new Gtk.Box (HORIZONTAL, 12);
        bar.append (heading);
        bar.append (reviewed_only);
        bar.append (sort_order);

        status = new Gtk.Label ("") { wrap = true, visible = false };
        status.add_css_class (Granite.CssClass.DIM);

        grid = new Gtk.FlowBox () {
            selection_mode = NONE,
            homogeneous = true,
            activate_on_single_click = true,
            min_children_per_line = 2,
            max_children_per_line = 4,
            column_spacing = 18,
            row_spacing = 18,
            valign = START
        };
        grid.child_activated.connect ((child) => open (((Card) child).plugin));

        more_button = new Gtk.Button.with_label (_("Show More")) { halign = CENTER, visible = false };
        more_button.add_css_class ("plugin-add");
        more_button.clicked.connect (show_more);

        var note = new Gtk.Label (
            _("Panel plugins are made by other people for Omarchy. Each runs in a sandbox, and not all of them work here. A marketplace review is not a security check.")
        ) {
            wrap = true,
            xalign = 0
        };
        note.add_css_class (Granite.CssClass.DIM);
        note.add_css_class (Granite.CssClass.SMALL);

        var address_button = new Gtk.Button.with_label (_("Add from Repository…")) { halign = START };
        address_button.clicked.connect (ask_address);

        var box = new Gtk.Box (VERTICAL, 24) {
            margin_start = 24,
            margin_end = 24,
            margin_top = 24,
            margin_bottom = 24
        };
        box.append (hero);
        box.append (installed_box);
        box.append (chips);
        box.append (bar);
        box.append (status);
        box.append (grid);
        box.append (more_button);
        box.append (note);
        box.append (address_button);

        var scrolled = new Gtk.ScrolledWindow () {
            hscrollbar_policy = NEVER,
            child = new Adw.Clamp () { child = box, maximum_size = 1200, tightening_threshold = 1200 }
        };

        var headerbar = new Gtk.HeaderBar ();
        headerbar.pack_start (new BackButton ());

        var toolbar_view = new Adw.ToolbarView () { content = scrolled };
        toolbar_view.add_top_bar (headerbar);
        child = toolbar_view;
        Marble.Flat.page (this);

        plugins.changed.connect (() => load_installed.begin ());
        load_installed.begin ((obj, res) => {
            load_installed.end (res);
            load_available.begin ();
        });
    }

    private static Gtk.Label section_label (string text) {
        var label = new Gtk.Label (text) { xalign = 0 };
        label.add_css_class ("plugin-section");
        return label;
    }

    private Gtk.ToggleButton chip (string label, string name, Gtk.ToggleButton? group) {
        var button = new Gtk.ToggleButton.with_label (label);
        button.add_css_class ("plugin-chip");
        button.add_css_class (Widgets.PanelPluginArt.category_class (name == "" ? "all" : name));
        if (group != null) {
            button.group = group;
        }
        button.toggled.connect (() => {
            if (button.active) {
                category = name;
                filter ();
            }
        });
        return button;
    }

    private void open (AppCenterCore.PanelPlugins.Available plugin) {
        var navigation = (Adw.NavigationView) get_ancestor (typeof (Adw.NavigationView));
        navigation.push (new PanelPluginDetailsView (plugin, plugin.id in installed_ids));
    }

    private async void load_available () {
        try {
            available = yield plugins.get_available ();
            total.label = ngettext (
                "%u plugin from the Omarchy marketplace, each in its own sandbox",
                "%u plugins from the Omarchy marketplace, each in its own sandbox", available.length
            ).printf (available.length);
            filter ();
        } catch (Error e) {
            total.label = _("The marketplace could not be reached");
            status.label = e.message;
            status.visible = true;
        }
    }

    private async void load_installed () {
        GenericArray<AppCenterCore.PanelPlugins.Installed> installed;
        try {
            installed = yield plugins.get_installed ();
        } catch (Error e) {
            Widgets.PanelPluginParts.show_error (this, _("Could not list the added plugins"), e);
            return;
        }

        installed_list.remove_all ();
        installed_ids.remove_all ();
        for (uint i = 0; i < installed.length; i++) {
            installed_ids.add (installed[i].id);
            installed_list.append (installed_row (installed[i]));
        }
        installed_box.visible = installed.length > 0;
        filter ();
    }

    private Gtk.Widget installed_row (AppCenterCore.PanelPlugins.Installed plugin) {
        var actions = new Gtk.Box (HORIZONTAL, 9) { valign = CENTER };

        var detail = plugin.description;
        if (plugin.full_access) {
            detail = _("Runs without the sandbox. %s").printf (detail);
        }

        if (plugin.held_needs.length > 0) {
            detail = _("An update wants to: %s").printf (string.joinv (", ", plugin.held_needs));
            var allow = new Gtk.Button.with_label (_("Allow and Update"));
            allow.add_css_class (Granite.CssClass.SUGGESTED);
            allow.clicked.connect (() => {
                allow.sensitive = false;
                plugins.approve.begin (plugin.id, (obj, res) => {
                    try {
                        plugins.approve.end (res);
                    } catch (Error e) {
                        allow.sensitive = true;
                        Widgets.PanelPluginParts.show_error (
                            this, _("Could not update %s").printf (plugin.name), e
                        );
                    }
                });
            });
            actions.append (allow);
        }

        var enabled = new Gtk.Switch () { active = plugin.enabled, valign = CENTER, tooltip_text = _("Show in the panel") };
        enabled.notify["active"].connect (() => {
            plugins.set_enabled.begin (plugin.id, enabled.active, (obj, res) => {
                try {
                    plugins.set_enabled.end (res);
                } catch (Error e) {
                    Widgets.PanelPluginParts.show_error (this, _("Could not change %s").printf (plugin.name), e);
                    // The switch goes back to how things are
                    load_installed.begin ();
                }
            });
        });

        var remove = new Gtk.Button.from_icon_name ("edit-delete-symbolic") { tooltip_text = _("Remove") };
        remove.clicked.connect (() => {
            remove.sensitive = false;
            plugins.remove.begin (plugin.id, (obj, res) => {
                try {
                    plugins.remove.end (res);
                } catch (Error e) {
                    remove.sensitive = true;
                    Widgets.PanelPluginParts.show_error (this, _("Could not remove %s").printf (plugin.name), e);
                }
            });
        });

        actions.append (enabled);
        actions.append (remove);

        var icon = new Gtk.Image.from_icon_name ("application-x-addon") { pixel_size = 32 };

        var name_label = new Gtk.Label (plugin.name) { xalign = 0, ellipsize = END };
        name_label.add_css_class ("plugin-name");
        var detail_label = new Gtk.Label (detail) { xalign = 0, wrap = true, lines = 2, ellipsize = END };
        detail_label.add_css_class (Granite.CssClass.DIM);

        var text = new Gtk.Box (VERTICAL, 2) { hexpand = true, valign = CENTER };
        text.append (name_label);
        text.append (detail_label);

        var box = new Gtk.Box (HORIZONTAL, 12) {
            margin_start = 12,
            margin_end = 12,
            margin_top = 9,
            margin_bottom = 9
        };
        box.append (icon);
        box.append (text);
        box.append (actions);
        return new Gtk.ListBoxRow () { child = box, activatable = false };
    }

    /* Picks what matches the search and the choices, in the chosen order */
    private void filter () {
        if (more_button == null) {
            return;
        }

        var query = search_entry.text.casefold ().strip ();
        matching = new GenericArray<AppCenterCore.PanelPlugins.Available> ();
        for (uint i = 0; i < available.length; i++) {
            var plugin = available[i];
            if (plugin.id in installed_ids || (category != "" && plugin.category != category) ||
                    (reviewed_only.active && !plugin.verified)) {
                continue;
            }
            if (query != "" && !("%s %s %s %s %s".printf (plugin.name, plugin.description, plugin.author, plugin.id,
                    string.joinv (" ", plugin.tags)).casefold ().contains (query))) {
                continue;
            }
            matching.add (plugin);
        }

        // The marketplace's own order is by popularity
        var order = sort_order.selected;
        if (order > 0) {
            matching.sort_with_data ((a, b) => {
                switch (order) {
                    case 1: return (int) (b.stars - a.stars).clamp (-1, 1);
                    case 2: return strcmp (b.added, a.added);
                    default: return strcmp (b.updated, a.updated);
                }
            });
        }

        if (query != "") {
            heading.label = ngettext ("%u result", "%u results", matching.length).printf (matching.length);
        } else if (category != "") {
            heading.label = Widgets.PanelPluginParts.category_name (category);
        } else {
            heading.label = _("All plugins");
        }

        grid.remove_all ();
        cards = 0;
        show_more ();

        status.visible = matching.length == 0 && available.length > 0;
        status.label = _("No plugins match");
        grid.visible = matching.length > 0;
    }

    private void show_more () {
        var end = int.min (cards + PAGE_SIZE, (int) matching.length);
        for (; cards < end; cards++) {
            var card = new Card (matching[cards]);
            card.add.clicked.connect (() => {
                Widgets.PanelPluginParts.offer.begin (this, card.plugin.id, card.plugin, card.add);
            });
            grid.append (card);
        }
        more_button.visible = cards < matching.length;
    }

    private void ask_address () {
        var entry = new Gtk.Entry () { placeholder_text = "https://…", activates_default = true };
        var dialog = new Granite.MessageDialog.with_image_from_icon_name (
            _("Add from Repository"),
            _("The git address of a plugin that the marketplace does not list."),
            "list-add",
            Gtk.ButtonsType.CANCEL
        ) {
            transient_for = (Gtk.Window) get_root (),
            modal = true
        };
        dialog.custom_bin.append (entry);
        var next = dialog.add_button (_("Continue"), Gtk.ResponseType.ACCEPT);
        next.add_css_class (Granite.CssClass.SUGGESTED);
        dialog.default_widget = next;
        dialog.response.connect ((response) => {
            var address = entry.text.strip ();
            dialog.destroy ();
            if (response == Gtk.ResponseType.ACCEPT && address.has_prefix ("https://")) {
                Widgets.PanelPluginParts.offer.begin (this, address, null, null);
            }
        });
        dialog.present ();
    }

    /* One plugin in the catalog: its screenshot, what it is, and adding it */
    private class Card : Gtk.FlowBoxChild {
        public AppCenterCore.PanelPlugins.Available plugin { get; private set; }
        public Gtk.Button add { get; private set; }

        public Card (AppCenterCore.PanelPlugins.Available plugin) {
            this.plugin = plugin;
            add_css_class ("plugin-card-child");

            var art = new Widgets.PanelPluginArt (
                plugin.preview != "" ? plugin.preview : plugin.image, plugin.name, plugin.category, 170
            );

            var name = new Gtk.Label (plugin.name) { xalign = 0, ellipsize = END, max_width_chars = 20 };
            name.add_css_class ("plugin-name");

            var author = new Gtk.Label (_("by %s").printf (plugin.author)) {
                xalign = 0,
                ellipsize = END,
                max_width_chars = 20
            };
            author.add_css_class ("plugin-author");

            var description = new Gtk.Label (plugin.description) {
                xalign = 0,
                yalign = 0,
                wrap = true,
                lines = 2,
                ellipsize = END,
                width_chars = 24,
                max_width_chars = 28,
                height_request = 34
            };
            description.add_css_class (Granite.CssClass.DIM);

            var meta = new Gtk.Box (HORIZONTAL, 9);
            meta.append (Widgets.PanelPluginParts.category_tag (plugin.category));
            if (plugin.verified) {
                meta.append (Widgets.PanelPluginParts.reviewed_badge ());
            }

            var counts = new Gtk.Box (HORIZONTAL, 9) { hexpand = true, valign = CENTER };
            if (plugin.stars > 0) {
                counts.append (Widgets.PanelPluginParts.count ("starred-symbolic", plugin.stars, _("Stars")));
            }
            if (plugin.hearts > 0) {
                counts.append (Widgets.PanelPluginParts.count ("emblem-favorite-symbolic", plugin.hearts, _("Likes")));
            }

            add = new Gtk.Button.with_label (_("Add…")) { valign = CENTER };
            add.add_css_class ("plugin-add");

            var footer = new Gtk.Box (HORIZONTAL, 9) { margin_top = 3 };
            footer.append (counts);
            footer.append (add);

            var text = new Gtk.Box (VERTICAL, 4) {
                margin_start = 12,
                margin_end = 12,
                margin_top = 9,
                margin_bottom = 12
            };
            text.append (name);
            text.append (author);
            text.append (description);
            text.append (meta);
            text.append (footer);

            var card = new Gtk.Box (VERTICAL, 0) { overflow = HIDDEN };
            card.add_css_class (Granite.CssClass.CARD);
            card.add_css_class ("plugin-card");
            card.append (art);
            card.append (text);
            child = card;
        }
    }
}

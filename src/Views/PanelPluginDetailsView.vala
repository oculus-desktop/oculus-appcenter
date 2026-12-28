/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* One plugin from the catalog: its screenshots, what it is and where it comes from */
public class AppCenter.PanelPluginDetailsView : Adw.NavigationPage {
    private Gtk.Button add;
    private unowned AppCenterCore.PanelPlugins plugins;

    public PanelPluginDetailsView (AppCenterCore.PanelPlugins.Available plugin, bool installed) {
        title = plugin.name;
        add_css_class ("panel-plugins");
        plugins = AppCenterCore.PanelPlugins.get_default ();

        var name = new Gtk.Label (plugin.name) { xalign = 0, wrap = true };
        name.add_css_class ("plugin-hero-title");

        var author = new Gtk.Label (_("by %s").printf (plugin.author)) { xalign = 0, wrap = true };
        author.add_css_class ("plugin-hero-subtitle");

        var heading = new Gtk.Box (VERTICAL, 6) { hexpand = true, valign = CENTER };
        heading.append (name);
        heading.append (author);

        add = new Gtk.Button.with_label (installed ? _("Added") : _("Add to Panel…")) {
            valign = CENTER,
            sensitive = !installed
        };
        add.add_css_class ("plugin-hero-button");
        add.clicked.connect (() => {
            Widgets.PanelPluginParts.offer.begin (this, plugin.id, plugin, add);
        });

        var hero = new Gtk.Box (HORIZONTAL, 18);
        hero.add_css_class ("plugin-hero");
        hero.add_css_class (Widgets.PanelPluginArt.category_class (plugin.category));
        hero.append (heading);
        hero.append (add);

        var tags = new Adw.WrapBox () { child_spacing = 9, line_spacing = 6 };
        tags.append (Widgets.PanelPluginParts.category_tag (plugin.category));
        if (plugin.verified) {
            tags.append (Widgets.PanelPluginParts.reviewed_badge ());
        }
        if (plugin.stars > 0) {
            tags.append (Widgets.PanelPluginParts.count ("starred-symbolic", plugin.stars, _("Stars")));
        }
        if (plugin.hearts > 0) {
            tags.append (Widgets.PanelPluginParts.count ("emblem-favorite-symbolic", plugin.hearts, _("Likes")));
        }

        var shots = new Gtk.Box (HORIZONTAL, 18) { homogeneous = true };
        var first = new Widgets.PanelPluginArt (plugin.image != "" ? plugin.image : plugin.preview,
                                                plugin.name, plugin.category, 380) { hexpand = true };
        first.add_css_class (Granite.CssClass.CARD);
        shots.append (first);
        if (plugin.second_image != "") {
            var second = new Widgets.PanelPluginArt (plugin.second_image, plugin.name, plugin.category, 380) { hexpand = true };
            second.add_css_class (Granite.CssClass.CARD);
            shots.append (second);
        }

        var description = new Gtk.Label (plugin.description) { xalign = 0, wrap = true, selectable = true };
        description.add_css_class ("plugin-description");

        var facts = new Gtk.Grid () { column_spacing = 24, row_spacing = 9 };
        var row = 0;
        add_fact (facts, ref row, _("Version"), plugin.version);
        add_fact (facts, ref row, _("Updated"), day (plugin.updated));
        add_fact (facts, ref row, _("Listed"), day (plugin.added));
        add_fact (facts, ref row, _("License"), plugin.license);
        add_fact (facts, ref row, _("Review"), plugin.verified ?
                  _("Reviewed by the marketplace. That is not a security check.") :
                  _("The marketplace has not reviewed this version."));

        var box = new Gtk.Box (VERTICAL, 24) {
            margin_start = 24,
            margin_end = 24,
            margin_top = 24,
            margin_bottom = 24
        };
        box.append (hero);
        box.append (tags);
        box.append (shots);
        box.append (description);
        box.append (facts);
        if (plugin.repo.has_prefix ("https://")) {
            box.append (new Gtk.LinkButton.with_label (plugin.repo, _("Source Code")) { halign = START });
        }

        var scrolled = new Gtk.ScrolledWindow () {
            hscrollbar_policy = NEVER,
            child = new Adw.Clamp () { child = box, maximum_size = 1000, tightening_threshold = 1000 }
        };

        var headerbar = new Gtk.HeaderBar ();
        headerbar.pack_start (new BackButton ());

        var toolbar_view = new Adw.ToolbarView () { content = scrolled };
        toolbar_view.add_top_bar (headerbar);
        child = toolbar_view;
        Marble.Flat.page (this);

        var handler = plugins.changed.connect (() => check_added.begin (plugin.id));
        hidden.connect (() => plugins.disconnect (handler));
    }

    private async void check_added (string id) {
        try {
            var installed = yield plugins.get_installed ();
            var found = false;
            for (uint i = 0; i < installed.length; i++) {
                found = found || installed[i].id == id;
            }
            add.label = found ? _("Added") : _("Add to Panel…");
            add.sensitive = !found;
        } catch (Error e) {
            debug ("Could not list the added plugins: %s", e.message);
        }
    }

    /* The day of an ISO date */
    private static string day (string date) {
        var time = new DateTime.from_iso8601 (date, new TimeZone.utc ());
        return time == null ? "" : time.format ("%x");
    }

    private static void add_fact (Gtk.Grid grid, ref int row, string name, string value) {
        if (value == "") {
            return;
        }

        var label = new Gtk.Label (name) { xalign = 0, yalign = 0 };
        label.add_css_class ("plugin-fact");
        grid.attach (label, 0, row);
        grid.attach (new Gtk.Label (value) { xalign = 0, wrap = true }, 1, row);
        row++;
    }
}

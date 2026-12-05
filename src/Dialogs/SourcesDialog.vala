/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

public class AppCenter.SourcesDialog : Gtk.Window {
    private class SourceRow : Adw.ActionRow {
        public AppCenterCore.SoftwareSources.Source source { get; construct; }
        public Gtk.Switch toggle { get; private set; }
        public bool updating;

        public SourceRow (AppCenterCore.SoftwareSources.Source source) {
            Object (source: source);
        }

        construct {
            title = source.title ();
            subtitle = source.description ();

            toggle = new Gtk.Switch () {
                valign = CENTER,
                active = AppCenterCore.SoftwareSources.is_enabled (source),
                sensitive = AppCenterCore.SoftwareSources.is_available (source)
            };

            add_suffix (toggle);
            activatable_widget = toggle;
        }
    }

    private SourceRow[] rows;
    private Gtk.Label error_label;
    private Gtk.Box hidden_section;
    private Gtk.ListBox hidden_list;

    construct {
        title = _("Software sources");
        modal = true;
        default_width = 440;
        resizable = false;

        var intro = new Gtk.Label (_("Choose where Software finds apps. Changes apply to everyone on this computer.")) {
            wrap = true,
            xalign = 0,
            margin_top = 12,
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12
        };
        intro.add_css_class (Granite.CssClass.DIM);

        var list = new Gtk.ListBox () {
            selection_mode = NONE
        };
        list.add_css_class (Granite.CssClass.CARD);
        list.add_css_class ("rich-list");

        foreach (var source in new AppCenterCore.SoftwareSources.Source[] {
            AppCenterCore.SoftwareSources.Source.OCULUS,
            AppCenterCore.SoftwareSources.Source.FEDORA,
            AppCenterCore.SoftwareSources.Source.FLATHUB_FILTERED,
            AppCenterCore.SoftwareSources.Source.FLATHUB
        }) {
            var row = new SourceRow (source);
            row.toggle.notify["active"].connect (() => on_toggled.begin (row));
            rows += row;
            list.append (row);
        }

        error_label = new Gtk.Label ("") {
            wrap = true,
            xalign = 0,
            visible = false,
            margin_top = 6
        };
        error_label.add_css_class (Granite.CssClass.ERROR);

        var hidden_title = new Gtk.Label (_("Hidden apps")) {
            xalign = 0,
            margin_top = 18,
            margin_bottom = 6
        };
        hidden_title.add_css_class (Granite.STYLE_CLASS_H4_LABEL);

        hidden_list = new Gtk.ListBox () {
            selection_mode = NONE
        };
        hidden_list.add_css_class (Granite.CssClass.CARD);
        hidden_list.add_css_class ("rich-list");

        hidden_section = new Gtk.Box (VERTICAL, 0);
        hidden_section.append (hidden_title);
        hidden_section.append (hidden_list);

        var footer = new Gtk.Label (_("Asks for your password")) {
            xalign = 0,
            margin_top = 12
        };
        footer.add_css_class (Granite.CssClass.DIM);

        var done_button = new Gtk.Button.with_label (_("Done"));
        done_button.clicked.connect (() => close ());

        var action_box = new Gtk.Box (HORIZONTAL, 12) {
            margin_top = 12
        };
        footer.hexpand = true;
        action_box.append (footer);
        action_box.append (done_button);

        var box = new Gtk.Box (VERTICAL, 0) {
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12
        };
        box.append (intro);
        box.append (list);
        box.append (error_label);
        box.append (hidden_section);
        box.append (action_box);

        var headerbar = new Gtk.HeaderBar () {
            show_title_buttons = true
        };

        titlebar = headerbar;
        child = box;

        refresh_hidden ();
        AppCenter.App.settings.changed["hidden-apps"].connect (refresh_hidden);
    }

    // Apps the user hid from an app page, each with a button to show it again
    private void refresh_hidden () {
        Gtk.Widget? row;
        while ((row = hidden_list.get_first_child ()) != null) {
            hidden_list.remove (row);
        }

        var hidden = AppCenter.App.settings.get_strv ("hidden-apps");
        hidden_section.visible = hidden.length > 0;

        foreach (unowned var id in hidden) {
            var package = AppCenterCore.FlatpakBackend.get_default ().get_package_for_component_id (id);

            var unhide_button = new Gtk.Button.with_label (_("Show")) {
                valign = CENTER
            };

            var hidden_row = new Adw.ActionRow () {
                title = package != null ? package.name : id,
                subtitle = package != null ? id : null
            };
            hidden_row.add_suffix (unhide_button);
            hidden_list.append (hidden_row);

            var app_id = id;
            unhide_button.clicked.connect (() => {
                string[] remaining = {};
                foreach (unowned var other in AppCenter.App.settings.get_strv ("hidden-apps")) {
                    if (other != app_id) {
                        remaining += other;
                    }
                }

                AppCenter.App.settings.set_strv ("hidden-apps", remaining);
            });
        }
    }

    private async void on_toggled (SourceRow row) {
        if (row.updating) {
            return;
        }

        var enabled = row.toggle.active;
        error_label.visible = false;
        sensitize (false);

        try {
            yield AppCenterCore.SoftwareSources.set_enabled (row.source, enabled);
        } catch (Error e) {
            warning ("Couldn't change software source %s: %s", row.source.title (), e.message);
            error_label.label = e.message;
            error_label.visible = true;
        }

        // Reflect what actually happened, and keep the two Flathub rows exclusive
        foreach (unowned var other in rows) {
            other.updating = true;
            other.toggle.active = AppCenterCore.SoftwareSources.is_enabled (other.source);
            other.updating = false;
        }

        sensitize (true);
    }

    private void sensitize (bool value) {
        foreach (unowned var row in rows) {
            row.toggle.sensitive = value && AppCenterCore.SoftwareSources.is_available (row.source);
        }
    }
}

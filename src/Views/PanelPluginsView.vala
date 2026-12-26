/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* Browse, add and look after panel plugins */
public class AppCenter.PanelPluginsView : Adw.NavigationPage {
    /* A list this long is for searching, not scrolling */
    private const int MAX_ROWS = 60;

    private Gtk.ListBox installed_list;
    private Gtk.Box installed_box;
    private Gtk.ListBox available_list;
    private Gtk.SearchEntry search_entry;
    private Gtk.Label status;
    private GenericArray<AppCenterCore.PanelPlugins.Available> available;
    private GenericSet<string> installed_ids = new GenericSet<string> (str_hash, str_equal);
    private unowned AppCenterCore.PanelPlugins plugins;

    construct {
        title = _("Panel Plugins");
        plugins = AppCenterCore.PanelPlugins.get_default ();
        available = new GenericArray<AppCenterCore.PanelPlugins.Available> ();

        var warning = new Gtk.Label (
            _("Panel plugins are made by other people for Omarchy. Each runs in a sandbox, and not all of them work here. A marketplace review is not a security check.")
        ) {
            wrap = true,
            xalign = 0
        };
        warning.add_css_class (Granite.CssClass.DIM);

        installed_list = new Gtk.ListBox () { selection_mode = NONE };
        installed_list.add_css_class (Granite.CssClass.CARD);

        installed_box = new Gtk.Box (VERTICAL, 6) { visible = false };
        installed_box.append (new Granite.HeaderLabel (_("Added")));
        installed_box.append (installed_list);

        search_entry = new Gtk.SearchEntry () {
            placeholder_text = _("Search plugins")
        };
        search_entry.search_changed.connect (fill_available);

        status = new Gtk.Label (_("Loading the marketplace…")) { wrap = true };

        available_list = new Gtk.ListBox () { selection_mode = NONE };
        available_list.add_css_class (Granite.CssClass.CARD);

        var address_button = new Gtk.Button.with_label (_("Add from Repository…")) { halign = START };
        address_button.clicked.connect (ask_address);

        var box = new Gtk.Box (VERTICAL, 12) {
            margin_start = 24,
            margin_end = 24,
            margin_top = 24,
            margin_bottom = 24
        };
        box.append (warning);
        box.append (installed_box);
        box.append (new Granite.HeaderLabel (_("Marketplace")));
        box.append (search_entry);
        box.append (status);
        box.append (available_list);
        box.append (address_button);

        var scrolled = new Gtk.ScrolledWindow () {
            hscrollbar_policy = NEVER,
            child = new Adw.Clamp () { child = box, maximum_size = 800 }
        };

        var toolbar_view = new Adw.ToolbarView () { content = scrolled };
        var headerbar = new Gtk.HeaderBar ();
        headerbar.pack_start (new BackButton ());
        toolbar_view.add_top_bar (headerbar);
        child = toolbar_view;

        plugins.changed.connect (() => load_installed.begin ());
        load_installed.begin ((obj, res) => {
            load_installed.end (res);
            load_available.begin ();
        });
    }

    private async void load_available () {
        try {
            available = yield plugins.get_available ();
            fill_available ();
        } catch (Error e) {
            status.label = e.message;
            status.visible = true;
        }
    }

    private async void load_installed () {
        GenericArray<AppCenterCore.PanelPlugins.Installed> installed;
        try {
            installed = yield plugins.get_installed ();
        } catch (Error e) {
            show_error (_("Could not list the added plugins"), e);
            return;
        }

        installed_list.remove_all ();
        installed_ids.remove_all ();
        for (uint i = 0; i < installed.length; i++) {
            installed_ids.add (installed[i].id);
            installed_list.append (installed_row (installed[i]));
        }
        installed_box.visible = installed.length > 0;
        fill_available ();
    }

    private Gtk.Widget row (string name, string detail, Gtk.Widget end) {
        var name_label = new Gtk.Label (name) { xalign = 0, ellipsize = END };
        var detail_label = new Gtk.Label (detail) { xalign = 0, wrap = true, lines = 2, ellipsize = END };
        detail_label.add_css_class (Granite.CssClass.DIM);
        detail_label.add_css_class (Granite.CssClass.SMALL);

        var text = new Gtk.Box (VERTICAL, 2) { hexpand = true, valign = CENTER };
        text.append (name_label);
        text.append (detail_label);

        var box = new Gtk.Box (HORIZONTAL, 12) {
            margin_start = 12,
            margin_end = 12,
            margin_top = 6,
            margin_bottom = 6
        };
        box.append (text);
        box.append (end);
        return new Gtk.ListBoxRow () { child = box, activatable = false };
    }

    private Gtk.Widget installed_row (AppCenterCore.PanelPlugins.Installed plugin) {
        var actions = new Gtk.Box (HORIZONTAL, 6) { valign = CENTER };

        var detail = plugin.description;
        if (plugin.full_access) {
            detail = _("Runs without the sandbox. %s").printf (detail);
        }

        if (plugin.held_needs.length > 0) {
            detail = _("An update wants to: %s").printf (string.joinv (", ", plugin.held_needs));
            var allow = new Gtk.Button.with_label (_("Allow and Update"));
            allow.clicked.connect (() => {
                allow.sensitive = false;
                plugins.approve.begin (plugin.id, (obj, res) => {
                    try {
                        plugins.approve.end (res);
                    } catch (Error e) {
                        allow.sensitive = true;
                        show_error (_("Could not update %s").printf (plugin.name), e);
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
                    show_error (_("Could not change %s").printf (plugin.name), e);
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
                    show_error (_("Could not remove %s").printf (plugin.name), e);
                }
            });
        });

        actions.append (enabled);
        actions.append (remove);
        return row (plugin.name, detail, actions);
    }

    private void fill_available () {
        available_list.remove_all ();
        var query = search_entry.text.casefold ();
        var shown = 0;
        for (uint i = 0; i < available.length && shown < MAX_ROWS; i++) {
            var plugin = available[i];
            if (plugin.id in installed_ids) {
                continue;
            }
            if (query != "" && !("%s %s %s %s".printf (plugin.name, plugin.description, plugin.author, plugin.id)
                    .casefold ().contains (query))) {
                continue;
            }

            var add = new Gtk.Button.with_label (_("Add…")) { valign = CENTER };
            add.clicked.connect (() => offer.begin (plugin.id, plugin, add));

            var by = _("By %s · %s").printf (plugin.author, plugin.description);
            available_list.append (row (plugin.name, by, add));
            shown++;
        }

        status.visible = shown == 0 && available.length > 0;
        status.label = _("No plugins match");
        available_list.visible = shown > 0;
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
                offer.begin (address, null, null);
            }
        });
        dialog.present ();
    }

    /* Fetches what would be installed, shows what it asks for, and installs it on a yes */
    private async void offer (string what, AppCenterCore.PanelPlugins.Available? listed, Gtk.Button? button) {
        if (button != null) {
            button.sensitive = false;
            button.label = _("Checking…");
        }

        AppCenterCore.PanelPlugins.Offer? found = null;
        try {
            found = yield plugins.check (what);
        } catch (Error e) {
            show_error (_("Could not add the plugin"), e);
            return;
        } finally {
            if (button != null) {
                button.sensitive = true;
                button.label = _("Add…");
            }
        }

        string[] about = {};
        if (listed != null) {
            about += _("By %s. License: %s.").printf (listed.author, listed.license);
            about += listed.repo;
        } else {
            about += what;
        }
        about += found.verified ? _("The marketplace has reviewed this version. That is not a security check.") :
                 _("The marketplace has not reviewed this version.");
        about += found.needs.length == 0 ? _("It does not seem to need anything outside its sandbox.") :
                 _("It seems to need to:\n• %s").printf (string.joinv ("\n• ", found.needs));

        var dialog = new Granite.MessageDialog.with_image_from_icon_name (
            _("Add %s?").printf (found.name), string.joinv ("\n\n", about), "application-x-addon", Gtk.ButtonsType.CANCEL
        ) {
            transient_for = (Gtk.Window) get_root (),
            modal = true
        };

        if (listed != null && listed.preview.has_prefix ("https://")) {
            var picture = new Gtk.Picture () { height_request = 180, content_fit = CONTAIN };
            dialog.custom_bin.append (picture);
            load_preview.begin (listed.preview, picture);
        }

        var full_access = new Gtk.CheckButton.with_label (
            _("Run without the sandbox: it can then do anything you can")
        );
        dialog.custom_bin.append (full_access);

        var accept = dialog.add_button (_("Add"), Gtk.ResponseType.ACCEPT);
        accept.add_css_class (Granite.CssClass.SUGGESTED);
        dialog.response.connect ((response) => {
            var without_sandbox = full_access.active;
            dialog.destroy ();
            if (response == Gtk.ResponseType.ACCEPT) {
                plugins.add.begin (what, found, without_sandbox, (obj, res) => {
                    try {
                        plugins.add.end (res);
                    } catch (Error e) {
                        show_error (_("Could not add %s").printf (found.name), e);
                    }
                });
            }
        });
        dialog.present ();
    }

    private async void load_preview (string uri, Gtk.Picture picture) {
        try {
            var stream = yield new Soup.Session ().send_async (new Soup.Message ("GET", uri), Priority.DEFAULT, null);
            var bytes = new MemoryOutputStream.resizable ();
            yield bytes.splice_async (stream, CLOSE_SOURCE | CLOSE_TARGET);
            picture.paintable = Gdk.Texture.from_bytes (bytes.steal_as_bytes ());
        } catch (Error e) {
            // The preview is extra
            picture.visible = false;
            debug ("No preview: %s", e.message);
        }
    }

    private void show_error (string primary, Error error) {
        var dialog = new Granite.MessageDialog.with_image_from_icon_name (
            primary, error.message, "dialog-error", Gtk.ButtonsType.CLOSE
        ) {
            transient_for = (Gtk.Window) get_root ()
        };
        dialog.response.connect (() => dialog.destroy ());
        dialog.present ();
    }
}

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* What the catalog and a plugin's own page share */
namespace AppCenter.Widgets.PanelPluginParts {
    /* The marketplace's categories, as they are shown */
    public string category_name (string category) {
        switch (category) {
            case "Widgets": return _("Widgets");
            case "Productivity": return _("Productivity");
            case "System": return _("System");
            case "Desktop": return _("Desktop");
            case "Appearance": return _("Appearance");
            case "Hardware": return _("Hardware");
            case "Developer Tools": return _("Developer Tools");
            case "Kids": return _("Kids");
            default: return _("Other");
        }
    }

    public Gtk.Label category_tag (string category) {
        var label = new Gtk.Label (category_name (category)) { halign = START, valign = CENTER };
        label.add_css_class ("plugin-tag");
        label.add_css_class (PanelPluginArt.category_class (category));
        return label;
    }

    public Gtk.Widget reviewed_badge () {
        var box = new Gtk.Box (HORIZONTAL, 3) {
            valign = CENTER,
            tooltip_text = _("The marketplace has reviewed this version. That is not a security check.")
        };
        box.append (new Gtk.Image.from_icon_name ("emblem-ok-symbolic"));
        box.append (new Gtk.Label (_("Reviewed")));
        box.add_css_class ("plugin-reviewed");
        return box;
    }

    public Gtk.Widget count (string icon, int64 number, string tooltip) {
        var box = new Gtk.Box (HORIZONTAL, 3) { valign = CENTER, tooltip_text = tooltip };
        box.append (new Gtk.Image.from_icon_name (icon));
        box.append (new Gtk.Label (number.to_string ()));
        box.add_css_class (Granite.CssClass.DIM);
        box.add_css_class (Granite.CssClass.SMALL);
        return box;
    }

    public void show_error (Gtk.Widget parent, string primary, Error error) {
        var dialog = new Granite.MessageDialog.with_image_from_icon_name (
            primary, error.message, "dialog-error", Gtk.ButtonsType.CLOSE
        ) {
            transient_for = (Gtk.Window) parent.get_root ()
        };
        dialog.response.connect (() => dialog.destroy ());
        dialog.present ();
    }

    private string need_icon (string need) {
        if ("network" in need) {
            return "network-workgroup-symbolic";
        } else if ("copy" in need || "clipboard" in need) {
            return "edit-paste-symbolic";
        } else if ("program" in need) {
            return "system-run-symbolic";
        } else if ("window" in need) {
            return "window-new-symbolic";
        } else if ("folder" in need || "file" in need) {
            return "folder-symbolic";
        }
        return "dialog-password-symbolic";
    }

    /* Fetches what would be installed, shows what it asks for, and installs it on a yes */
    public async void offer (Gtk.Widget parent, string what, AppCenterCore.PanelPlugins.Available? listed,
                             Gtk.Button? button) {
        unowned var plugins = AppCenterCore.PanelPlugins.get_default ();
        var label = "";
        if (button != null) {
            label = button.label;
            button.sensitive = false;
            button.label = _("Checking…");
        }

        AppCenterCore.PanelPlugins.Offer? found = null;
        try {
            found = yield plugins.check (what);
        } catch (Error e) {
            show_error (parent, _("Could not add the plugin"), e);
            return;
        } finally {
            if (button != null) {
                button.sensitive = true;
                button.label = label;
            }
        }

        string[] about = {};
        if (listed != null) {
            about += _("By %s. License: %s.").printf (listed.author, listed.license);
        } else {
            about += what;
        }
        about += found.verified ? _("The marketplace has reviewed this version. That is not a security check.") :
                 _("The marketplace has not reviewed this version.");
        about += found.needs.length == 0 ? _("It does not seem to need anything outside its sandbox.") :
                 _("It seems to need to:");

        var dialog = new Granite.MessageDialog.with_image_from_icon_name (
            _("Add %s?").printf (found.name), string.joinv ("\n\n", about), "application-x-addon", Gtk.ButtonsType.CANCEL
        ) {
            transient_for = (Gtk.Window) parent.get_root (),
            modal = true
        };

        /* One above the other: the dialog's own box lays them side by side */
        var extras = new Gtk.Box (VERTICAL, 12);
        dialog.custom_bin.append (extras);

        if (found.needs.length > 0) {
            var needs = new Gtk.Box (VERTICAL, 6);
            foreach (unowned var need in found.needs) {
                var icon = new Gtk.Image.from_icon_name (need_icon (need));
                icon.add_css_class ("plugin-need-icon");

                var row = new Gtk.Box (HORIZONTAL, 9);
                row.append (icon);
                row.append (new Gtk.Label (need) { xalign = 0, wrap = true });
                needs.append (row);
            }
            extras.append (needs);
        }

        var full_access = new Gtk.CheckButton.with_label (
            _("Run without the sandbox: it can then do anything you can")
        );
        extras.append (full_access);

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
                        show_error (parent, _("Could not add %s").printf (found.name), e);
                    }
                });
            }
        });
        dialog.present ();
        /* Not on the heading, which would show it as selected */
        dialog.get_widget_for_response (Gtk.ResponseType.CANCEL).grab_focus ();
    }
}

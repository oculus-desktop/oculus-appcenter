/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2016-2024 elementary, Inc. (https://elementary.io)
 */

public class AppCenter.ActionStack : Gtk.Box {
    public AppCenterCore.Package package { get; construct set; }
    public bool show_open { get; set; default = true; }
    public bool updates_view = false;

    public Gtk.Button open_button { get; private set; }
    public Widgets.HumbleButton action_button { get; private set; }
    public ProgressButton cancel_button { get; private set; }

    public bool action_sensitive {
        set {
            action_button.sensitive = value;
        }
    }

    private uint state_source = 0U;
    private Gtk.Stack stack;
    private Gtk.Revealer action_button_revealer;
    private Gtk.Revealer open_button_revealer;

    public ActionStack (AppCenterCore.Package package) {
        Object (package: package);
    }

    construct {
        action_button = new Widgets.HumbleButton (package) {
            halign = END
        };

        var in_app_label = new Gtk.Label (_("In-app purchases")) {
            visible = false
        };
        in_app_label.add_css_class (Granite.CssClass.DIM);
        in_app_label.add_css_class ("tiny-label");

        foreach (unowned var rating in package.component.get_content_ratings ()) {
            if (rating.get_value ("money-purchasing") == INTENSE) {
                in_app_label.visible = true;
                break;
            }
        }

        var action_box = new Gtk.Box (VERTICAL, 0);
        action_box.append (action_button);
        action_box.append (in_app_label);

        action_button_revealer = new Gtk.Revealer () {
            child = action_box,
            overflow = Gtk.Overflow.VISIBLE,
            transition_type = SLIDE_LEFT
        };

        action_button.download_requested.connect (() => {
            action_clicked.begin ();
        });

        open_button = new Gtk.Button.with_label (_("Open")) {
            valign = CENTER
        };

        open_button_revealer = new Gtk.Revealer () {
            child = open_button,
            overflow = VISIBLE,
            transition_type = SLIDE_LEFT
        };

        open_button.clicked.connect (launch_package_app);

        var button_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        button_box.append (action_button_revealer);
        button_box.append (open_button_revealer);

        cancel_button = new ProgressButton (package) {
            valign = CENTER
        };

        var action_button_group = new Gtk.SizeGroup (Gtk.SizeGroupMode.BOTH);
        action_button_group.add_widget (action_button);
        action_button_group.add_widget (cancel_button);
        action_button_group.add_widget (open_button);

        stack = new Gtk.Stack () {
            hhomogeneous = false,
            halign = END,
            valign = CENTER,
            transition_type = CROSSFADE
        };
        stack.add_named (button_box, "buttons");
        stack.add_named (cancel_button, "progress");

        append (stack);

        package.notify["state"].connect (on_package_state_changed);
        update_action ();

        var family_id = AppCenterCore.Family.get_default ().changed.connect (on_package_state_changed);

        destroy.connect (() => {
            if (state_source > 0) {
                GLib.Source.remove (state_source);
            }
            AppCenterCore.Family.get_default ().disconnect (family_id);
        });
    }

    private void on_package_state_changed () {
        if (state_source > 0) {
            return;
        }

        state_source = Idle.add (() => {
            update_action ();
            state_source = 0U;
            return GLib.Source.REMOVE;
        });
    }

    private void update_action () {
        action_button.can_purchase = false;

        if (stack.get_child_by_name ("buttons") != null) {
            stack.visible_child_name = "buttons";
        }

        switch (package.state) {
            case AppCenterCore.Package.State.NOT_INSTALLED:
                action_button.free_string = _("Install");
                action_button.sensitive = true;
                unowned var family = AppCenterCore.Family.get_default ();
                if (family.supervised) {
                    var waiting = family.state_of (app_ref ()) == "waiting";
                    action_button.free_string = waiting ? _("Asked") : _("Ask to Install");
                    action_button.sensitive = !waiting;
                    action_button.tooltip_text = waiting ? _("Waiting for a parent") : null;
                }

                // Setting the price (none) is what puts the label on the button
                action_button.amount = 0;

                action_button_revealer.reveal_child = !package.is_runtime_updates;
                open_button_revealer.reveal_child = false;

                break;
            case AppCenterCore.Package.State.INSTALLED:
                action_button_revealer.reveal_child = package.should_pay && updates_view;
                open_button_revealer.reveal_child = show_open && package.get_can_launch ();
                action_button.tooltip_text = null;
                action_button.sensitive = true;
                mark_unallowed.begin ();
                break;
            case AppCenterCore.Package.State.UPDATE_AVAILABLE:
                action_button.free_string = _("Update");

                if (!package.should_pay) {
                    action_button.amount = 0;
                }

                action_button_revealer.reveal_child = true;
                open_button_revealer.reveal_child = false;
                action_button.tooltip_text = null;
                action_button.sensitive = true;
                mark_held.begin ();

                break;
            case AppCenterCore.Package.State.INSTALLING:
            case AppCenterCore.Package.State.UPDATING:
            case AppCenterCore.Package.State.REMOVING:

                stack.set_visible_child_name ("progress");
                break;

            default:
                critical ("Unrecognised package state %s", package.state.to_string ());
                break;
        }
    }

    /* An update Flatpak is holding back says so, and the button leads to what it asks for */
    private async void mark_held () {
        if ((yield AppCenterCore.AppAccess.held (package)) == null
            || package.state != AppCenterCore.Package.State.UPDATE_AVAILABLE) {
            return;
        }
        action_button.free_string = _("Review…");
        action_button.tooltip_text = _("Needs approval: this update asks for more access on this computer");
        // A supervised account that has already asked is told so, as for a new install
        var family = AppCenterCore.Family.get_default ();
        var waiting = family.supervised && family.state_of (app_ref ()) == "waiting";
        if (waiting) {
            action_button.free_string = _("Asked");
            action_button.tooltip_text = _("Waiting for a parent");
        }
        action_button.sensitive = !waiting;
        // Setting the price (none) is what puts the label on the button
        action_button.amount = 0;
    }

    /* An app someone else installed has services this account has not allowed yet: they don't run until it does */
    private async void mark_unallowed () {
        if ((yield AppCenterCore.AppAccess.held (package)) == null
            || package.state != AppCenterCore.Package.State.INSTALLED) {
            return;
        }
        var family = AppCenterCore.Family.get_default ();
        var waiting = family.supervised && family.state_of (app_ref ()) == "waiting";
        action_button.free_string = waiting ? _("Asked") : _("Allow…");
        action_button.tooltip_text = waiting ? _("Waiting for a parent")
            : _("Needs your approval before its background parts run for you");
        action_button.sensitive = !waiting;
        action_button.amount = 0;
        action_button_revealer.reveal_child = true;
    }

    private void launch_package_app () {
        try {
            package.launch ();
        } catch (Error e) {
            warning ("Failed to launch %s: %s".printf (package.name, e.message));
        }
    }

    private async void action_clicked () {
        if (package.installed && !package.update_available) {
            if ((yield AppCenter.ApproveAccessDialog.offer (package, (Gtk.Window) get_root ()))
                || (yield AppCenterCore.AppAccess.held (package)) == null) {
                action_button_revealer.reveal_child = false;
            }
        } else if (package.update_available) {
            try {
                yield package.update ();
            } catch (Error e) {
                if (!(e is GLib.IOError.CANCELLED) && (yield AppCenter.ApproveAccessDialog.offer (package, (Gtk.Window) get_root ()))) {
                    action_clicked.begin ();
                } else if (!(e is GLib.IOError.CANCELLED) && (yield AppCenterCore.AppAccess.held (package)) == null) {
                    var fail_dialog = new UpgradeFailDialog (package, e.message) {
                        modal = true,
                        transient_for = (Gtk.Window) get_root ()
                    };
                    fail_dialog.present ();
                }
            }
        } else if (AppCenterCore.Family.get_default ().supervised) {
            yield ask_parent ();
        } else {
            yield package.install ();
        }
    }

    private string app_ref () {
        unowned var bundle = package.component.get_bundle (AppStream.BundleKind.FLATPAK);
        return bundle != null ? bundle.get_id () : "";
    }

    private async void ask_parent () {
        var family = AppCenterCore.Family.get_default ();
        if (family.bypasses_website_filter (package.component)
            && !(yield confirm_filter_bypass (package, (Gtk.Window) get_root ()))) {
            return;
        }

        try {
            yield AppCenterCore.Family.get_default ().ask (app_ref (), package.component.get_origin ());
        } catch (Error e) {
            DBusError.strip_remote_error (e);
            var dialog = new Granite.MessageDialog (
                _("Could not ask a parent"), e.message, new ThemedIcon ("dialog-warning"), Gtk.ButtonsType.CLOSE
            ) {
                modal = true,
                transient_for = (Gtk.Window) get_root ()
            };
            dialog.response.connect (dialog.destroy);
            dialog.present ();
        }
    }

    /* Before asking for an app that can get round the website filter: what that means, and that the parent is told */
    public static async bool confirm_filter_bypass (AppCenterCore.Package package, Gtk.Window? parent,
                                                    string parent_window = "") {
        var dialog = new Granite.MessageDialog (
            _("%s Can Get Around Website Limits").printf (package.name),
            _("Website blocking works in this app, but someone who uses the command line or types a website's number address can get around it. Your parent will see this warning when you ask."),
            new ThemedIcon ("dialog-warning"),
            Gtk.ButtonsType.CANCEL
        ) {
            modal = true,
            transient_for = parent
        };
        dialog.add_button (_("Ask Anyway"), Gtk.ResponseType.ACCEPT);

        var accepted = false;
        dialog.response.connect ((response) => {
            accepted = response == Gtk.ResponseType.ACCEPT;
            dialog.destroy ();
            confirm_filter_bypass.callback ();
        });
        Utils.set_parent_window (dialog, parent_window);
        dialog.present ();
        yield;
        return accepted;
    }
}

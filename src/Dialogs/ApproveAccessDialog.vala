/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* Asks before an install or update that Flatpak held back may go ahead */
public class AppCenter.ApproveAccessDialog : Granite.MessageDialog {
    public AppCenterCore.Package package { get; construct; }

    public ApproveAccessDialog (AppCenterCore.Package package) {
        Object (package: package);
    }

    construct {
        primary_text = _("Allow %s on This Computer?").printf (package.name);
        secondary_text = package.update_available ?
            _("This update asks for more access than the version you have. Only allow this if you trust it.") : null;
        image_icon = package.get_icon (48, scale_factor);
        modal = true;

        add_button (_("Don't Allow"), Gtk.ResponseType.CANCEL);
        var allow = add_button (_("Allow…"), Gtk.ResponseType.ACCEPT);
        allow.add_css_class (Granite.CssClass.SUGGESTED);
    }

    public enum Answer {
        NOTHING_HELD,
        ALLOWED,
        DECLINED,
        ASKED_PARENT
    }

    /* Shows what a held version asks for. True when it was allowed, so the caller can try again. */
    public static async bool offer (AppCenterCore.Package package, Gtk.Window? parent) {
        try {
            return (yield request (package, parent)) == Answer.ALLOWED;
        } catch (Error e) {
            warning ("The access of %s was not allowed: %s", package.name, e.message);
            return false;
        }
    }

    /* As offer (), saying what came of it. `parent_window` is another program's window, for a request made over D-Bus.
     * Throws when the access could not be shown or recorded. */
    public static async Answer request (AppCenterCore.Package package, Gtk.Window? parent,
                                        string parent_window = "") throws Error {
        var held = yield AppCenterCore.AppAccess.held (package);
        if (held == null) {
            return Answer.NOTHING_HELD;
        }

        // A supervised account asks a parent, who is shown the same and whose yes installs it
        var family = AppCenterCore.Family.get_default ();
        unowned var bundle = package.component.get_bundle (AppStream.BundleKind.FLATPAK);
        if (family.supervised && bundle != null) {
            if (family.state_of (bundle.get_id ()) == "waiting") {
                return Answer.ASKED_PARENT;
            }

            try {
                yield family.ask (bundle.get_id (), package.component.get_origin ());
                return Answer.ASKED_PARENT;
            } catch (GLib.Error e) {
                // No linked parent to send to: the prompt below takes a parent's password
                debug ("Could not ask a parent: %s", e.message);
            }
        }

        var dialog = new ApproveAccessDialog (package) {
            transient_for = parent
        };
        if (!package.update_available) {
            dialog.secondary_text = AppCenterCore.AppAccess.explanation (held.facts);
        }

        // Nothing is allowed that could not be shown
        dialog.custom_bin.append (new Widgets.AccessList (AppCenterCore.AppAccess.describe (held.facts)));

        var accepted = false;
        dialog.response.connect ((response) => {
            accepted = response == Gtk.ResponseType.ACCEPT;
            dialog.destroy ();
            request.callback ();
        });
        Utils.set_parent_window (dialog, parent_window);
        dialog.present ();
        yield;

        if (!accepted) {
            return Answer.DECLINED;
        }

        try {
            yield AppCenterCore.AppAccess.approve (held);
        } catch (Error e) {
            if (AppCenterCore.AppAccess.was_dismissed (e)) {
                return Answer.DECLINED;
            }

            DBusError.strip_remote_error (e);
            throw e;
        }

        return Answer.ALLOWED;
    }
}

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

    /* Shows what a held version asks for. True when it was allowed, so the caller can try again. */
    public static async bool offer (AppCenterCore.Package package, Gtk.Window? parent) {
        var held = yield AppCenterCore.AppAccess.held (package);
        if (held == null) {
            return false;
        }

        // A supervised account asks a parent, who is shown the same and whose yes installs it
        var family = AppCenterCore.Family.get_default ();
        unowned var bundle = package.component.get_bundle (AppStream.BundleKind.FLATPAK);
        if (family.supervised && bundle != null) {
            try {
                yield family.ask (bundle.get_id (), package.component.get_origin ());
                return false;
            } catch (GLib.Error e) {
                // No linked parent to send to: the prompt below takes a parent's password
                debug ("Could not ask a parent: %s", e.message);
            }
        }

        var dialog = new ApproveAccessDialog (package) {
            transient_for = parent
        };
        try {
            if (!package.update_available) {
                dialog.secondary_text = AppCenterCore.AppAccess.explanation (held.facts);
            }

            dialog.custom_bin.append (new Widgets.AccessList (AppCenterCore.AppAccess.describe (held.facts)));
        } catch (Error e) {
            // Nothing is allowed that could not be shown
            warning ("Could not read the access of %s: %s", held.app_id, e.message);
            return false;
        }

        var accepted = false;
        dialog.response.connect ((response) => {
            accepted = response == Gtk.ResponseType.ACCEPT;
            dialog.destroy ();
            offer.callback ();
        });
        dialog.present ();
        yield;

        if (!accepted) {
            return false;
        }

        try {
            yield AppCenterCore.AppAccess.approve (held);
            return true;
        } catch (Error e) {
            warning ("%s was not allowed: %s", held.app_id, e.message);
            return false;
        }
    }
}

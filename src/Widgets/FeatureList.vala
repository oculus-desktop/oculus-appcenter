/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* The switches, on an installed app's page, for what the computer does for the app itself */
public class AppCenter.Widgets.FeatureList : Gtk.Box {
    public AppCenterCore.Package package { get; construct; }

    public FeatureList (AppCenterCore.Package package) {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 12, package: package);
    }

    construct {
        map.connect (() => load.begin ());
        package.notify["state"].connect (() => load.begin ());
    }

    public async void load () {
        var features = yield AppCenterCore.AppAccess.features (package);

        unowned var old = get_first_child ();
        while (old != null) {
            remove (old);
            old = get_first_child ();
        }

        foreach (var feature in features) {
            append (row (feature));
        }
    }

    private Gtk.Widget row (AppCenterCore.AppAccess.Feature feature) {
        var title = new Gtk.Label (AppCenterCore.AppAccess.feature_title (feature.name)) {
            wrap = true,
            xalign = 0
        };
        var state = new Gtk.Label (feature.blocked ? _("Turned off by an administrator or parent")
                                   : (feature.allowed ? _("Allowed for you") : _("Not allowed for you"))) {
            wrap = true,
            xalign = 0
        };
        state.add_css_class (Granite.CssClass.DIM);
        state.add_css_class (Granite.CssClass.SMALL);

        var text = new Gtk.Box (VERTICAL, 2) { hexpand = true };
        text.append (title);
        text.append (state);

        var button = new Gtk.Button.with_label (feature.allowed ? _("Turn Off") : _("Allow…")) {
            valign = CENTER,
            sensitive = !feature.blocked
        };
        button.clicked.connect (() => {
            button.sensitive = false;
            change.begin (feature);
        });

        var box = new Gtk.Box (HORIZONTAL, 12);
        box.append (text);
        box.append (button);
        return box;
    }

    private async void change (AppCenterCore.AppAccess.Feature feature) {
        try {
            yield AppCenterCore.AppAccess.set_feature (feature, !feature.allowed);
        } catch (Error e) {
            // Turned down at the password prompt, most likely
            warning ("Could not change what %s may do: %s", feature.app_id, e.message);
        }
        yield load ();
    }
}

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* The lines of what an app may do on this computer, on its page and in the approval dialog */
public class AppCenter.Widgets.AccessList : Gtk.Box {
    public AccessList (AppCenterCore.AppAccess.Item[] items) {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 12);

        foreach (unowned var item in items) {
            var image = new Gtk.Image.from_icon_name (item.icon) {
                valign = START,
                accessible_role = PRESENTATION
            };

            var title = new Gtk.Label (item.title) {
                wrap = true,
                xalign = 0
            };

            var text = new Gtk.Box (VERTICAL, 2) { hexpand = true };
            text.append (title);

            if (item.detail != "") {
                var detail = new Gtk.Label (item.detail) {
                    wrap = true,
                    wrap_mode = WORD_CHAR,
                    xalign = 0
                };
                detail.add_css_class (Granite.CssClass.DIM);
                detail.add_css_class (Granite.CssClass.SMALL);
                text.append (detail);
            }

            var row = new Gtk.Box (HORIZONTAL, 12);
            row.append (image);
            row.append (text);
            if (item.changed != "") {
                var tag = new Gtk.Label (item.changed == "new" ? _("New") : _("Changed")) { valign = START };
                tag.add_css_class (Granite.CssClass.WARNING);
                tag.add_css_class (Granite.CssClass.SMALL);
                row.append (tag);
            }
            append (row);
        }
    }
}

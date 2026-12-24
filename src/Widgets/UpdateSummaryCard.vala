/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* The one place that says what the updates are doing, fixed above the list */
public class AppCenter.Widgets.UpdateSummaryCard : Granite.Bin {
    private Granite.HeaderLabel header;
    private Gtk.ProgressBar progress_bar;
    private Gtk.Spinner spinner;
    private Gtk.Button check_button;
    private Gtk.Button stop_button;
    private Gtk.Button update_button;

    private uint timeout_id;

    construct {
        header = new Granite.HeaderLabel ("") {
            ellipsize = END,
            size = H3
        };

        progress_bar = new Gtk.ProgressBar () {
            // Keeps its room when idle, so the list below never moves
            opacity = 0
        };

        var text_box = new Granite.Box (VERTICAL, HALF) {
            hexpand = true,
            valign = CENTER
        };
        text_box.append (header);
        text_box.append (progress_bar);
        text_box.add_css_class (Granite.CssClass.NUMERIC);

        spinner = new Gtk.Spinner ();

        check_button = new Gtk.Button.with_label (_("Check")) {
            action_name = "app.refresh",
            tooltip_text = _("Check for Updates"),
            valign = CENTER
        };

        stop_button = new Gtk.Button.with_label (_("Stop")) {
            valign = CENTER
        };

        update_button = new Gtk.Button.with_label (_("Update All")) {
            action_name = "app.update-all",
            valign = CENTER
        };
        update_button.add_css_class (Granite.CssClass.SUGGESTED);

        var box = new Granite.Box (HORIZONTAL) {
            margin_top = 12,
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12
        };
        box.append (text_box);
        box.append (spinner);
        box.append (check_button);
        box.append (stop_button);
        box.append (update_button);

        var card = new Granite.Bin () {
            child = box,
            margin_top = 6,
            margin_bottom = 12,
            margin_start = 18,
            margin_end = 18
        };
        card.add_css_class (Granite.CssClass.CARD);

        child = card;

        unowned var manager = AppCenterCore.UpdateManager.get_default ();
        unowned var backend = AppCenterCore.FlatpakBackend.get_default ();

        stop_button.clicked.connect (() => manager.session.stop ());

        manager.session.changed.connect (update);
        manager.notify["refreshing"].connect (update);
        backend.notify["updates-size"].connect (update);
        NetworkMonitor.get_default ().network_changed.connect (() => update ());
        AppCenter.App.settings.changed["last-refresh-time"].connect (update);

        // "Checked 5 minutes ago" goes stale by itself
        map.connect (() => {
            timeout_id = Timeout.add_seconds (60, () => {
                update ();
                return Source.CONTINUE;
            });
            update ();
        });
        unmap.connect (() => {
            Source.remove (timeout_id);
            timeout_id = 0;
        });
    }

    private static string last_checked () {
        var time = AppCenter.App.settings.get_int64 ("last-refresh-time");
        if (time == 0) {
            return _("Not checked yet");
        }

        return _("Checked %s").printf (
            Granite.DateTime.get_relative_datetime (new DateTime.from_unix_local (time)).down ()
        );
    }

    private void update () {
        unowned var manager = AppCenterCore.UpdateManager.get_default ();
        var session = manager.session;

        var failed = session.count (FAILED) + session.count (HELD);
        var done = session.count (DONE);
        var ready = session.count (READY) + session.count (SKIPPED);

        var title = "";
        var detail = "";
        var checking = manager.refreshing && !session.running;

        if (session.running && session.stopping) {
            title = _("Stopping…");
            detail = progress_detail (session);
        } else if (session.running) {
            var item = session.current;
            if (item != null) {
                var name = item.is_components ? _("App Components") : item.name;
                title = _("Updating %u of %u: %s").printf (session.position, session.total, name);
            } else {
                title = _("Updating…");
            }
            detail = progress_detail (session);
        } else if (checking) {
            title = _("Checking for Updates…");
            detail = last_checked ();
        } else if (failed > 0) {
            title = ngettext (
                "%u Update Could Not Be Installed", "%u Updates Could Not Be Installed", failed
            ).printf (failed);
            detail = done > 0 ?
                ngettext ("%u updated", "%u updated", done).printf (done) : last_checked ();
        } else if (ready > 0) {
            title = ngettext ("%u Update Available", "%u Updates Available", ready).printf (ready);
            var size = session.pending_size ();
            detail = size > 0 ?
                "%s · %s".printf (_("Up to %s").printf (GLib.format_size (size)), last_checked ()) :
                last_checked ();
        } else if (!NetworkMonitor.get_default ().network_available) {
            title = _("Offline");
            detail = _("Connect to the Internet to check for updates");
        } else {
            title = _("Everything Is Up to Date");
            detail = last_checked ();
        }

        header.label = title;
        header.secondary_text = detail;

        progress_bar.opacity = session.running ? 1 : 0;
        progress_bar.fraction = session.fraction;
        spinner.visible = checking;
        spinner.spinning = checking;
        check_button.visible = !session.running;
        stop_button.visible = session.running;
        stop_button.sensitive = !session.stopping;
        update_button.visible = !session.running && (ready > 0 || failed > 0);
        update_button.label = failed > 0 && ready == 0 ? _("Retry") : _("Update All");
    }

    private static string progress_detail (AppCenterCore.UpdateSession session) {
        string[] parts = { "%.0f%%".printf (Math.floor (session.fraction * 100)) };

        if (session.speed > 1000) {
            parts += _("%s/s").printf (GLib.format_size ((uint64) session.speed));
        }

        var left = session.seconds_left;
        if (left >= 90) {
            var minutes = (left + 30) / 60;
            parts += ngettext ("About %u minute left", "About %u minutes left", minutes).printf (minutes);
        } else if (left >= 45) {
            parts += _("About a minute left");
        } else if (left > 0) {
            parts += _("Less than a minute left");
        }

        return string.joinv (" · ", parts);
    }
}

/*
 * Copyright 2017–2021 elementary, Inc. (https://elementary.io)
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *
 * Authored by: Adam Bieńkowski <donadigos159@gmail.com>
 */

public class AppCenterCore.UpdateManager : Object {
    public signal void cache_update_failed (Error error);

    private const int SECONDS_BETWEEN_REFRESHES = 60 * 60 * 24;

    /* Apps and developer tools with an update, for the badges */
    public uint n_updates { get; private set; }

    public bool refreshing { get; private set; default = false; }

    public bool can_update_all {
        get {
            unowned var fp_client = FlatpakBackend.get_default ();
            return !updating_all && !session.running && (
                fp_client.updatable_packages.get_n_items () - fp_client.n_unpaid_updatable_packages > 0 ||
                MiseBackend.get_default ().n_outdated > 0
            );
        }
    }

    private bool _updating_all = false;
    public bool updating_all {
        get { return _updating_all; }
        private set {
            _updating_all = value;
            notify_property ("can-update-all");
        }
    }

    private GLib.DateTime last_refresh_time;
    private bool refresh_required = false;
    private uint refresh_timeout_id = 0;

    public UpdateSession session { get; private set; }

    construct {
        session = new UpdateSession ();
        // Never asked from here: this also runs by itself
        session.held.connect (notify_held);

        last_refresh_time = new DateTime.from_unix_utc (AppCenter.App.settings.get_int64 ("last-refresh-time"));

        unowned var fp_client = FlatpakBackend.get_default ();
        fp_client.updatable_packages.items_changed.connect (on_updatable_packages_changed);
        fp_client.notify["n-unpaid-updatable-packages"].connect (() => notify_property ("can-update-all"));
        MiseBackend.get_default ().changed.connect (on_updatable_packages_changed);

        AppCenter.App.settings.changed["automatic-updates"].connect (on_automatic_updates_changed);

        start_refresh_timeout ();

        NetworkMonitor.get_default ().network_changed.connect (on_network_changed);
    }

    private void on_automatic_updates_changed () {
        if (AppCenter.App.settings.get_boolean ("automatic-updates")) {
            update_all.begin ();
        }
    }

    private void on_updatable_packages_changed () {
        n_updates = FlatpakBackend.get_default ().updatable_packages.get_n_items () +
            MiseBackend.get_default ().n_outdated;
        notify_property ("can-update-all");
        update_badge.begin ();
    }

    private async void update_badge () {
        try {
            yield Granite.Services.Application.set_badge (n_updates);
            yield Granite.Services.Application.set_badge_visible (n_updates != 0);
        } catch (Error e) {
            warning ("Error setting updates badge: %s", e.message);
        }
    }

    private void start_refresh_timeout () {
        if (refresh_timeout_id != 0) {
            Source.remove (refresh_timeout_id);
            refresh_timeout_id = 0;
        }

        var seconds_since_last_refresh = new DateTime.now_utc ().difference (last_refresh_time) / GLib.TimeSpan.SECOND;

        if (seconds_since_last_refresh >= SECONDS_BETWEEN_REFRESHES) {
            refresh.begin ();
            return;
        }

        var seconds_to_next_refresh = SECONDS_BETWEEN_REFRESHES - (uint) seconds_since_last_refresh;

        refresh_timeout_id = Timeout.add_seconds_once (seconds_to_next_refresh, () => {
            refresh_timeout_id = 0;
            refresh.begin ();
        });
    }

    private void on_network_changed (bool network_available) {
        if (network_available && refresh_required) {
            refresh_required = false;
            Timeout.add_seconds_once (60, () => refresh.begin ());
        }
    }

    /**
     * This always forces a cache refresh and an update check, optionally starting the updates
     * if automatic updates are enabled. Since that is a very expensive operation
     * that also has effects on the browsing experience (blocking install jobs, etc.),
     * calls to this should be carefully considered.
     */
    public async void refresh () {
        if (Utils.is_running_in_demo_mode () || Utils.is_running_in_guest_session ()) {
            return;
        }

        if (refreshing) {
            return;
        }

        if (!NetworkMonitor.get_default ().network_available) {
            refresh_required = true;
            return;
        }

        unowned var app = Application.get_default ();
        ((SimpleAction) app.lookup_action ("refresh")).set_enabled (false);
        refreshing = true;
        session.clear_finished ();

        unowned var fp_client = FlatpakBackend.get_default ();

        var success = false;
        try {
            success = yield fp_client.refresh_cache (null);
        } catch (Error e) {
            critical ("Refresh cache failed: %s", e.message);
            cache_update_failed (e);
        }

        yield get_updates ();

        last_refresh_time = new DateTime.now_utc ();

        // If the refresh failed don't save the time so that we try again
        // immediately after app restart or system reboot
        if (success) {
            AppCenter.App.settings.set_int64 ("last-refresh-time", last_refresh_time.to_unix ());
        }

        start_refresh_timeout ();

        ((SimpleAction) app.lookup_action ("refresh")).set_enabled (true);
        refreshing = false;
    }

    private async void get_updates () {
        unowned FlatpakBackend fp_client = FlatpakBackend.get_default ();

        yield fp_client.get_updates ();
        update_panel_plugins.begin ();
        // Before deciding: its rows are what an automatic update goes through
        yield MiseBackend.get_default ().check ();

        if (AppCenter.App.settings.get_boolean ("automatic-updates")) {
            yield update_all ();
        } else {
            var application = Application.get_default ();
            if (n_updates > 0) {
                var title = ngettext ("Update Available", "Updates Available", n_updates);
                var body = MiseBackend.get_default ().n_outdated > 0 ?
                    ngettext ("%u update is available", "%u updates are available", n_updates).printf (n_updates) :
                    ngettext ("%u app update is available", "%u app updates are available", n_updates).printf (n_updates);

                var notification = new Notification (title);
                notification.set_body (body);
                notification.set_icon (new ThemedIcon ("software-update-available"));
                notification.set_default_action ("app.show-updates");

                application.send_notification ("com.oculusdesktop.software.updates", notification);
            } else {
                application.withdraw_notification ("com.oculusdesktop.software.updates");
            }
        }
    }

    /* Installs everything on offer. One app that fails does not stop the others; its row says what happened. */
    private async void update_panel_plugins () {
        if (!PanelPlugins.supported || Family.get_default ().supervised) {
            return;
        }

        unowned var plugins = PanelPlugins.get_default ();
        var application = Application.get_default ();
        try {
            var waiting = yield plugins.update_all (AppCenter.App.settings.get_boolean ("automatic-updates"));
            if (waiting == 0) {
                application.withdraw_notification ("com.oculusdesktop.software.plugin-updates");
                return;
            }

            var notification = new Notification (ngettext ("Panel Plugin Update", "Panel Plugin Updates", waiting));
            notification.set_body (ngettext (
                "%u panel plugin update is waiting for you",
                "%u panel plugin updates are waiting for you",
                waiting
            ).printf (waiting));
            notification.set_icon (new ThemedIcon ("software-update-available"));
            application.send_notification ("com.oculusdesktop.software.plugin-updates", notification);
        } catch (Error e) {
            warning ("Could not check panel plugins: %s", e.message);
        }
    }

    public async void update_all () {
        if (!can_update_all) {
            return;
        }

        updating_all = true;
        yield session.run_all ();
        updating_all = false;
    }

    private void notify_held (Package package) {
        var notification = new Notification (_("Update Needs Your Approval"));
        notification.set_body (_("%s asks for more access. Open it in Software and choose Review.").printf (package.name));
        notification.set_icon (new ThemedIcon ("software-update-available"));
        notification.set_default_action ("app.show-updates");
        Application.get_default ().send_notification (
            "com.oculusdesktop.software.held.%s".printf (package.normalized_component_id), notification
        );
    }

    private static GLib.Once<UpdateManager> instance;
    public static unowned UpdateManager get_default () {
        return instance.once (() => { return new UpdateManager (); });
    }
}

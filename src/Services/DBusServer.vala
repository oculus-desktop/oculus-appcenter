// -*- Mode: vala; indent-tabs-mode: nil; tab-width: 4 -*-
/*-
 * Copyright (c) 2017 elementary LLC. (https://elementary.io)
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

[DBus (name="com.oculusdesktop.software")]
public class DBusServer : Object {
    private static GLib.Once<DBusServer> instance;
    public static unowned DBusServer get_default () {
        return instance.once (() => { return new DBusServer (); });
    }

    /**
     * Installs a package that's id is component_id and also
     * sends a notification when installation finishes or shows
     * a dialog when installation fails
     *
     * @param compontent_id  the component ID to install
     */
    public void install (string component_id) throws Error {
        var package = AppCenterCore.FlatpakBackend.get_default ().get_package_for_component_id (component_id);
        if (package == null) {
            throw new IOError.FAILED ("Failed to find package for '%s' component ID".printf (component_id));
        }

        package.install.begin ();
    }

    /**
     * Installs an app, if it isn't yet, and has the person allow what it asks of this computer. The caller has already
     * asked whether to install it; the access dialog and the password prompt are still shown. Also covers an app
     * someone else installed that this account has not allowed.
     *
     * @param app_id  the component ID of the app
     * @param parent_window  the window to show dialogs over ("wayland:HANDLE"), or empty
     * @return "ready", "cancelled" or "waiting-for-parent"; anything that went wrong is a D-Bus error
     */
    public async string install_with_access (string app_id, string parent_window) throws Error {
        var application = GLib.Application.get_default ();
        application.hold ();
        try {
            return yield AppCenter.AccessRequest.run (app_id, parent_window);
        } finally {
            release_later (application);
        }
    }

    // Once the reply has been sent. Apart, because valac copies a finally block, and with it any lambda in it
    private static void release_later (GLib.Application application) {
        Idle.add_once (() => application.release ());
    }

    /**
     * Uninstalls a package that's id is component_id
     *
     * @param compontent_id  the component ID to uninstall
     */
    public void uninstall (string component_id) throws Error {
        var package = AppCenterCore.FlatpakBackend.get_default ().get_package_for_component_id (component_id);

        if (package == null) {
            var error = new IOError.FAILED ("Failed to find package for '%s' component ID".printf (component_id));
            new UninstallFailDialog (package, error.message).present ();
            throw error;
        }

        var uninstall_confirm_dialog = new UninstallConfirmDialog (package);
        uninstall_confirm_dialog.present ();

        uninstall_confirm_dialog.response.connect ((response) => {
            if (response == Gtk.ResponseType.ACCEPT) {
                package.uninstall.begin ((obj, res) => {
                    try {
                        package.uninstall.end (res);
                    } catch (Error e) {
                        critical (e.message);
                    }
                });
            }

            uninstall_confirm_dialog.destroy ();
        });
    }

    /**
     * Updates a package that's id is component_id
     *
     * @param compontent_id  the component ID to update
     */
    public void update (string component_id) throws Error {
        var package = AppCenterCore.FlatpakBackend.get_default ().get_package_for_component_id (component_id);
        if (package == null) {
            throw new IOError.FAILED ("Failed to find package for '%s' component ID".printf (component_id));
        }

        package.update.begin ();
    }

    /**
     * Gets the component ID for the specified desktop ID
     *
     * @param desktop_id  the desktop ID (must include ".desktop" extension)
     * @return the component ID, if not found returns empty string
     */
    public string get_component_from_desktop_id (string desktop_id) throws Error {
        var package = AppCenterCore.FlatpakBackend.get_default ().get_package_for_desktop_id (desktop_id);
        if (package != null) {
            return package.component.get_id ();
        }

        return "";
    }

    /**
     * Searches for a query in the AppStream database
     *
     * @param query  the query to search for
     * @return a list of component ID's that match the query
     */
    public string[] search_components (string query) throws Error {
        var packages = AppCenterCore.FlatpakBackend.get_default ().search_applications (query, null);
        string[] components = {};
        foreach (var package in packages) {
            components += package.component.get_id ();
        }

        return components;
    }
}

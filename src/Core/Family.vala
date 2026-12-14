/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

[DBus (name = "com.oculusdesktop.Family1")]
private interface AppCenterCore.FamilyService : Object {
    public signal void requests_changed ();
    public abstract async bool can_ask () throws GLib.Error;
    public abstract async void ask_install (string app_ref, string remote) throws GLib.Error;
    public abstract async string get_requests () throws GLib.Error;
}

/* For an account a parent supervises, installing an app is asking for it: the family service (oculus-family) sends
 * the request and installs the app once a parent approves. */
public class AppCenterCore.Family : Object {
    /* `supervised` or a request's state changed */
    public signal void changed ();

    public bool supervised { get; private set; default = false; }

    private FamilyService? service = null;
    private HashTable<string, string> states = new HashTable<string, string> (str_hash, str_equal);

    private static Family? instance = null;
    public static unowned Family get_default () {
        if (instance == null) {
            instance = new Family ();
        }
        return instance;
    }

    private Family () {
        connect_service.begin ();
    }

    private async void connect_service () {
        try {
            var proxy = yield Bus.get_proxy<FamilyService> (BusType.SYSTEM, "com.oculusdesktop.Family1",
                                                            "/com/oculusdesktop/Family1",
                                                            DBusProxyFlags.DO_NOT_AUTO_START);
            if (((DBusProxy) proxy).g_name_owner == null) {
                return;
            }
            service = proxy;
            proxy.requests_changed.connect (() => update.begin ());
            yield update ();
        } catch (GLib.Error e) {
            debug ("No family service: %s", e.message);
        }
    }

    private async void update () {
        try {
            supervised = yield service.can_ask ();
            var parser = new Json.Parser ();
            parser.load_from_data (yield service.get_requests ());
            var found = new HashTable<string, string> (str_hash, str_equal);
            foreach (var element in parser.get_root ().get_array ().get_elements ()) {
                var request = element.get_object ().get_object_member ("request");
                if (!request.get_boolean_member ("incoming") && request.get_string_member ("kind") == "install") {
                    found[request.get_string_member ("detail")] = request.get_string_member ("state");
                }
            }
            states = found;
        } catch (GLib.Error e) {
            debug ("Could not read the requests: %s", e.message);
        }
        changed ();
    }

    /* "" if the app has not been asked for, else "waiting", "approved", "done", "declined" or "failed" */
    public string state_of (string app_ref) {
        return states[app_ref] ?? "";
    }

    public async void ask (string app_ref, string remote) throws GLib.Error {
        yield service.ask_install (app_ref, remote);
        yield update ();
    }
}

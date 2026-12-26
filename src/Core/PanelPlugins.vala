/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/*
 * Panel plugins (Omarchy bar plugins). The "omarchy" command of oculus-panel-omarchy does the work; this runs it and
 * reads what it prints.
 */
public class AppCenterCore.PanelPlugins : Object {
    public class Available : Object {
        public string id;
        public string name;
        public string description;
        public string author;
        public string license;
        public string repo;
        public string preview;
        public bool verified;
        public string image;
        public string second_image;
        public string category;
        public string[] tags;
        public string version;
        /* ISO dates, so they sort as text */
        public string added;
        public string updated;
        public int64 copies;
        public int64 hearts;
        public int64 stars;
    }

    public class Installed : Object {
        public string id;
        public string name;
        public string description;
        public string version;
        public string repo;
        public bool enabled;
        public bool full_access;
        /* What a held update asks for, one line each. Empty when none is held. */
        public string[] held_needs;
    }

    /* What installing would get, before anything is installed */
    public class Offer : Object {
        public string name;
        public bool verified;
        public string[] needs;
        public Json.Object wants;
    }

    /* The installed plugins or their updates changed */
    public signal void changed ();

    private static GLib.Once<PanelPlugins> instance;
    public static unowned PanelPlugins get_default () {
        return instance.once (() => new PanelPlugins ());
    }

    public static bool supported {
        get { return Environment.find_program_in_path ("omarchy") != null; }
    }

    private async string run (string[] arguments) throws Error {
        string[] command = { "omarchy", "plugin" };
        foreach (unowned var argument in arguments) {
            command += argument;
        }

        var process = new Subprocess.newv (command, STDOUT_PIPE | STDERR_PIPE);
        string output, errors;
        yield process.communicate_utf8_async (null, null, out output, out errors);
        if (!process.get_successful ()) {
            var message = errors.strip ();
            throw new IOError.FAILED ("%s", message.has_prefix ("omarchy: ") ? message.substring (9) : message);
        }
        return output;
    }

    private static Json.Node parse (string text) throws Error {
        var node = Json.from_string (text);
        if (node == null) {
            throw new IOError.INVALID_DATA ("No reply from omarchy");
        }
        return node;
    }

    private static string[] strings (Json.Object object, string name) {
        string[] result = {};
        if (object.has_member (name)) {
            foreach (var node in object.get_array_member (name).get_elements ()) {
                result += node.get_string ();
            }
        }
        return result;
    }

    public async GenericArray<Available> get_available (bool refresh = false) throws Error {
        string[] arguments = { "catalog", "--json" };
        if (refresh) {
            arguments += "--refresh";
        }

        var result = new GenericArray<Available> ();
        foreach (var node in parse (yield run (arguments)).get_array ().get_elements ()) {
            unowned var object = node.get_object ();
            var commit = object.get_string_member_with_default ("commit", "");
            result.add (new Available () {
                id = object.get_string_member ("id"),
                name = object.get_string_member_with_default ("name", ""),
                description = object.get_string_member_with_default ("description", ""),
                author = object.get_string_member_with_default ("author", ""),
                license = object.get_string_member_with_default ("license", ""),
                repo = object.get_string_member_with_default ("repo", ""),
                preview = object.get_string_member_with_default ("preview", ""),
                verified = commit != "" && commit == object.get_string_member_with_default ("verified_commit", ""),
                copies = object.get_int_member_with_default ("copies", 0),
                image = object.get_string_member_with_default ("image", ""),
                second_image = object.get_string_member_with_default ("second_image", ""),
                category = object.get_string_member_with_default ("category", "Other"),
                tags = strings (object, "tags"),
                version = object.get_string_member_with_default ("version", ""),
                added = object.get_string_member_with_default ("added", ""),
                updated = object.get_string_member_with_default ("updated", ""),
                hearts = object.get_int_member_with_default ("hearts", 0),
                stars = object.get_int_member_with_default ("stars", 0)
            });
        }
        return result;
    }

    public async GenericArray<Installed> get_installed () throws Error {
        var result = new GenericArray<Installed> ();
        foreach (var node in parse (yield run ({ "list", "--json" })).get_array ().get_elements ()) {
            unowned var object = node.get_object ();
            var allowed = object.get_object_member ("allowed");
            result.add (new Installed () {
                id = object.get_string_member ("id"),
                name = object.get_string_member_with_default ("name", ""),
                description = object.get_string_member_with_default ("description", ""),
                version = object.get_string_member_with_default ("version", ""),
                repo = object.get_string_member_with_default ("repo", ""),
                enabled = object.get_boolean_member_with_default ("enabled", false),
                full_access = allowed.get_boolean_member_with_default ("full_access", false),
                held_needs = strings (object, "held_needs")
            });
        }
        return result;
    }

    /* "what" is a marketplace id or a repository address */
    public async Offer check (string what) throws Error {
        var object = parse (yield run ({ "check", "--", what })).get_object ();
        return new Offer () {
            name = object.get_string_member ("name"),
            verified = object.get_boolean_member_with_default ("verified", false),
            needs = strings (object, "needs"),
            wants = object.get_object_member ("wants")
        };
    }

    public async void add (string what, Offer offer, bool full_access) throws Error {
        var allow = new Json.Object ();
        offer.wants.foreach_member ((object, name, node) => allow.set_member (name, node.copy ()));
        if (full_access) {
            allow.set_boolean_member ("full_access", true);
        }

        var node = new Json.Node (OBJECT);
        node.set_object (allow);
        yield run ({ "add", "--allow=" + Json.to_string (node, false), "--", what });
        changed ();
    }

    public async void set_enabled (string id, bool enabled) throws Error {
        yield run ({ enabled ? "enable" : "disable", "--", id });
        changed ();
    }

    public async void remove (string id) throws Error {
        yield run ({ "remove", "--", id });
        changed ();
    }

    /* Allows what a held update asks for, and installs it */
    public async void approve (string id) throws Error {
        yield run ({ "update", "--approve", "--", id });
        changed ();
    }

    /*
     * With "install", updates every plugin that does not ask for more than it has; otherwise only looks. Returns how
     * many are waiting for the user.
     */
    public async uint update_all (bool install) throws Error {
        var arguments = install ? new string[] { "update", "--json" } : new string[] { "update", "--json", "--check" };
        uint waiting = 0;
        var updated = false;
        var results = parse (yield run (arguments)).get_object ();
        foreach (unowned var id in results.get_members ()) {
            var result = results.get_string_member (id);
            if (result == "held" || result == "available") {
                waiting++;
            } else if (result == "updated") {
                updated = true;
            } else if (result.has_prefix ("failed")) {
                warning ("Panel plugin %s: %s", id, result);
            }
        }

        if (updated) {
            changed ();
        }
        return waiting;
    }
}

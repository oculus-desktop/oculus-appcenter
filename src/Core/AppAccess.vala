/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* What an app that installs services on the computer may do (oculus-app-services). The facts are worked out from the
 * app's signed policy, so apart from the policies' descriptions an app cannot choose the words. */
namespace AppCenterCore.AppAccess {
    public const string APPSTREAM_KEY = "com.oculusdesktop.services";

    private const string NAME = "com.oculusdesktop.AppServices";
    private const string OBJECT = "/com/oculusdesktop/AppServices";

    public class Item : Object {
        public string icon { get; construct; }
        public string title { get; construct; }
        public string detail { get; construct; }
        /* "new" or "changed" in an update, else "" */
        public string changed { get; construct; }

        public Item (string icon, string title, string detail = "", string changed = "") {
            Object (icon: icon, title: title, detail: detail, changed: changed);
        }
    }

    /* A version that Flatpak is holding back until someone allows what it asks for */
    public class Held : Object {
        public string app_id;
        public string facts;
    }

    private string[] strings (Json.Object object, string member) {
        string[] result = {};
        if (object.has_member (member)) {
            foreach (unowned var node in object.get_array_member (member).get_elements ()) {
                result += node.get_string () ?? "";
            }
        }
        return result;
    }

    private Json.Object[] objects (Json.Object object, string member) {
        Json.Object[] result = {};
        if (object.has_member (member)) {
            foreach (unowned var node in object.get_array_member (member).get_elements ()) {
                result += node.get_object ();
            }
        }
        return result;
    }

    private string when_it_runs (string[] activation) {
        string[] words = {};
        foreach (unowned var kind in activation) {
            switch (kind) {
                case "persistent":
                    words += _("Always running");
                    break;
                case "dbus":
                    words += _("Started when the app needs it");
                    break;
                case "socket":
                    words += _("Started by a connection");
                    break;
                case "timer":
                    words += _("Runs on a schedule");
                    break;
            }
        }
        return string.joinv (" · ", words);
    }

    /* A policy's description in the reader's language, where the app has one */
    private string description (Json.Object policy) {
        if (policy.has_member ("translations")) {
            var translations = policy.get_object_member ("translations");
            foreach (unowned var language in Intl.get_language_names ()) {
                if (translations.has_member (language)) {
                    return translations.get_string_member (language) ?? "";
                }
            }
        }
        return policy.get_string_member ("description") ?? "";
    }

    private string changed (Json.Object? object, string member = "changed") {
        return object != null && object.has_member (member) ? object.get_string_member (member) : "";
    }

    /* Which hardware, in our words: the app's own description only says what for */
    private string hardware (Json.Object block) {
        string[] lines = { description (block) };
        var hid = strings (block, "hid").length;
        if (hid > 0) {
            lines += ngettext ("%d model of keyboard, mouse or similar device. It can read what you type or click on it",
                               "%d models of keyboards, mice or similar devices. It can read what you type or click on them",
                               hid).printf (hid);
        }
        var usb = strings (block, "usb").length;
        if (usb > 0) {
            lines += ngettext ("%d model of USB device", "%d models of USB devices", usb).printf (usb);
        }
        foreach (unowned var bus in strings (block, "buses")) {
            lines += bus == "smbus"
                ? _("The system management bus, which reaches parts of the mainboard and memory")
                : _("Everything on the %s bus").printf (bus);
        }
        return string.joinv ("\n", lines);
    }

    private string folder (string path) {
        switch (path) {
            case "{store}":
                return _("its own stored files");
            case "{caller.home}":
                return _("your home folder");
            case "{app.extra}":
                return _("the parts of the app it downloaded");
            default:
                return path;
        }
    }

    /* What a capability lets whoever holds it do, in our words */
    private string power (string capability) {
        switch (capability) {
            case "CAP_SYS_ADMIN":
                return _("Do anything an administrator can");
            case "CAP_SETUID":
            case "CAP_SETGID":
                return _("Act as any account, including the administrator");
            case "CAP_DAC_OVERRIDE":
                return _("Change files in its folders, whoever they belong to");
            case "CAP_DAC_READ_SEARCH":
                return _("Read files in its folders, whoever they belong to");
            case "CAP_CHOWN":
                return _("Change who owns files in its folders");
            case "CAP_FOWNER":
                return _("Change the permissions of files in its folders");
            case "CAP_NET_ADMIN":
                return _("Change how the computer connects to networks");
            case "CAP_NET_BIND_SERVICE":
                return _("Offer services on the network");
            default:
                return capability;
        }
    }

    private string[] powers (Json.Object object, string member) {
        string[] result = {};
        foreach (unowned var cap in strings (object, member)) {
            result += "%s (%s)".printf (power (cap), cap);
        }
        return result;
    }

    /* What a service was given on the computer beyond running */
    private string[] reaches (Json.Object service) {
        string[] result = {};
        foreach (unowned var name in strings (service, "talk")) {
            result += _("Controls %s in your session").printf (name);
        }
        foreach (unowned var name in strings (service, "system-talk")) {
            result += _("Controls the system service %s").printf (name);
        }
        if (service.has_member ("uses") && service.get_string_member ("uses") != "") {
            result += _("Shares files and sockets with the %s service").printf (service.get_string_member ("uses"));
        }
        if (strings (service, "devices").length > 0) {
            result += _("Uses hardware directly");
        }
        if (service.has_member ("session-audio") && service.get_boolean_member ("session-audio")) {
            result += _("Can play sound and listen to your microphone");
        }
        foreach (unowned var entry in strings (service, "paths")) {
            var path = entry.substring (0, entry.length - 3);
            result += entry.has_suffix (":rw") ? _("Can change files in %s").printf (path)
                : _("Can read files in %s").printf (path);
        }
        var capabilities = strings (service, "capabilities");
        if (capabilities.length > 0) {
            result += _("Can: %s").printf (string.joinv (", ", powers (service, "capabilities")));
        }
        return result;
    }

    /* What the computer does for an app itself, which each person allows and may take back */
    private const string[] FEATURES = { "identify-callers", "verify-user", "keep-secrets", "panel-indicator" };

    /* What a new install is told. An app with no services of its own installs nothing: it only asks. */
    public static string explanation (string facts_json) throws Error {
        var parser = new Json.Parser ();
        parser.load_from_data (facts_json);
        var facts = parser.get_root ().get_object ();
        var asks = false;
        foreach (unowned var feature in FEATURES) {
            asks = asks || (facts.has_member (feature) && facts.get_boolean_member (feature));
        }
        var only_asks = asks && facts.has_member ("services")
            && facts.get_array_member ("services").get_length () == 0;

        return only_asks
            ? _("It asks this computer to do these things for it. Only allow this if you trust it.")
            : _("It installs parts that run outside the app. Only allow this if you trust it.");
    }

    public string feature_title (string feature) {
        switch (feature) {
            case "identify-callers":
                return _("Identify other apps");
            case "keep-secrets":
                return _("Keep its data locked to you");
            case "panel-indicator":
                return _("Add an indicator to the panel");
            default:
                return _("Ask you to confirm it's you");
        }
    }

    public string feature_detail (string feature) {
        switch (feature) {
            case "identify-callers":
                return _("Learns which app is asking it for something.");
            case "keep-secrets":
                return _("Keeps the key to its saved data in the security chip, opened when you sign in.");
            case "panel-indicator":
                return _("Shows its own icon and menu at the top of the screen. It can also draw over other apps and read the keyboard while it does.");
            default:
                return _("Asks for your password or PIN before it does something for you.");
        }
    }

    private string feature_icon (string feature) {
        switch (feature) {
            case "identify-callers":
                return "dialog-information-symbolic";
            case "keep-secrets":
                return "changes-prevent-symbolic";
            case "panel-indicator":
                return "view-more-horizontal-symbolic";
            default:
                return "dialog-password-symbolic";
        }
    }

    /* How one of them stands for the person using Software */
    public class Feature : Object {
        public string app_id;
        public string name;
        public bool allowed;
        /* Turned off by an administrator or parent */
        public bool blocked;
    }

    /* Those of an installed app. None on a computer without the service. */
    public async Feature[] features (Package package) {
        Feature[] result = {};
        var id = app_id (package);
        if (id == null) {
            return result;
        }
        try {
            var bus = yield Bus.get (BusType.SYSTEM);
            var reply = yield bus.call (NAME, OBJECT, NAME, "ListFeatures", new Variant ("(u)", (uint) Posix.getuid ()),
                                        new VariantType ("(s)"), DBusCallFlags.NONE, -1);
            foreach (unowned var node in Json.from_string (reply.get_child_value (0).get_string ()).get_array ()
                     .get_elements ()) {
                var row = node.get_object ();
                if (row.get_string_member ("app") == id) {
                    result += new Feature () {
                        app_id = id,
                        name = row.get_string_member ("feature"),
                        allowed = row.get_boolean_member ("allowed"),
                        blocked = row.get_boolean_member ("blocked")
                    };
                }
            }
        } catch (Error e) {
            debug ("No features for %s: %s", id, e.message);
        }
        return result;
    }

    /* Turning one on asks for a password */
    public async void set_feature (Feature feature, bool allowed) throws Error {
        var bus = yield Bus.get (BusType.SYSTEM);
        yield bus.call (NAME, OBJECT, NAME, "SetFeature",
                        new Variant ("(ssb)", feature.app_id, feature.name, allowed), null,
                        DBusCallFlags.ALLOW_INTERACTIVE_AUTHORIZATION, int.MAX);
    }

    /* The warnings first */
    public Item[] describe (string facts_json) throws Error {
        var parser = new Json.Parser ();
        parser.load_from_data (facts_json);
        var facts = parser.get_root ().get_object ();

        var lines = facts.has_member ("changed") ? facts.get_object_member ("changed") : null;
        Item[] items = {};
        // A part that would be left out here; an app that needs it isn't listed at all
        var host = Compatibility.Host.current ();
        foreach (unowned var service in objects (facts, "services")) {
            var missing = host.missing (facts, service);
            if (missing.length > 0) {
                items += new Item ("dialog-information-symbolic", _("Part of this app won't work on this computer"),
                                   _("It needs %s").printf (string.joinv (", ", missing)));
            }
        }
        if (facts.get_boolean_member ("root-helper")) {
            items += new Item ("dialog-warning-symbolic", _("Runs its own program with more access than an app has"),
                               string.joinv ("\n", powers (facts, "action-capabilities")),
                               changed (lines, "root-helper") + changed (lines, "action-capabilities"));
        }
        string[] folders = {};
        foreach (unowned var path in strings (facts, "writable")) {
            folders += _("Can change files in %s").printf (folder (path));
        }
        foreach (unowned var path in strings (facts, "readable")) {
            folders += _("Can read files in %s").printf (folder (path));
        }
        if (folders.length > 0) {
            var marks = changed (lines, "writable");
            items += new Item ("folder-symbolic", _("Reaches folders outside the app"), string.joinv ("\n", folders),
                               marks != "" ? marks : changed (lines, "readable"));
        }
        var as_you = strings (facts, "caller-actions");
        if (as_you.length > 0) {
            items += new Item ("dialog-warning-symbolic", _("Runs programs as you, outside the app's sandbox"),
                               string.joinv ("\n", as_you));
        }
        var commands = strings (facts, "commands");
        if (commands.length > 0) {
            items += new Item ("dialog-warning-symbolic", _("Runs system commands as administrator"),
                               string.joinv ("\n", commands), changed (lines, "commands"));
        }
        if (facts.get_boolean_member ("host-mounts")) {
            items += new Item ("dialog-warning-symbolic", _("Can attach folders and disks that other apps see"), "",
                               changed (lines, "host-mounts"));
        }
        var units = facts.has_member ("units") ? strings (facts, "units") : new string[0];
        if (units.length > 0) {
            items += new Item ("system-run-symbolic", _("Turns system services on and off"), string.joinv ("\n", units),
                               changed (lines, "units"));
        }
        if (facts.has_member ("extensions") && strings (facts, "extensions").length > 0) {
            items += new Item ("folder-download-symbolic", _("Downloads optional parts of the app"), "",
                               changed (lines, "extensions"));
        }
        var sysexts = facts.has_member ("sysexts") ? strings (facts, "sysexts") : new string[0];
        if (sysexts.length > 0) {
            items += new Item ("dialog-warning-symbolic", _("Adds software to the computer for everyone who uses it"),
                               string.joinv ("\n", sysexts), changed (lines, "sysexts"));
        }
        var owned = facts.has_member ("owned-folders") ? strings (facts, "owned-folders") : new string[0];
        if (owned.length > 0) {
            items += new Item ("folder-symbolic", _("Keeps its own files on the computer, for all users"),
                               string.joinv ("\n", owned), changed (lines, "owned-folders"));
        }
        if (facts.has_member ("shares-folders") && facts.get_boolean_member ("shares-folders")) {
            items += new Item ("folder-symbolic", _("Makes folders you choose available to the app"), "",
                               changed (lines, "shares-folders"));
        }
        foreach (unowned var name in FEATURES) {
            if (facts.has_member (name) && facts.get_boolean_member (name)) {
                items += new Item (feature_icon (name), feature_title (name), feature_detail (name),
                                   changed (lines, name));
            }
        }
        foreach (unowned var block in objects (facts, "devices")) {
            items += new Item ("dialog-warning-symbolic", _("Uses your hardware directly"), hardware (block),
                               changed (block));
        }
        foreach (unowned var policy in objects (facts, "policies")) {
            string[] detail = { description (policy) };
            foreach (unowned var line in powers (policy, "capabilities")) {
                detail += line;
            }
            if (policy.has_member ("persist") && policy.get_boolean_member ("persist")) {
                detail += _("Asks for a password once, and keeps this until you remove it in Security & Privacy");
            } else if (policy.get_string_member ("auth") != "yes") {
                detail += _("Asks for a password first");
            }
            var title = policy.has_member ("name") ? policy.get_string_member ("name") : "";
            items += new Item ("security-high-symbolic", title != "" ? title : description (policy),
                               string.joinv ("\n", detail), changed (policy));
        }
        foreach (unowned var service in objects (facts, "services")) {
            string[] detail = { when_it_runs (strings (service, "activation")) };
            if (service.get_boolean_member ("network")) {
                detail += _("Uses the network");
            }
            var listen = strings (service, "listen");
            if (listen.length > 0) {
                detail += _("Accepts connections on %s").printf (string.joinv (", ", listen));
            }
            var home = service.get_string_member ("home");
            if (home != "none") {
                detail += home == "read-only" ? _("Can read your files") : _("Can read and change your files");
            }
            if (service.has_member ("open-schedule") && service.get_boolean_member ("open-schedule")) {
                detail += _("Its schedule can be changed without an administrator");
            }
            foreach (unowned var line in reaches (service)) {
                detail += line;
            }
            var system = service.get_boolean_member ("system");
            items += new Item (
                "system-run-symbolic",
                system ? _("Background service for the whole computer") : _("Background service, running as you"),
                string.joinv (" · ", detail),
                changed (service)
            );
        }
        return items;
    }

    /* The app ID in a ref such as app/com.example.App/x86_64/stable */
    private string? app_id (Package package) {
        unowned var bundle = package.component.get_bundle (AppStream.BundleKind.FLATPAK);
        if (bundle == null) {
            return null;
        }
        var parts = bundle.get_id ().split ("/");
        return parts.length == 4 && parts[0] == "app" ? parts[1] : null;
    }

    /* Non-null when an install or update of `package` is waiting for an answer. Anything else, including a computer
     * without the service, is not. */
    public async Held? held (Package package) {
        var id = app_id (package);
        if (id == null) {
            return null;
        }
        try {
            var bus = yield Bus.get (BusType.SYSTEM);
            var reply = yield bus.call (NAME, OBJECT, NAME, "Review", new Variant ("(s)", id),
                                        new VariantType ("(sasas)"), DBusCallFlags.NONE, -1);
            if (reply.get_child_value (1).n_children () == 0 && reply.get_child_value (2).n_children () == 0) {
                return null;
            }
            return new Held () { app_id = id, facts = reply.get_child_value (0).get_string () };
        } catch (Error e) {
            debug ("No access to review for %s: %s", id, e.message);
            return null;
        }
    }

    /* Whether `error`, from approving or from turning a feature on, is the password prompt having been closed */
    public bool was_dismissed (Error error) {
        var name = DBusError.get_remote_error (error);
        return name == NAME + ".Error.NotAllowed" || name == "org.freedesktop.PolicyKit1.Error.Cancelled";
    }

    /* Allows exactly what `held` showed; polkit asks for the password */
    public async void approve (Held held) throws Error {
        var parser = new Json.Parser ();
        parser.load_from_data (held.facts);
        var digest = parser.get_root ().get_object ().get_string_member ("digest");
        var bus = yield Bus.get (BusType.SYSTEM);
        yield bus.call (NAME, OBJECT, NAME, "Approve", new Variant ("(ss)", held.app_id, digest), null,
                        DBusCallFlags.ALLOW_INTERACTIVE_AUTHORIZATION, int.MAX);
    }
}

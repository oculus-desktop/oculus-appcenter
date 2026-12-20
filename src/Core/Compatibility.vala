/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* Whether this computer can run what an app installs on it (oculus-app-services): the release, libraries, programs and
 * buses its services need, as its access facts list them. oculus-app-services holds the app to the same at install. */
namespace AppCenterCore.Compatibility {
    public class Host : Object {
        public string version = "";
        public string root = "/";

        public Host (string version, string root = "/") {
            this.version = version;
            this.root = root;
        }

        public static Host current () {
            return new Host (Environment.get_os_info (OsInfoKey.VERSION_ID) ?? "");
        }

        private bool has (string path, FileTest test = FileTest.EXISTS) {
            return FileUtils.test (Path.build_filename (root, path), test);
        }

        /* Why one service of `facts` can't run here, or nothing if it can */
        public string[] missing (Json.Object facts, Json.Object service) {
            string[] reasons = {};
            var needed = service.has_member ("min-platform") ? service.get_string_member ("min-platform") : "";
            if (needed != "" && older (version, needed)) {
                reasons += _("Oculus Desktop %s or later").printf (needed);
            }
            foreach (unowned var soname in strings (service, "needs-libraries")) {
                if (!has ("usr/lib64/" + soname) && !has ("usr/lib/" + soname)) {
                    reasons += soname;
                }
            }
            foreach (unowned var program in strings (service, "needs-programs")) {
                if (!has (program, FileTest.IS_EXECUTABLE)) {
                    reasons += program;
                }
            }
            if (facts.has_member ("devices")) {
                var used = strings (service, "devices");
                foreach (unowned var node in facts.get_array_member ("devices").get_elements ()) {
                    var block = node.get_object ();
                    if (block.get_string_member ("name") in used) {
                        foreach (unowned var bus in strings (block, "buses")) {
                            if (!has ("usr/share/oculus-app-services/devices.d/" + bus + ".ini")) {
                                reasons += _("the %s bus").printf (bus);
                            }
                        }
                    }
                }
            }
            return reasons;
        }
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

    /* Dotted numbers, so that 27.10 is after 27.9 and 27 is 27.0 */
    private bool older (string have, string need) {
        var left = have.split (".");
        var right = need.split (".");
        for (var i = 0; i < int.max (left.length, right.length); i++) {
            var x = i < left.length ? int.parse (left[i]) : 0;
            var y = i < right.length ? int.parse (right[i]) : 0;
            if (x != y) {
                return x < y;
            }
        }
        return false;
    }

    /* False when a part the app can't do without can't run here. Facts that can't be read say nothing: the host
     * refuses the install if it has to. */
    public bool runs_here (string facts_json, Host host) {
        try {
            var node = Json.from_string (facts_json);
            if (node == null || node.get_node_type () != Json.NodeType.OBJECT) {
                return true;
            }
            var facts = node.get_object ();
            if (!facts.has_member ("services")) {
                return true;
            }
            var services = facts.get_array_member ("services");
            foreach (unowned var item in services.get_elements ()) {
                var service = item.get_object ();
                if (service.has_member ("required") && !service.get_boolean_member ("required")) {
                    continue;
                }
                if (host.missing (facts, service).length > 0) {
                    return false;
                }
                // A service is no use without the one it uses
                var uses = service.has_member ("uses") ? service.get_string_member ("uses") : "";
                foreach (unowned var other in services.get_elements ()) {
                    if (uses != "" && other.get_object ().get_string_member ("name") == uses
                        && host.missing (facts, other.get_object ()).length > 0) {
                        return false;
                    }
                }
            }
        } catch (Error e) {
            debug ("Unreadable access facts: %s", e.message);
        }
        return true;
    }
}

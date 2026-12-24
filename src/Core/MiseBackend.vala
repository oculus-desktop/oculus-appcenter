/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

public class AppCenterCore.MiseTool : Object {
    public string name { get; construct; }
    public string current { get; construct; }
    public string latest { get; construct; }

    public MiseTool (string name, string current, string latest) {
        Object (name: name, current: current, latest: latest);
    }
}

/* The developer tools this user installed with mise (https://mise.jdx.dev). Software only keeps them up to date: it
 * installs and removes none, and reads only the global config, never a project's. */
public class AppCenterCore.MiseBackend : Object {
    private const uint CHECK_TIMEOUT_SECONDS = 120;

    /* The list of outdated tools is not what it was */
    public signal void changed ();

    private Gee.ArrayList<MiseTool> tools = new Gee.ArrayList<MiseTool> ();
    private uint upgrading = 0;

    public Gee.List<MiseTool> outdated {
        owned get { return tools.read_only_view; }
    }

    public uint n_outdated {
        get { return tools.size; }
    }

    public MiseTool? lookup (string name) {
        foreach (var tool in tools) {
            if (tool.name == name) {
                return tool;
            }
        }
        return null;
    }

    /* Reads `mise outdated --json`. A tool without a current version is in the config but not installed. */
    public static Gee.ArrayList<MiseTool> parse_outdated (string json) throws Error {
        var result = new Gee.ArrayList<MiseTool> ();

        var parser = new Json.Parser ();
        parser.load_from_data (json);
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
            throw new IOError.INVALID_DATA ("mise did not list its tools as a JSON object");
        }

        var object = root.get_object ();
        foreach (unowned var name in object.get_members ()) {
            var node = object.get_member (name);
            // "skill:" entries are not tools
            if (name.has_prefix ("skill:") || node.get_node_type () != Json.NodeType.OBJECT) {
                continue;
            }

            var tool = node.get_object ();
            var current = tool.get_string_member_with_default ("current", "");
            var latest = tool.get_string_member_with_default ("latest", "");
            if (current != "" && latest != "") {
                result.add (new MiseTool (name, current, latest));
            }
        }

        result.sort ((a, b) => strcmp (a.name, b.name));
        return result;
    }

    /* Asks mise what is outdated. Without mise, or when it fails, the list is empty. */
    public async void check () {
        // What an upgrade under way is replacing would still be listed
        if (upgrading > 0) {
            return;
        }

        var found = new Gee.ArrayList<MiseTool> ();
        if (Environment.find_program_in_path ("mise") != null) {
            var cancellable = new Cancellable ();
            var timeout_id = Timeout.add_seconds (CHECK_TIMEOUT_SECONDS, () => {
                cancellable.cancel ();
                return Source.CONTINUE;
            });

            try {
                found = parse_outdated (yield run ({ "mise", "outdated", "--global", "--json" }, cancellable));
            } catch (Error e) {
                warning ("Could not check for mise tool updates: %s", e.message);
            }

            Source.remove (timeout_id);
        }

        if (upgrading == 0) {
            tools = found;
            changed ();
        }
    }

    /* Upgrades one tool within the version range the config asks for */
    public async void upgrade (string name, Cancellable? cancellable = null) throws Error {
        upgrading++;
        try {
            yield run ({ "mise", "upgrade", "--global", "--yes", name }, cancellable);
        } finally {
            upgrading--;
        }

        var tool = lookup (name);
        if (tool != null) {
            tools.remove (tool);
            changed ();
        }
    }

    /* Returns what the command printed. Cancelling ends it and everything it started. */
    private async string run (string[] argv, Cancellable? cancellable) throws Error {
        if (cancellable != null) {
            cancellable.set_error_if_cancelled ();
        }

        var launcher = new SubprocessLauncher (STDOUT_PIPE | STDERR_PIPE);
        // A project's config where Software happened to start must not count
        launcher.set_cwd (Environment.get_home_dir ());
        launcher.setenv ("NO_COLOR", "1", true);
        // Its own process group, so that downloads and builds can be stopped with it
        launcher.set_child_setup (() => Posix.setpgid (0, 0));

        var process = launcher.spawnv (argv);
        var pid = int.parse (process.get_identifier () ?? "0");

        ulong cancel_handler = 0;
        if (cancellable != null) {
            cancel_handler = cancellable.cancelled.connect (() => {
                if (pid > 0 && process.get_identifier () != null) {
                    Posix.kill (-pid, Posix.Signal.TERM);
                }
            });
        }

        string? output = null;
        string? errors = null;
        try {
            yield process.communicate_utf8_async (null, null, out output, out errors);
        } finally {
            if (cancel_handler > 0) {
                cancellable.disconnect (cancel_handler);
            }
        }

        if (!process.get_successful ()) {
            if (cancellable != null) {
                cancellable.set_error_if_cancelled ();
            }
            throw new IOError.FAILED ("%s", last_lines (errors ?? "", 6));
        }

        return output ?? "";
    }

    private static string last_lines (string text, int count) {
        var lines = text.strip ().split ("\n");
        return string.joinv ("\n", lines[int.max (0, lines.length - count):lines.length]);
    }

    private static GLib.Once<MiseBackend> instance;
    public static unowned MiseBackend get_default () {
        return instance.once (() => { return new MiseBackend (); });
    }
}

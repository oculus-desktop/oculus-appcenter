/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/**
 * The software sources (Flatpak remotes) that Software knows about.
 * The Oculus remote is preinstalled by the image; the others are shipped as
 * definitions under DEFINITIONS_DIR and are only added when the user asks.
 */
public class AppCenterCore.SoftwareSources : Object {
    public const string DEFINITIONS_DIR = "/usr/share/oculus/remotes";
    public const string FILTERS_DIR = "/usr/share/oculus/filters";

    public enum Source {
        OCULUS,
        FEDORA,
        FLATHUB_FILTERED,
        FLATHUB;

        public unowned string remote_name () {
            switch (this) {
                case OCULUS:
                    return "oculus";
                case FEDORA:
                    return "fedora";
                default:
                    return "flathub";
            }
        }

        public string title () {
            switch (this) {
                case OCULUS:
                    return _("Oculus apps");
                case FEDORA:
                    return _("Fedora Flatpaks");
                case FLATHUB_FILTERED:
                    return _("Flathub (filtered)");
                default:
                    return _("Flathub (all apps)");
            }
        }

        public string description () {
            switch (this) {
                case OCULUS:
                    return _("Apps curated for Oculus Desktop");
                case FEDORA:
                    return _("Apps built and reviewed by Fedora");
                case FLATHUB_FILTERED:
                    return _("Flathub apps, minus ones Oculus excludes");
                default:
                    return _("Includes apps that aren't reviewed by Oculus");
            }
        }

        // Fedora and the filtered Flathub hide the apps the image ships as RPMs (and anything else in the filter)
        public bool uses_filter () {
            return this == FEDORA || this == FLATHUB_FILTERED;
        }

        // Higher wins when the same app is in several remotes: Oculus (Flatpak's default of 1) first, then Fedora, then Flathub
        public int priority () {
            switch (this) {
                case OCULUS:
                    return 1;
                case FEDORA:
                    return 0;
                default:
                    return -1;
            }
        }
    }

    private static Flatpak.Remote? find_remote (Flatpak.Installation installation, string name) {
        try {
            var remotes = installation.list_remotes ();
            for (int i = 0; i < remotes.length; i++) {
                if (remotes[i].get_name () == name) {
                    return remotes[i];
                }
            }
        } catch (Error e) {
            warning ("Couldn't list remotes: %s", e.message);
        }

        return null;
    }

    /**
     * Whether the source is currently enabled in the system installation.
     */
    public static bool is_enabled (Source source) {
        unowned var installation = FlatpakBackend.system_installation;
        if (installation == null) {
            return false;
        }

        var remote = find_remote (installation, source.remote_name ());
        if (remote == null || remote.get_disabled ()) {
            return false;
        }

        switch (source) {
            case Source.FLATHUB_FILTERED:
                return remote.get_filter () != null && remote.get_filter () != "";
            case Source.FLATHUB:
                return remote.get_filter () == null || remote.get_filter () == "";
            default:
                return true;
        }
    }

    /**
     * Whether the source's remote can be added at all (a definition is shipped or it already exists).
     */
    public static bool is_available (Source source) {
        unowned var installation = FlatpakBackend.system_installation;
        if (installation == null) {
            return false;
        }

        if (find_remote (installation, source.remote_name ()) != null) {
            return true;
        }

        return FileUtils.test (definition_path (source), FileTest.EXISTS);
    }

    private static string definition_path (Source source) {
        return Path.build_filename (DEFINITIONS_DIR, source.remote_name () + ".flatpakrepo");
    }

    // Generated when the image is built from the AppStream ids of the apps it ships as RPMs
    private static string filter_path () {
        return Path.build_filename (FILTERS_DIR, "in-image-apps.filter");
    }

    /**
     * Turns a source on or off, asking for authorization through Flatpak's system helper.
     * Flathub (filtered) and Flathub (all apps) are the same remote, so turning one on switches the other off.
     */
    public static async void set_enabled (Source source, bool enabled) throws Error {
        unowned var installation = FlatpakBackend.system_installation;
        if (installation == null) {
            throw new IOError.NOT_SUPPORTED (_("The system software installation isn't available"));
        }

        SourceFunc callback = set_enabled.callback;
        Error? thread_error = null;

        new Thread<void> ("software-sources", () => {
            try {
                apply (installation, source, enabled);
            } catch (Error e) {
                thread_error = e;
            }

            Idle.add ((owned) callback);
        });

        yield;

        if (thread_error != null) {
            throw thread_error;
        }
    }

    private static void apply (Flatpak.Installation installation, Source source, bool enabled) throws Error {
        var name = source.remote_name ();
        var remote = find_remote (installation, name);

        if (!enabled) {
            if (remote == null) {
                return;
            }

            if (source == Source.OCULUS) {
                // The Oculus remote is part of the image, so it is disabled, not removed
                remote.set_disabled (true);
                installation.modify_remote (remote, null);
            } else {
                installation.remove_remote (name, null);
            }

            return;
        }

        if (remote == null) {
            uint8[] contents;
            FileUtils.get_data (definition_path (source), out contents);
            remote = new Flatpak.Remote.from_file (name, new Bytes (contents));
            apply_filter (remote, source);
            remote.set_prio (source.priority ());
            installation.add_remote (remote, true, null);
            return;
        }

        remote.set_disabled (false);
        apply_filter (remote, source);
        remote.set_prio (source.priority ());
        installation.modify_remote (remote, null);
    }

    private static void apply_filter (Flatpak.Remote remote, Source source) {
        if (source.uses_filter () && FileUtils.test (filter_path (), FileTest.EXISTS)) {
            remote.set_filter (filter_path ());
        } else if (source != Source.OCULUS) {
            remote.set_filter ("");
        }
    }
}

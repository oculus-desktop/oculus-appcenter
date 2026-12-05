/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/**
 * The system apps Software doesn't offer to uninstall (the default browser), one app ID per line in
 * LIST_PATH. Lines starting with # are comments.
 */
public class AppCenterCore.ProtectedApps : Object {
    public const string LIST_PATH = "/usr/share/oculus/protected-apps.list";

    private static ProtectedApps? instance = null;

    public Gee.HashSet<string> ids { get; private set; default = new Gee.HashSet<string> (); }

    public static unowned ProtectedApps get_default () {
        if (instance == null) {
            instance = new ProtectedApps ();
        }

        return instance;
    }

    private ProtectedApps () {
        string contents;
        try {
            FileUtils.get_contents (LIST_PATH, out contents);
        } catch (Error e) {
            // No list means nothing is protected
            return;
        }

        foreach (unowned var line in contents.split ("\n")) {
            var id = line.strip ();
            if (id != "" && !id.has_prefix ("#")) {
                ids.add (id);
            }
        }
    }
}

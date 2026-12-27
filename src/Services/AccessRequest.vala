/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* What InstallWithAccess does: the same install and approval as the app's own button, answering with how it ended */
public class AppCenter.AccessRequest : Object {
    public const string READY = "ready";
    public const string CANCELLED = "cancelled";
    public const string WAITING = "waiting-for-parent";

    private signal void finished ();

    private string result = "";
    private Error? failure = null;

    private static HashTable<string, AccessRequest>? running = null;
    private static GenericSet<AppCenterCore.Package>? installing = null;

    /* Whether a failure to install `package` is answered by a request, so must not be asked about twice */
    public static bool handles (AppCenterCore.Package package) {
        return installing != null && installing.contains (package);
    }

    /* A second request for an app shares the first one's answer, instead of asking again beside it */
    public static async string run (string app_id, string parent_window) throws Error {
        if (running == null) {
            running = new HashTable<string, AccessRequest> (str_hash, str_equal);
            installing = new GenericSet<AppCenterCore.Package> (direct_hash, direct_equal);
        }

        var request = running[app_id];
        if (request != null) {
            var id = request.finished.connect (() => Idle.add (run.callback));
            yield;
            request.disconnect (id);
        } else {
            request = new AccessRequest ();
            running[app_id] = request;
            try {
                request.result = yield request.perform (app_id, parent_window);
            } catch (Error e) {
                DBusError.strip_remote_error (e);
                request.failure = e;
            }
            running.remove (app_id);
            request.finished ();
        }

        if (request.failure != null) {
            throw request.failure.copy ();
        }

        return request.result;
    }

    private async string perform (string app_id, string parent_window) throws Error {
        var package = yield find (app_id);
        yield when_idle (package);

        var family = AppCenterCore.Family.get_default ();
        yield family.load ();

        if (!package.installed) {
            if (family.supervised) {
                return yield ask_parent (package, parent_window);
            }

            var answer = yield install (package, parent_window);
            if (answer != READY) {
                return answer;
            }
        }

        return yield allow (package, parent_window);
    }

    private async AppCenterCore.Package find (string app_id) throws Error {
        unowned var backend = AppCenterCore.FlatpakBackend.get_default ();
        var package = backend.get_package_for_component_id (app_id);
        if (package == null) {
            // The list may be older than the app, or not downloaded yet
            try {
                yield backend.refresh_cache (null);
                backend.reload_installed_packages ();
            } catch (Error e) {
                warning ("Unable to refresh the app list: %s", e.message);
            }
            package = backend.get_package_for_component_id (app_id);
        }

        if (package == null) {
            throw new IOError.NOT_FOUND ("Failed to find package for '%s' component ID".printf (app_id));
        }

        return package;
    }

    /* Something else may be installing, updating or removing it */
    private async void when_idle (AppCenterCore.Package package) {
        while (package.working) {
            Timeout.add (100, when_idle.callback);
            yield;
        }
    }

    private async string ask_parent (AppCenterCore.Package package, string parent_window) throws Error {
        var family = AppCenterCore.Family.get_default ();
        unowned var bundle = package.component.get_bundle (AppStream.BundleKind.FLATPAK);
        if (bundle == null) {
            throw new IOError.FAILED ("%s is not an app that can be asked for".printf (package.name));
        }

        if (family.state_of (bundle.get_id ()) == "waiting") {
            return WAITING;
        }

        if (family.bypasses_website_filter (package.component)
            && !(yield ActionStack.confirm_filter_bypass (package, null, parent_window))) {
            return CANCELLED;
        }

        yield family.ask (bundle.get_id (), package.component.get_origin ());
        return WAITING;
    }

    /* READY once it is installed */
    private async string install (AppCenterCore.Package package, string parent_window) throws Error {
        installing.add (package);
        try {
            try {
                yield package.install ();
            } catch (Error e) {
                if (e is IOError.CANCELLED) {
                    return CANCELLED;
                }

                // Held back until what it asks for is allowed, or else it failed
                switch (yield ApproveAccessDialog.request (package, null, parent_window)) {
                    case ApproveAccessDialog.Answer.ALLOWED:
                        yield package.install ();
                        break;
                    case ApproveAccessDialog.Answer.DECLINED:
                        return CANCELLED;
                    case ApproveAccessDialog.Answer.ASKED_PARENT:
                        return WAITING;
                    default:
                        throw e;
                }
            }
        } finally {
            installing.remove (package);
        }

        if (!package.installed) {
            throw new IOError.FAILED ("%s was not installed".printf (package.name));
        }

        return READY;
    }

    /* An installed app: what this account has not allowed yet, then what it had turned off */
    private async string allow (AppCenterCore.Package package, string parent_window) throws Error {
        switch (yield ApproveAccessDialog.request (package, null, parent_window)) {
            case ApproveAccessDialog.Answer.DECLINED:
                return CANCELLED;
            case ApproveAccessDialog.Answer.ASKED_PARENT:
                return WAITING;
            case ApproveAccessDialog.Answer.ALLOWED:
                // What asked for more was an update that Flatpak was holding back
                if (package.update_available) {
                    yield package.update ();
                }
                break;
            default:
                break;
        }

        foreach (var feature in yield AppCenterCore.AppAccess.features (package)) {
            if (feature.allowed) {
                continue;
            }

            if (feature.blocked) {
                throw new IOError.PERMISSION_DENIED ("An administrator or parent turned this off");
            }

            try {
                yield AppCenterCore.AppAccess.set_feature (feature, true);
            } catch (Error e) {
                if (AppCenterCore.AppAccess.was_dismissed (e)) {
                    return CANCELLED;
                }

                throw e;
            }
        }

        return READY;
    }
}

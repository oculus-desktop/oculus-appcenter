/*
 * Copyright 2019–2021 elementary, Inc. (https://elementary.io)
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
 * Authored by: David Hewitt <davidmhewitt@gmail.com>
 */

public class AppCenterCore.FlatpakPackage : Package {
    public weak Flatpak.Installation installation { public get; construct; }

    public FlatpakPackage (string uid, Flatpak.Installation installation, AppStream.Component component) {
        Object (
            backend: FlatpakBackend.get_default (),
            uid: uid,
            installation: installation,
            component: component
        );
    }

    public int remote_priority {
        get {
            try {
                return installation.get_remote_by_name (component.get_origin (), null).get_prio ();
            } catch (Error e) {
                return 1;
            }
        }
    }

    public string remote_title {
        owned get {
            unowned string origin = component.get_origin ();
            var description = origin;

            try {
                var remote = installation.get_remote_by_name (origin, null);
                // A remote added by hand may have no title
                description = remote.get_title () ?? origin;
            } catch (Error e) {
                warning ("Unable to fetch remote: %s", description);
            }

            if (installation == FlatpakBackend.system_installation) {
                return _("%s (system-wide)").printf (description);
            }

            return description;
        }
    }
}

public class AppCenterCore.FlatpakBackend : Object, Backend {
    public signal void on_metadata_remote_preprocessed (string remote_name);
    public signal void package_list_changed ();
    /* The list of updates and their sizes are complete */
    public signal void updates_checked ();

    // Based on https://github.com/flatpak/flatpak/blob/417e3949c0ecc314e69311e3ee8248320d3e3d52/common/flatpak-run-private.h
    private const string FLATPAK_METADATA_GROUP_APPLICATION = "Application";
    private const string FLATPAK_METADATA_KEY_RUNTIME = "runtime";

    // AppStream data has to be 1 hour old before it's refreshed
    public const uint MAX_APPSTREAM_AGE = 3600;

    private AsyncQueue<Job> jobs = new AsyncQueue<Job> ();
    private Thread<bool> worker_thread;

    private Gee.HashMap<string, Package> package_list;
    private AppStream.Pool user_appstream_pool;
    private AppStream.Pool system_appstream_pool;

    // This is OK as we're only using a single thread
    // This would have to be done differently if there were multiple workers in the pool
    private bool thread_should_run = true;

    public Job.Type job_type { get; protected set; }
    public bool working { public get; protected set; }

    private ComponentStore components;

    private ListModel _packages;

    private Gtk.SortListModel _sorted_packages;
    public ListModel packages { get { return _sorted_packages; } }

    private ListModel installed_packages;

    private Gtk.FilterListModel _updated_packages;
    public ListModel updated_packages { get { return _updated_packages; } }

    // Right now only for runtime updates
    private GLib.ListStore additional_updates;

    private Gtk.FilterListModel _updatable_packages;
    public ListModel updatable_packages { get { return _updatable_packages; } }

    public ListModel working_packages { get; private set; }

    public uint n_unpaid_updatable_packages {
        get {
            uint n = 0;
            for (uint i = 0; i < updatable_packages.get_n_items (); i++) {
                var package = (Package) updatable_packages.get_item (i);
                if (package.should_pay) {
                    n++;
                }
            }
            return n;
        }
    }
    public uint64 updates_size {
        get {
            var total = new DownloadPlan ();
            for (uint i = 0; i < updatable_packages.get_n_items (); i++) {
                var package = (Package) updatable_packages.get_item (i);
                total.merge (package.change_information.plan);
            }
            return total.total_size;
        }
    }

    private Package runtime_updates;

    private string user_metadata_path;
    private string system_metadata_path;

    public static Flatpak.Installation? user_installation { get; private set; }
    public static Flatpak.Installation? system_installation { get; private set; }

    private static GLib.FileMonitor user_installation_changed_monitor;
    private static GLib.FileMonitor system_installation_changed_monitor;

    // What is installed and configured, to tell our own changes from someone else's
    private string installed_snapshot = "";

    private uint remove_inhibit_timeout = 0;
    private uint inhibit_token = 0;

    private bool worker_func () {
        while (thread_should_run) {
            var job = jobs.pop ();
            job_type = job.operation;
            working = true;
            set_actions_enabled (working);

            if (remove_inhibit_timeout != 0) {
                Source.remove (remove_inhibit_timeout);
                remove_inhibit_timeout = 0;
            }

            unowned var app = (Gtk.Application) GLib.Application.get_default ();

            if (inhibit_token == 0 && job.operation.should_inhibit ()) {
                /* If you came here trying to debug the critical `assertion 'GTK_IS_NATIVE (self)' failed`:
                   This was a bug in GTK and has been fixed so this should go away in OS 9
                   https://gitlab.gnome.org/GNOME/gtk/-/merge_requests/8638 */
                inhibit_token = app.inhibit (
                    app.get_active_window (),
                    Gtk.ApplicationInhibitFlags.IDLE | Gtk.ApplicationInhibitFlags.SUSPEND,
                    job.operation.to_string ()
                );
            }

            switch (job.operation) {
                case Job.Type.REFRESH_CACHE:
                    refresh_cache_internal (job);
                    break;
                case Job.Type.INSTALL_PACKAGE:
                    install_package_internal (job);
                    break;
                case Job.Type.UPDATE_PACKAGE:
                    update_package_internal (job);
                    break;
                case Job.Type.REMOVE_PACKAGE:
                    remove_package_internal (job);
                    break;
                case Job.Type.GET_DOWNLOAD_SIZE:
                    get_download_plan_by_id_internal (job);
                    break;
                case Job.Type.GET_UPDATES:
                    get_updates_internal (job);
                    break;
                case Job.Type.REPAIR:
                    repair_internal (job);
                    break;
                default:
                    assert_not_reached ();
            }

            // Wait for 5 seconds of inactivity before uninhibiting as we may be
            // rapidly switching between working states on different backends etc...
            if (remove_inhibit_timeout == 0) {
                remove_inhibit_timeout = Timeout.add_seconds (5, () => {
                    if (inhibit_token != 0) {
                        app.uninhibit (inhibit_token);
                        inhibit_token = 0;
                    }

                    remove_inhibit_timeout = 0;

                    return false;
                });
            }

            if (job.operation.should_inhibit ()) {
                // Set here rather than from the main loop, which may see the file change first
                installed_snapshot = take_snapshot ();
            }

            working = false;
            set_actions_enabled (working);
        }

        return true;
    }

    construct {
        components = new ComponentStore ();

        // Our listmodel structure including the updates:
        //                                     addtional updates => flatten the two models => filter updatable packages => sort updating packages to the top
        //                                                         /\
        //                                                         ||
        // all packages => sort by name => filter installed packages => filter updated packages

        var runtime_icon = new AppStream.Icon ();
        runtime_icon.set_name ("application-vnd.flatpak");
        runtime_icon.set_kind (AppStream.IconKind.STOCK);

        var runtime_updates_component = new AppStream.Component ();
        runtime_updates_component.id = AppCenterCore.Package.RUNTIME_UPDATES_ID;
        runtime_updates_component.name = _("Runtime Updates");
        runtime_updates_component.summary = _("Updates to app runtimes");
        runtime_updates_component.add_icon (runtime_icon);

        runtime_updates = new AppCenterCore.Package (this, "runtime-updates", runtime_updates_component);

        additional_updates = new GLib.ListStore (typeof (Package));
        additional_updates.append (runtime_updates);

        _packages = new Gtk.FlattenListModel (components.components);
        _packages.items_changed.connect (() => package_list_changed ());

        var sorter = new Gtk.StringSorter (new Gtk.PropertyExpression (typeof (Package), null, "name"));
        _sorted_packages = new Gtk.SortListModel (_packages, sorter);

        var installed_expression = new Gtk.PropertyExpression (typeof (Package), null, "installed");
        var installed_filter = new Gtk.BoolFilter (installed_expression);
        installed_packages = new Gtk.FilterListModel (_sorted_packages, installed_filter);

        var update_available_expression = new Gtk.PropertyExpression (typeof (Package), null, "update-available");
        var updating_expression = new Gtk.PropertyExpression (typeof (Package), null, "is-updating");

        var updated_filter = new Gtk.BoolFilter (update_available_expression) {
            invert = true
        };
        var not_updating_filter = new Gtk.BoolFilter (updating_expression) {
            invert = true
        };

        var updated_every_filter = new Gtk.EveryFilter ();
        updated_every_filter.append (updated_filter);
        updated_every_filter.append (not_updating_filter);

        _updated_packages = new Gtk.FilterListModel (installed_packages, updated_every_filter);

        var updates_models = new GLib.ListStore (typeof (ListModel));
        updates_models.append (additional_updates);
        updates_models.append (installed_packages);

        var flatten_model = new Gtk.FlattenListModel (updates_models);

        var updatable_filter = new Gtk.BoolFilter (update_available_expression);

        _updatable_packages = new Gtk.FilterListModel (flatten_model, updatable_filter);
        _updatable_packages.items_changed.connect (() => {
            notify_property ("n-unpaid-updatable-packages");
            notify_property ("updates-size");
        });

        var working_expression = new Gtk.PropertyExpression (typeof (Package), null, "working");
        var working_filter = new Gtk.BoolFilter (working_expression);

        working_packages = new Gtk.FilterListModel (_sorted_packages, working_filter);

        worker_thread = new Thread<bool> ("flatpak-worker", worker_func);
        user_appstream_pool = new AppStream.Pool ();
        user_appstream_pool.set_flags (NONE);

        system_appstream_pool = new AppStream.Pool ();
        system_appstream_pool.set_flags (NONE);

        package_list = new Gee.HashMap<string, Package> (null, null);

        // Monitor the FlatpakInstallation for changes (e.g. adding/removing remotes)
        if (user_installation != null) {
            try {
                user_installation_changed_monitor = user_installation.create_monitor ();
            } catch (Error e) {
                warning ("Couldn't user create Installation File Monitor : %s", e.message);
            }

            user_installation_changed_monitor.changed.connect (on_installation_changed);
        } else {
            warning ("Couldn't create user Installation File Monitor due to no installation");
        }

        if (system_installation != null) {
            try {
                system_installation_changed_monitor = system_installation.create_monitor ();
            } catch (Error e) {
                warning ("Couldn't create system Installation File Monitor : %s", e.message);
            }

            system_installation_changed_monitor.changed.connect (on_installation_changed);
        } else {
            warning ("Couldn't create system Installation File Monitor due to no installation");
        }

        user_metadata_path = Path.build_filename (
            Environment.get_user_cache_dir (),
            "com.oculusdesktop.software",
            "flatpak-metadata",
            "user"
        );

        system_metadata_path = Path.build_filename (
            Environment.get_user_cache_dir (),
            "com.oculusdesktop.software",
            "flatpak-metadata",
            "system"
        );

        GLib.GenericArray<weak Flatpak.Remote> remotes = null;
        var user_file = File.new_for_path (user_metadata_path);
        if (user_installation != null && !user_file.query_exists ()) {
            try {
                user_installation.drop_caches ();
                remotes = user_installation.list_remotes ();
                preprocess_metadata (false, remotes, null);
            } catch (Error e) {
                critical ("Error getting user flatpak remotes: %s", e.message);
            }
        }

        var system_file = File.new_for_path (system_metadata_path);
        if (system_installation != null && !system_file.query_exists ()) {
            try {
                system_installation.drop_caches ();
                remotes = system_installation.list_remotes ();
                preprocess_metadata (true, remotes, null);
            } catch (Error e) {
                warning ("Error getting system flatpak remotes: %s", e.message);
            }
        }
    }

    // Flatpak also touches the file for our own jobs, often after they ended: only react to a real difference
    private void on_installation_changed () {
        if (working || take_snapshot () == installed_snapshot) {
            return;
        }

        debug ("Flatpak installation changed outside Software.");
        trigger_update_check.begin ();
    }

    public void init () {
        reload_appstream_pool ();
        reload_installed_packages ();
        get_updates.begin (null);
    }

    public Package get_runtime_updates () {
        return runtime_updates;
    }

    public Package? get_package_by_uid (string uid) {
        if (uid == runtime_updates.uid) {
            return runtime_updates;
        }

        return package_list[uid];
    }

    public void notify_package_changed (Package package) {
        ListModel model;
        if (package.is_runtime_updates) {
            model = additional_updates;
        } else {
            model = _packages;
        }

        for (uint i = 0; i < model.get_n_items (); i++) {
            var obj = model.get_item (i);
            if (obj == package) {
                model.items_changed (i, 1, 1);
                return;
            }
        }

        warning ("Package %s not found in the package list", package.name);
    }

    private void set_actions_enabled (bool working) {
        // Make sure we run on the main thread
        Idle.add_once (() => {
            var app = Application.get_default ();
            ((SimpleAction) app.lookup_action ("refresh")).set_enabled (!working && !Utils.is_running_in_guest_session ());
            ((SimpleAction) app.lookup_action ("repair")).set_enabled (!working);
        });
    }

    private async void trigger_update_check () {
        try {
            yield refresh_cache (null);
        } catch (Error e) {
            warning ("Unable to refresh cache after external change: %s", e.message);
        }

        reload_installed_packages ();
        yield get_updates (null);
    }

    static construct {
        try {
            user_installation = new Flatpak.Installation.user ();
        } catch (Error e) {
            critical ("Unable to get flatpak user installation : %s", e.message);
        }

        try {
            system_installation = new Flatpak.Installation.system ();
        } catch (Error e) {
            warning ("Unable to get flatpak system installation : %s", e.message);
        }
    }

    ~FlatpakBackend () {
        thread_should_run = false;
        worker_thread.join ();
    }

    private async Job launch_job (Job.Type type, JobArgs? args = null) {
        var job = new Job (type);
        job.args = args;

        SourceFunc callback = launch_job.callback;
        job.results_ready.connect (() => {
            Idle.add ((owned) callback);
        });

        jobs.push (job);
        yield;
        return job;
    }

    private void reload_installed_packages () {
        var keys = get_installed_keys (user_installation);
        keys.add_all (get_installed_keys (system_installation));

        foreach (var entry in package_list.entries) {
            if (entry.key in keys) {
                entry.value.mark_installed ();
            } else if (entry.value.installed && !entry.value.is_runtime_updates) {
                entry.value.clear_installed ();
            }
        }

        installed_snapshot = take_snapshot ();
    }

    // Everything a change to an installation can affect here: installed commits and the remotes
    private static string take_snapshot () {
        var lines = new Gee.TreeSet<string> ();
        foreach (unowned var installation in new Flatpak.Installation?[] { user_installation, system_installation }) {
            if (installation == null) {
                continue;
            }

            var system = installation == system_installation;
            try {
                installation.drop_caches ();
                installation.list_installed_refs ().foreach ((installed_ref) => {
                    lines.add ("%s %s %s".printf (
                        system.to_string (), installed_ref.format_ref (), installed_ref.get_commit ()
                    ));
                });
                installation.list_remotes ().foreach ((remote) => {
                    lines.add ("%s %s %s %s".printf (
                        system.to_string (), remote.get_name (), remote.get_url () ?? "",
                        remote.get_disabled ().to_string ()
                    ));
                });
            } catch (Error e) {
                warning ("Unable to read a flatpak installation: %s", e.message);
            }
        }

        var snapshot = new StringBuilder ();
        foreach (var line in lines) {
            snapshot.append (line);
            snapshot.append_c ('\n');
        }
        return snapshot.str;
    }

    public Gee.Collection<Package> get_featured_packages_by_release_date () {
        var apps = new Gee.TreeSet<AppCenterCore.Package> (compare_packages_by_release_date);

        foreach (var package in package_list.values) {
            if (package.is_explicit) {
                continue;
            }

            if (package.kind == ADDON) {
                continue;
            }

            if (package.is_hidden) {
                continue;
            }

            // Skip local packages that don't have Flatpak bundes
            if (package.is_local) {
                continue;
            }

            unowned var bundle = package.component.get_bundle (FLATPAK);
            if (bundle?.get_id ()?.has_suffix ("daily")) {
                continue;
            }

            apps.add (package);
        }

        return apps;
    }

    private int compare_packages_by_release_date (AppCenterCore.Package a, AppCenterCore.Package b) {
        // Sort packages from user remotes higher
        if (((FlatpakPackage)a).installation != ((FlatpakPackage)b).installation) {
            return ((FlatpakPackage)a).installation == user_installation ? -1 : 1;
        }

        // Then sort by release timestamp
        uint64 a_timestamp = 0;
        uint64 b_timestamp = 0;

        var a_newest_release = a.get_newest_release ();
        if (a_newest_release != null) {
            a_timestamp = a_newest_release.get_timestamp ();
        }

        var b_newest_release = b.get_newest_release ();
        if (b_newest_release != null) {
            b_timestamp = b_newest_release.get_timestamp ();
        }

        var a_datetime = new DateTime.from_unix_utc ((int64) a_timestamp);
        var b_datetime = new DateTime.from_unix_utc ((int64) b_timestamp);

        return b_datetime.compare (a_datetime);
    }

    public Gee.Collection<Package> get_applications_for_category (AppStream.Category category) {
        unowned GLib.GenericArray<AppStream.Component> components = category.get_components ();
        // Clear out any cached components that could be from other backends
        if (components.length != 0) {
            components.remove_range (0, components.length);
        }

        var category_array = new GLib.GenericArray<AppStream.Category> ();
        category_array.add (category);
        AppStream.utils_sort_components_into_categories (user_appstream_pool.get_components ().as_array (), category_array, false);
        AppStream.utils_sort_components_into_categories (system_appstream_pool.get_components ().as_array (), category_array, false);
        components = category.get_components ();

        var apps = new Gee.HashMap<string, Package> ();
        components.foreach ((comp) => {
            var packages = get_packages_for_component_id (comp.get_id ());

            foreach (var package in packages) {
                if (package.is_hidden) {
                    continue;
                }

                var package_component_id = package.normalized_component_id;
                if (apps.has_key (package_component_id)) {
                    if (package.origin_score > apps[package_component_id].origin_score) {
                        apps[package_component_id] = package;
                    }
                } else {
                    apps[package_component_id] = package;
                }
            }
        });

        return apps.values;
    }

    public SearchEngine get_search_engine () {
        return new SearchEngine (package_list.values.to_array (), user_appstream_pool);
    }

    public Gee.Collection<Package> search_applications (string query, AppStream.Category? category) {
        var results = new Gee.TreeSet<AppCenterCore.Package> ();
        var comps = user_appstream_pool.search (query);
        if (category == null) {
            comps.as_array ().foreach ((comp) => {
                var packages = get_packages_for_component_id (comp.get_id ());
                results.add_all (packages);
            });
        } else {
            var cat_packages = get_applications_for_category (category);
            comps.as_array ().foreach ((comp) => {
                var packages = get_packages_for_component_id (comp.get_id ());
                foreach (var package in packages) {
                    if (package in cat_packages) {
                        results.add (package);
                    }
                }
            });
        }

        comps = system_appstream_pool.search (query);
        if (category == null) {
            comps.as_array ().foreach ((comp) => {
                var packages = get_packages_for_component_id (comp.get_id ());
                results.add_all (packages);
            });
        } else {
            var cat_packages = get_applications_for_category (category);
            comps.as_array ().foreach ((comp) => {
                var packages = get_packages_for_component_id (comp.get_id ());
                foreach (var package in packages) {
                    if (package in cat_packages) {
                        results.add (package);
                    }
                }
            });
        }

        var apps = new Gee.HashMap<string, Package> ();
        foreach (var result in results) {
            if (result.is_hidden) {
                continue;
            }

            var result_component_id = result.normalized_component_id;
            if (apps.has_key (result_component_id)) {
                if (result.origin_score > apps[result_component_id].origin_score) {
                    apps[result_component_id] = result;
                }
            } else {
                apps[result_component_id] = result;
            }
        }

        return apps.values;
    }

    public Package? get_package_for_component_id (string id) {
        var suffixed_id = id + ".desktop";
        Package? best = null;
        foreach (var package in package_list.values) {
            if (package.component.id != id && package.component.id != suffixed_id) {
                continue;
            }

            // The same app can come from several sources: prefer the installed one, then Oculus Apps
            if (best == null || package.origin_score > best.origin_score) {
                best = package;
            }
        }

        return best;
    }

    public Gee.Collection<Package> get_packages_for_component_id (string id) {
        return components.get_packages_for_component_id (id);
    }

    public Package? get_package_for_desktop_id (string desktop_id) {
        foreach (var package in package_list.values) {
            if (package.component.id == desktop_id ||
                package.component.id + ".desktop" == desktop_id
            ) {
                return package;
            }
        }

        return null;
    }

    public Gee.Collection<Package> get_packages_by_author (string author, int max) {
        var packages = new Gee.ArrayList<AppCenterCore.Package> ();
        var package_ids = new Gee.ArrayList<string> ();

        foreach (var package in package_list.values) {
            if (packages.size > max) {
                break;
            }

            if (package.component.id in package_ids) {
                continue;
            }

            if (package.component.get_developer ().get_name () == author) {
                package_ids.add (package.component.id);

                AppCenterCore.Package? user_package = null;
                foreach (var origin_package in package.origin_packages) {
                    if (((FlatpakPackage) origin_package).installation == user_installation) {
                        user_package = origin_package;
                        break;
                    }
                }

                if (user_package != null) {
                    packages.add (user_package);
                } else {
                    packages.add (package);
                }
            }
        }

        return packages;
    }

    public Gee.Collection<Package> get_packages_by_author_id (string author_id, int max) {
        var packages = new Gee.ArrayList<AppCenterCore.Package> ();
        var package_ids = new Gee.ArrayList<string> ();

        foreach (var package in package_list.values) {
            if (packages.size > max) {
                break;
            }

            if (package.component.id in package_ids) {
                continue;
            }

            if (package.component.get_developer ().get_id () == author_id) {
                package_ids.add (package.component.id);

                AppCenterCore.Package? user_package = null;
                foreach (var origin_package in package.origin_packages) {
                    if (((FlatpakPackage) origin_package).installation == user_installation) {
                        user_package = origin_package;
                        break;
                    }
                }

                if (user_package != null) {
                    packages.add (user_package);
                } else {
                    packages.add (package);
                }
            }
        }

        return packages;
    }

    public ListModel get_addons (Package package) {
        // We resolve addons ourselves because having the pool do it for every app
        // more than doubles the load time (from 6 to 13 seconds on my machine). It is
        // also not needed since we only need addons for the info view and can do it just in time.
        // Also get_extends is usually only a single item whereas get_addons
        // can be quite a few so we get O(n) instead of O(n * m) for matching the components
        // to their package.
        return new Gtk.FilterListModel (_packages, new AddonFilter ((FlatpakPackage) package)) {
            incremental = true,
        };
    }

    public async DownloadPlan get_download_plan (
        Package package, Cancellable? cancellable, bool is_update = false
    ) throws GLib.Error {
        var bundle = package.component.get_bundle (AppStream.BundleKind.FLATPAK);
        if (bundle == null) {
            return new DownloadPlan ();
        }

        unowned var fp_package = package as FlatpakPackage;
        if (fp_package == null) {
            return new DownloadPlan ();
        }

        bool system = fp_package.installation == system_installation;

        var id = generate_package_list_key (system, package.component.get_origin (), bundle.get_id ());
        return yield get_download_plan_by_id (id, cancellable, is_update, package);
    }

    private void get_download_plan_by_id_internal (Job job) {
        unowned var args = (GetDownloadSizeByIdArgs)job.args;
        unowned var id = args.id;
        unowned var is_update = args.is_update;
        unowned var package = args.package;
        unowned var cancellable = args.cancellable;

        bool system;
        string origin, bundle_id;
        var split_success = get_package_list_key_parts (id, out system, out origin, out bundle_id);
        if (!split_success) {
            job.result = Value (typeof (Object));
            job.result.take_object (new DownloadPlan ());
            job.results_ready ();
            return;
        }

        unowned Flatpak.Installation? installation = null;
        if (system) {
            installation = system_installation;
        } else {
            installation = user_installation;
        }

        if (installation == null) {
            job.result = Value (typeof (Object));
            job.result.take_object (new DownloadPlan ());
            job.results_ready ();
            return;
        }

        Flatpak.Ref flatpak_ref;
        try {
            flatpak_ref = Flatpak.Ref.parse (bundle_id);
        } catch (Error e) {
            job.error = e;
            job.results_ready ();
            return;
        }

        var plan = new DownloadPlan ();

        var added_remotes = new Gee.ArrayList<string> ();

        try {
            var transaction = new Flatpak.Transaction.for_installation (installation, cancellable);
            transaction.add_default_dependency_sources ();
            if (is_update) {
                transaction.add_update (bundle_id, null, null);
            } else {
                transaction.add_install (origin, bundle_id, null);
            }

            follow_renames (transaction);

            transaction.add_new_remote.connect ((reason, from_id, remote_name, url) => {
                if (reason == Flatpak.TransactionRemoteReason.RUNTIME_DEPS) {
                    added_remotes.add (url);
                    return true;
                }

                return false;
            });

            transaction.ready.connect (() => {
                var operations = transaction.get_operations ();
                operations.foreach ((entry) => {

                    Flatpak.Ref entry_ref;
                    try {
                        entry_ref = Flatpak.Ref.parse (entry.get_ref ());
                    } catch (Error e) {
                        return;
                    }

                    try {
                        if (package != null) {
                            var remote_name = entry.get_remote ();
                            var kind = entry_ref.kind;
                            var name = entry_ref.name;
                            var arch = entry_ref.arch;
                            var branch = entry_ref.branch;
                            var remote_ref = installation.fetch_remote_ref_sync (remote_name, kind, name, arch, branch, cancellable);
                            var remote_metadata = installation.fetch_remote_metadata_sync (remote_name, remote_ref, cancellable);

                            if (remote_metadata != null) {
                                var metadata = new KeyFile ();
                                metadata.load_from_bytes (remote_metadata, KeyFileFlags.NONE);
                                set_permissionflags_from_metadata (metadata, package);
                            }

                            if (remote_ref.get_eol () != null || remote_ref.get_eol_rebase () != null) {
                                package.runtime_status = RuntimeStatus.END_OF_LIFE;
                            } else {
                                var os_version_id = Environment.get_os_info (GLib.OsInfoKey.VERSION_ID) ?? "";
                                if (kind == Flatpak.RefKind.APP && Build.RUNTIME_NAME.length > 0 && os_version_id.length > 0) {
                                    var expected_runtime = "%s/%s/%s".printf (Build.RUNTIME_NAME, flatpak_ref.get_arch (), os_version_id);
                                    update_runtime_status (package, entry.get_metadata (), expected_runtime, os_version_id);
                                }
                            }
                        }
                    } catch (Error e) {
                        warning ("Could not query runtime status: %s", e.message);
                    }

                    if (entry.get_operation_type () != Flatpak.TransactionOperationType.UNINSTALL) {
                        plan.add (
                            DownloadPlan.key_for (system, entry.get_ref ()),
                            entry.get_download_size (),
                            !DownloadPlan.is_own_ref (entry.get_ref (), bundle_id)
                        );
                    }
                });

                // Do not allow the install to start, this is a dry run
                return false;
            });

            transaction.run (cancellable);

            // Cleanup any remotes we had to add while testing the transaction
            installation.list_remotes ().foreach ((remote) => {
                if (remote.get_url () in added_remotes) {
                    try {
                        installation.remove_remote (remote.get_name ());
                    } catch (Error e) {
                        warning ("Error while removing dry run remote: %s", e.message);
                    }
                }
            });
        } catch (Error e) {
            if (!(e is Flatpak.Error.ABORTED)) {
                job.error = e;
                job.results_ready ();
                return;
            }
        }

        job.result = Value (typeof (Object));
        job.result.take_object (plan);
        job.results_ready ();
    }

    public async DownloadPlan get_download_plan_by_id (string id, Cancellable? cancellable, bool is_update = false, Package? package = null) throws GLib.Error {
        var job_args = new GetDownloadSizeByIdArgs ();
        job_args.id = id;
        job_args.is_update = is_update;
        job_args.package = package;
        job_args.cancellable = cancellable;

        var job = yield launch_job (Job.Type.GET_DOWNLOAD_SIZE, job_args);
        if (job.error != null) {
            throw job.error;
        }

        return (DownloadPlan) job.result.get_object ();
    }

    private struct FilesystemsAccess {
        public string key;
        public Package.PermissionsFlags permission;
    }

    // Based on: https://github.com/GNOME/gnome-software/blob/fdb8568693d9d62f0480e558775f70cd83f6cf4f/plugins/flatpak/gs-flatpak.c#L238
    public static void set_permissionflags_from_metadata (KeyFile keyfile, Package package) {
        try {
            if (keyfile.has_group ("Context")) {
                if (keyfile.has_key ("Context", "sockets")) {
                    var sockets_context = keyfile.get_string_list ("Context", "sockets");
                    if (sockets_context != null) {
                        if ("system-bus" in sockets_context) {
                            package.permissions_flags |= Package.PermissionsFlags.SYSTEM_BUS;
                        }
                        if ("session-bus" in sockets_context) {
                            package.permissions_flags |= Package.PermissionsFlags.SESSION_BUS;
                        }
                        if (!("fallback-x11" in sockets_context) && "x11" in sockets_context) {
                            package.permissions_flags |= Package.PermissionsFlags.X11;
                        }
                    }
                }

                if (keyfile.has_key ("Context", "devices")) {
                    var devices_context = keyfile.get_string_list ("Context", "devices");
                    if (devices_context != null && "all" in devices_context) {
                        package.permissions_flags |= Package.PermissionsFlags.DEVICES;
                    }
                }

                if (keyfile.has_key ("Context", "hidraw")) {
                    var hidraw_context = keyfile.get_string_list ("Context", "hidraw");
                    if (hidraw_context != null && "vr" in hidraw_context) {
                        package.permissions_flags |= Package.PermissionsFlags.VR_DEVICES;
                    }
                }

                if (keyfile.has_key ("Context", "shared")) {
                    var shared_context = keyfile.get_string_list ("Context", "shared");
                    if (shared_context != null && "network" in shared_context) {
                        package.permissions_flags |= Package.PermissionsFlags.NETWORK;
                    }
                }

                if (keyfile.has_key ("Context", "filesystems")) {
                    var filesystems_context = keyfile.get_string_list ("Context", "filesystems");
                    if (filesystems_context != null) {
                        FilesystemsAccess filesystems_access[] = {
                            /* Reference: https://docs.flatpak.org/en/latest/flatpak-command-reference.html#idm45858571325264 */
                            { "home", Package.PermissionsFlags.HOME_FULL },
                            { "home:rw", Package.PermissionsFlags.HOME_FULL },
                            { "home:ro", Package.PermissionsFlags.HOME_READ },
                            { "~", Package.PermissionsFlags.HOME_FULL },
                            { "~:rw", Package.PermissionsFlags.HOME_FULL },
                            { "~:ro", Package.PermissionsFlags.HOME_READ },
                            { "~/.config/autostart", Package.PermissionsFlags.AUTOSTART },
                            { "host", Package.PermissionsFlags.FILESYSTEM_FULL },
                            { "host:rw", Package.PermissionsFlags.FILESYSTEM_FULL },
                            { "host:ro", Package.PermissionsFlags.FILESYSTEM_READ },
                            { "xdg-config/autostart:create", Package.PermissionsFlags.AUTOSTART },
                            { "xdg-download", Package.PermissionsFlags.DOWNLOADS_FULL },
                            { "xdg-download:rw", Package.PermissionsFlags.DOWNLOADS_FULL },
                            { "xdg-download:ro", Package.PermissionsFlags.DOWNLOADS_READ },
                            { "xdg-data/flatpak/overrides:create", Package.PermissionsFlags.ESCAPE_SANDBOX }
                        };

                        var filesystems_hits = 0;
                        for (int i = 0; i < filesystems_access.length; i++) {
                            if (filesystems_access[i].key in filesystems_context) {
                                package.permissions_flags |= filesystems_access[i].permission;
                                filesystems_hits++;
                            }
                        }

                        if (filesystems_context.length > filesystems_hits) {
                            package.permissions_flags |= Package.PermissionsFlags.FILESYSTEM_OTHER;
                        }

                        if ((package.permissions_flags & Package.PermissionsFlags.HOME_FULL) != 0) {
                            package.permissions_flags = package.permissions_flags & ~Package.PermissionsFlags.HOME_READ;
                        }

                        if ((package.permissions_flags & Package.PermissionsFlags.FILESYSTEM_FULL) != 0) {
                            package.permissions_flags = package.permissions_flags & ~Package.PermissionsFlags.FILESYSTEM_READ;
                        }

                        if ((package.permissions_flags & Package.PermissionsFlags.DOWNLOADS_FULL) != 0) {
                            package.permissions_flags = package.permissions_flags & ~Package.PermissionsFlags.DOWNLOADS_READ;
                        }
                    }
                }
            }

            if (keyfile.has_group ("Session Bus Policy")) {
                if (keyfile.has_key ("Session Bus Policy", "ca.desrt.dconf")) {
                    var dconf_policy = keyfile.get_string ("Session Bus Policy", "ca.desrt.dconf");
                    if (dconf_policy != null && dconf_policy == "talk") {
                        package.permissions_flags |= Package.PermissionsFlags.SETTINGS;
                    }
                }

                if (keyfile.has_key ("Session Bus Policy", "org.freedesktop.Flatpak")) {
                    var flatpak_policy = keyfile.get_string ("Session Bus Policy", "org.freedesktop.Flatpak");
                    if (flatpak_policy != null && flatpak_policy == "talk") {
                        package.permissions_flags |= Package.PermissionsFlags.ESCAPE_SANDBOX;
                    }
                } else if (keyfile.has_key ("Session Bus Policy", "org.freedesktop.impl.portal.PermissionStore")) {
                    var portal_policy = keyfile.get_string ("Session Bus Policy", "org.freedesktop.impl.portal.PermissionStore");
                    if (portal_policy != null && portal_policy == "talk") {
                        package.permissions_flags |= Package.PermissionsFlags.ESCAPE_SANDBOX;
                    }
                }

                if (keyfile.has_key ("Session Bus Policy", "org.freedesktop.Notifications")) {
                    var notifications_policy = keyfile.get_string ("Session Bus Policy", "org.freedesktop.Notifications");
                    if (notifications_policy != null && notifications_policy == "talk") {
                        package.permissions_flags |= Package.PermissionsFlags.NOTIFICATIONS;
                    }
                }
            }

            if (keyfile.has_group ("System Bus Policy")) {
                if (keyfile.has_key ("System Bus Policy", "org.freedesktop.GeoClue2")) {
                    var geoclue_policy = keyfile.get_string ("System Bus Policy", "org.freedesktop.GeoClue2");
                    if (geoclue_policy != null && geoclue_policy == "talk") {
                        package.permissions_flags |= Package.PermissionsFlags.LOCATION;
                    }
                }
            }
        } catch (Error e) {
            critical ("Error getting Flatpak permissions: %s", e.message);
        }

        // We didn't find anything, so call it NONE
        if (package.permissions_flags == Package.PermissionsFlags.UNKNOWN) {
            package.permissions_flags = Package.PermissionsFlags.NONE;
        }
    }

    private void refresh_cache_internal (Job job) {
        unowned var args = (RefreshCacheArgs)job.args;
        unowned var cancellable = args.cancellable;

        if (user_installation == null && system_installation == null) {
            critical ("Error refreshing flatpak cache due to no installation");
            return;
        }

        GLib.GenericArray<weak Flatpak.Remote> remotes = null;

        if (user_installation != null) {
            try {
                user_installation.drop_caches ();
                remotes = user_installation.list_remotes ();
                preprocess_metadata (false, remotes, cancellable);
            } catch (Error e) {
                critical ("Error getting user flatpak remotes: %s", e.message);
            }
        }

        if (system_installation != null) {
            try {
                system_installation.drop_caches ();
                remotes = system_installation.list_remotes ();
                preprocess_metadata (true, remotes, cancellable);
            } catch (Error e) {
                warning ("Error getting system flatpak remotes: %s", e.message);
            }
        }

        reload_appstream_pool ();

        job.result = Value (typeof (bool));
        job.result.set_boolean (true);
        job.results_ready ();
    }

    private void preprocess_metadata (bool system, GLib.GenericArray<weak Flatpak.Remote> remotes, Cancellable? cancellable) {
        unowned Flatpak.Installation installation;

        unowned string dest_path;
        if (system) {
            dest_path = system_metadata_path;
            installation = system_installation;
        } else {
            dest_path = user_metadata_path;
            installation = user_installation;
        }

        if (installation == null) {
            return;
        }

        var dest_folder = File.new_for_path (dest_path);
        if (!dest_folder.query_exists ()) {
            try {
                dest_folder.make_directory_with_parents ();
            } catch (Error e) {
                critical ("Error while creating flatpak metadata dir: %s", e.message);
                return;
            }
        }

        delete_folder_contents (dest_folder);

        for (int i = 0; i < remotes.length; i++) {
            unowned Flatpak.Remote remote = remotes[i];

            bool cache_refresh_needed = false;

            unowned string origin_name = remote.get_name ();
            debug ("Found remote: %s", origin_name);

            if (remote.get_disabled ()) {
                debug ("%s is disabled, skipping.", origin_name);
                continue;
            }

            var timestamp_file = remote.get_appstream_timestamp (null);
            if (!timestamp_file.query_exists ()) {
                cache_refresh_needed = true;
            } else {
                var age = Utils.get_file_age (timestamp_file);
                debug ("Appstream age: %u", age);
                if (age > MAX_APPSTREAM_AGE) {
                    cache_refresh_needed = true;
                }
            }

            if (cache_refresh_needed) {
                debug ("Updating remote");
                bool success = false;
                try {
                    success = installation.update_remote_sync (remote.get_name ());
                } catch (Error e) {
                    warning ("Unable to update remote: %s", e.message);
                }
                debug ("Remote updated: %s", success.to_string ());

                debug ("Updating appstream data");
                success = false;
                try {
                    success = installation.update_appstream_sync (remote.get_name (), null, null, cancellable);
                } catch (Error e) {
                    warning ("Unable to update appstream: %s", e.message);
                }

                debug ("Appstream updated: %s", success.to_string ());
            }

            var appstream_dir = remote.get_appstream_dir (null);
            var metadata_file = appstream_dir.get_child ("appstream.xml.gz");
            if (metadata_file.query_exists ()) {
                perform_xml_fixups (origin_name, metadata_file, dest_path);

                var local_icons_path = dest_folder.get_child ("icons");
                if (!local_icons_path.query_exists ()) {
                    try {
                        local_icons_path.make_directory ();
                    } catch (Error e) {
                        warning ("Error creating flatpak icons structure, icons may not display: %s", e.message);
                        continue;
                    }
                }

                var remote_icons_folder = appstream_dir.get_child ("icons");
                if (!remote_icons_folder.query_exists ()) {
                    continue;
                }

                if (remote_icons_folder.get_child (origin_name).query_exists ()) {
                    local_icons_path = local_icons_path.get_child (origin_name);
                    try {
                        local_icons_path.make_symbolic_link (remote_icons_folder.get_child (origin_name).get_path ());
                    } catch (Error e) {
                        warning ("Error creating flatpak icons structure, icons may not display: %s", e.message);
                        continue;
                    }
                } else {
                    local_icons_path = local_icons_path.get_child (origin_name);
                    try {
                        local_icons_path.make_symbolic_link (remote_icons_folder.get_path ());
                    } catch (Error e) {
                        warning ("Error creating flatpak icons structure, icons may not display: %s", e.message);
                        continue;
                    }
                }
            } else {
                continue;
            }

            // Make sure we emit the signal on the main thread since UI is connected to this
            var name = remote.get_name ();
            Idle.add (() => {
                on_metadata_remote_preprocessed (name);
                return Source.REMOVE;
            });
        }
    }

    // Installable refs their remote marks as renamed ("end-of-life rebase"), as package list keys
    private static Gee.HashSet<string> get_renamed_keys (Flatpak.Installation? installation) {
        var keys = new Gee.HashSet<string> ();
        if (installation == null) {
            return keys;
        }

        try {
            installation.list_remotes ().foreach ((remote) => {
                if (remote.get_disabled ()) {
                    return;
                }

                try {
                    var refs = installation.list_remote_refs_sync_full (remote.get_name (), Flatpak.QueryFlags.ONLY_CACHED);
                    refs.foreach ((remote_ref) => {
                        if (remote_ref.get_eol_rebase () != null) {
                            keys.add (generate_package_list_key (
                                installation == system_installation, remote.get_name (), remote_ref.format_ref ()
                            ));
                        }
                    });
                } catch (Error e) {
                    debug ("No cached refs for remote %s: %s", remote.get_name (), e.message);
                }
            });
        } catch (Error e) {
            warning ("Unable to list flatpak remotes: %s", e.message);
        }

        return keys;
    }

    private static Gee.HashSet<string> get_installed_keys (Flatpak.Installation? installation) {
        var keys = new Gee.HashSet<string> ();
        if (installation == null) {
            return keys;
        }

        try {
            installation.list_installed_refs ().foreach ((installed_ref) => {
                keys.add (generate_package_list_key (
                    installation == system_installation, installed_ref.origin, installed_ref.format_ref ()
                ));
            });
        } catch (Error e) {
            warning ("Unable to list installed flatpaks: %s", e.message);
        }

        return keys;
    }

    // A renamed app is only listed while it is still installed; otherwise it would sit next to its replacement
    private static Gee.HashSet<string> get_superseded_keys (Flatpak.Installation? installation) {
        var keys = get_renamed_keys (installation);
        keys.remove_all (get_installed_keys (installation));
        return keys;
    }

    // Not in the flatpak vapi. Removes old_ref only once rebased_to_ref is installed
    [CCode (cname = "flatpak_transaction_add_rebase_and_uninstall", cheader_filename = "flatpak.h")]
    private static extern bool add_rebase_and_uninstall (
        Flatpak.Transaction transaction,
        string remote,
        string rebased_to_ref,
        string old_ref,
        [CCode (array_length = false, array_null_terminated = true)] string[]? subpaths,
        [CCode (array_length = false, array_null_terminated = true)] string[] previous_ids
    ) throws GLib.Error;

    // Ends the end-of-life message of renames whose saved data the new app can't use (flatpak-remote's gen-index.py)
    private const string KEEP_DATA_MARK = "(saved data is not carried over)";

    // Accept a rename during a transaction: install the replacement, move the app's data if marked so, remove the old app
    private static void follow_renames (Flatpak.Transaction transaction) {
        transaction.end_of_lifed_with_rebase.connect ((sender, remote, @ref, reason, rebased_to_ref, previous_ids) => {
            if (!@ref.has_prefix ("app/")) {
                return false;
            }

            // Flatpak moves the data of the "previous IDs" to the new app
            var keep_data = reason != null && reason.has_suffix (KEEP_DATA_MARK);
            var no_ids = new string[0];

            try {
                add_rebase_and_uninstall (sender, remote, rebased_to_ref, @ref, null, keep_data ? no_ids : previous_ids);
            } catch (Error e) {
                warning ("Unable to move %s to %s: %s", @ref, rebased_to_ref, e.message);
                return false;
            }

            return true;
        });
    }

    // What an app installs on the computer may need more than this one has: then it is only listed while installed
    private static bool runs_here (AppStream.Component comp, Compatibility.Host host) {
        var facts = comp.get_custom_value (AppAccess.APPSTREAM_KEY);
        return facts == null || Compatibility.runs_here (facts, host);
    }

    private void reload_appstream_pool () {
        var new_package_list = new Gee.HashMap<string, Package> ();
        var host = Compatibility.Host.current ();

        user_appstream_pool.reset_extra_data_locations ();
        user_appstream_pool.add_extra_data_location (user_metadata_path, AppStream.FormatStyle.CATALOG);

        try {
            debug ("Loading flatpak user pool");
            user_appstream_pool.load ();
        } catch (Error e) {
            warning ("Errors found in flatpak appdata, some components may be incomplete/missing: %s", e.message);
        } finally {
            var superseded = get_superseded_keys (user_installation);
            var installed = get_installed_keys (user_installation);
            user_appstream_pool.get_components ().as_array ().foreach ((comp) => {
                if (!validate (comp)) {
                    return;
                }

                var bundle = comp.get_bundle (AppStream.BundleKind.FLATPAK);
                if (bundle != null) {
                    var key = generate_package_list_key (false, comp.get_origin (), bundle.get_id ());
                    if (key in superseded || !(key in installed) && !runs_here (comp, host)) {
                        return;
                    }

                    var package = package_list[key];
                    if (package != null) {
                        package.replace_component (comp);
                    } else {
                        package = new FlatpakPackage (key, user_installation, comp);
                    }

                    new_package_list[key] = package;
                }
            });
        }

        system_appstream_pool.reset_extra_data_locations ();
        system_appstream_pool.add_extra_data_location (system_metadata_path, AppStream.FormatStyle.CATALOG);

        try {
            debug ("Loading flatpak system pool");
            system_appstream_pool.load ();
        } catch (Error e) {
            warning ("Errors found in flatpak appdata, some components may be incomplete/missing: %s", e.message);
        } finally {
            var superseded = get_superseded_keys (system_installation);
            var installed = get_installed_keys (system_installation);
            system_appstream_pool.get_components ().as_array ().foreach ((comp) => {
                if (!validate (comp)) {
                    return;
                }

                var bundle = comp.get_bundle (AppStream.BundleKind.FLATPAK);
                if (bundle != null) {
                    var key = generate_package_list_key (true, comp.get_origin (), bundle.get_id ());
                    if (key in superseded || !(key in installed) && !runs_here (comp, host)) {
                        return;
                    }

                    var package = package_list[key];
                    if (package != null) {
                        package.replace_component (comp);
                    } else {
                        package = new FlatpakPackage (key, system_installation, comp);
                    }

                    new_package_list[key] = package;
                }
            });
        }

        var removed = new Gee.HashSet<Package> ();
        removed.add_all (package_list.values);
        removed.remove_all (new_package_list.values);

        var added = new Gee.HashSet<Package> ();
        added.add_all (new_package_list.values);
        added.remove_all (package_list.values);

        package_list = new_package_list;

        if (Thread.self<bool> () != worker_thread) {
            // We are in the main thread so update immediately
            components.update (removed, added);
        } else {
            // We are in the worker thread and changing the package liststore
            // will trigger signals that update the UI so wrap in Idle to update on the main thread
            Idle.add (() => {
                components.update (removed, added);
                return Source.REMOVE;
            });
        }
    }

    private bool validate (AppStream.Component component) {
        if (component.get_kind () == CONSOLE_APP) {
            return false;
        }

        if (component.get_kind () == RUNTIME) {
            return false;
        }

        // Apps that Oculus ships natively in the image must not show up as duplicate Flatpaks
        if (is_shipped_natively (component)) {
            return false;
        }

        return true;
    }

    private static bool is_shipped_natively (AppStream.Component component) {
        var id = Utils.normalize_component_id (component.get_id ());
        foreach (unowned string dir in new string[] { "/usr/share/metainfo", "/usr/share/appdata" }) {
            foreach (unowned string suffix in new string[] { ".metainfo.xml", ".appdata.xml" }) {
                if (FileUtils.test (Path.build_filename (dir, id + suffix), FileTest.EXISTS)) {
                    return true;
                }
            }
        }

        return false;
    }

    private static string generate_package_list_key (bool system, string origin, string bundle_id) {
        unowned string installation = system ? "system" : "user";
        return "%s/%s/%s".printf (installation, origin, bundle_id);
    }

    private static bool get_package_list_key_parts (string key, out bool? system, out string? origin, out string? bundle_id) {
        system = null;
        origin = null;
        bundle_id = null;

        string[] parts = key.split ("/", 3);
        if (parts.length != 3) {
            return false;
        }

        system = parts[0] == "system";
        origin = parts[1];
        bundle_id = parts[2];

        return true;
    }

    private bool get_runtime_parts (string runtime, out string? id, out string? arch, out string ?branch) {
        id = null;
        arch = null;
        branch = null;

        string[] parts = runtime.split ("/", 3);
        if (parts.length != 3) {
            return false;
        }

        id = parts[0];
        arch = parts[1];
        branch = parts[2];

        return true;
    }

    private void update_runtime_status (Package package, KeyFile metadata, string expected_runtime, string os_version_id) throws Error {
        var runtime = metadata.get_string (FLATPAK_METADATA_GROUP_APPLICATION, FLATPAK_METADATA_KEY_RUNTIME);
        string expected_runtime_id, expected_runtime_arch, expected_runtime_branch;
        string runtime_id = "", runtime_arch, runtime_branch = "";
        if (get_runtime_parts (expected_runtime, out expected_runtime_id, out expected_runtime_arch, out expected_runtime_branch) &&
            get_runtime_parts (runtime, out runtime_id, out runtime_arch, out runtime_branch)) {
            if (expected_runtime_id == runtime_id && expected_runtime != runtime) {
                // daily, next, ...
                if (int.parse (runtime_branch) == 0) {
                    package.runtime_status = RuntimeStatus.UNSTABLE;
                } else if (double.parse (os_version_id) > double.parse (runtime_branch)) {
                    if (int.parse (os_version_id) > int.parse (runtime_branch)) {
                        // major os upgrade (7 > 6)
                        package.runtime_status = RuntimeStatus.MAJOR_OUTDATED;
                    } else {
                        // minor os upgrade (6.1 > 6.0)
                        package.runtime_status = RuntimeStatus.MINOR_OUTDATED;
                    }
                }
            }
        }
    }

    private void delete_folder_contents (File folder, Cancellable? cancellable = null) {
        FileEnumerator enumerator;
        try {
            enumerator = folder.enumerate_children (
                GLib.FileAttribute.STANDARD_NAME + "," + GLib.FileAttribute.STANDARD_TYPE,
                FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
                cancellable
            );
        } catch (Error e) {
            warning ("Unable to create enumerator to cleanup flatpak metadata: %s", e.message);
            return;
        }

        FileInfo? info = null;
        try {
            while (!cancellable.is_cancelled () && (info = enumerator.next_file (cancellable)) != null) {
                if (info.get_file_type () != FileType.DIRECTORY) {
                    var child = folder.resolve_relative_path (info.get_name ());
                    debug ("Deleting %s", child.get_path ());
                    child.delete ();
                } else {
                    var child = folder.resolve_relative_path (info.get_name ());
                    delete_folder_contents (child, cancellable);
                    child.delete ();
                }
            }
        } catch (Error e) {
            warning ("Error while cleaning up flatpak metadat directory: %s", e.message);
        }
    }

    private static void perform_xml_fixups (string origin_name, File src_file, string dest_path) {
        var path = src_file.get_path ();
        // XML_PARSE_UNZIP
        Xml.Doc* doc = Xml.Parser.read_file (path, null, 1 << 24);
        if (doc == null) {
            warning ("Appstream XML file %s not found or permissions missing", path);
            return;
        }

        Xml.Node* root = doc->get_root_element ();
        if (root == null) {
            delete doc;
            warning ("The xml file '%s' is empty", path);
            return;
        }

        if (root->name != "components") {
            delete doc;
            warning ("The root node of %s isn't 'components', valid appstream file?", path);
            return;
        }

        Xml.Attr* origin_attr = root->has_prop ("origin");
        if (origin_attr == null) {
            delete doc;
            warning ("The root node of %s doesn't have an origin attribute, valid appstream file?", path);
            return;
        }

        root->set_prop ("origin", origin_name);

        // FIXME: This is a workaround for https://github.com/ximion/appstream/issues/339
        // Remap the <metadata> tag that contains the custom x-appcenter-xxx values to
        // <custom> as expected by the AppStream parser
        Xml.XPath.Context cntx = new Xml.XPath.Context (doc);
        Xml.XPath.Object* res = cntx.eval_expression ("/components/component/metadata");

        if (res != null && res->type == Xml.XPath.ObjectType.NODESET && res->nodesetval != null) {
            for (int i = 0; i < res->nodesetval->length (); i++) {
                Xml.Node* node = res->nodesetval->item (i);
                node->set_name ("custom");
            }
        }

        /* The below sorting is a workaround for the fact that libappstream uses app ID + remote as a unique
         * key for an app, and any subsequent duplicates found in the XML are discarded. So if there's a "stable"
         * branch and a "daily" branch for an application from the same remote, and the daily branch happens to come
         * first in the file, libappstream throws away the AppData for the stable version.
         *
         * See https://github.com/elementary/appcenter/issues/1612 for details
         */
        var sorted_components = new Gee.ArrayList<Xml.Node*> ();
        // Iterate through all components in the appstream XML
        for (Xml.Node* component = root->children; component != null; component = component->next) {
            if (component->name != "component") {
                continue;
            }

            // Find their bundle tag
            for (Xml.Node* iter = component->children; iter != null; iter = iter->next) {
                if (iter->name == "bundle") {
                    string bundle_id = iter->get_content ();
                    // If it's not an app, we don't care about sorting it
                    if (!bundle_id.has_prefix ("app/")) {
                        break;
                    }

                    // If it's a stable branch of an app, put it on top of the array
                    if (bundle_id.has_suffix ("/stable")) {
                        sorted_components.insert (0, component);
                    // Otherwise add it to the end
                    } else {
                        sorted_components.add (component);
                    }

                    break;
                }
            }
        }

        // Unlink all of the components we sorted, so we can re-attach them in their new positions
        // Can't do this during the loop above as it breaks the iterator
        foreach (var component in sorted_components) {
            component->unlink ();
        }

        // Re-attach them in the new order
        foreach (var component in sorted_components) {
            root->add_child (component);
        }

        doc->set_compress_mode (7);
        doc->save_file (Path.build_filename (dest_path, origin_name + ".xml.gz"));

        delete res;
        delete doc;
    }

    public async bool refresh_cache (Cancellable? cancellable) throws GLib.Error {
        var job_args = new RefreshCacheArgs ();
        job_args.cancellable = cancellable;

        var job = yield launch_job (Job.Type.REFRESH_CACHE, job_args);
        if (job.error != null) {
            throw job.error;
        }

        return job.result.get_boolean ();
    }

    private void install_package_internal (Job job) {
        unowned var args = (InstallPackageArgs)job.args;
        unowned var package = args.package;
        unowned var fp_package = package as FlatpakPackage;
        unowned var change_info = args.change_info;
        unowned var cancellable = change_info.cancellable;

        var bundle = package.component.get_bundle (AppStream.BundleKind.FLATPAK);
        if (bundle == null) {
            warning ("Failed to install package: component %s has no flatpak bundle", package.component.get_name ());
            job.error = new IOError.FAILED (_("Component has no flatpak bundle"));
            job.results_ready ();
            return;
        }

        if (fp_package == null || fp_package.installation == null) {
            critical ("Error getting flatpak installation");
            job.error = new IOError.FAILED (_("Error getting flatpak installation"));
            job.results_ready ();
            return;
        }

        Flatpak.Transaction transaction;
        try {
            transaction = new Flatpak.Transaction.for_installation (fp_package.installation, cancellable);
            transaction.add_default_dependency_sources ();
        } catch (Error e) {
            critical ("Error creating transaction for flatpak install: %s", e.message);
            job.error = e;
            job.results_ready ();
            return;
        }

        try {
            transaction.add_install (package.component.get_origin (), bundle.get_id (), null);
        } catch (Error e) {
            critical ("Error setting up transaction for flatpak install: %s", e.message);
            job.error = e;
            job.results_ready ();
            return;
        }

        transaction.choose_remote_for_ref.connect ((@ref, runtime_ref, remotes) => {
            if (remotes.length > 0) {
                return 0;
            } else {
                return -1;
            }
        });

        watch_progress (transaction, fp_package.installation == system_installation, change_info, _("Installing"));

        transaction.operation_error.connect ((operation, e, detail) => {
            warning ("Flatpak installation failed: %s (detail: %d)", e.message, detail);

            // Only cancel the transaction if this is fatal
            var should_continue = detail == Flatpak.TransactionErrorDetails.NON_FATAL;
            if (!should_continue) {
                job.error = e;
            }

            return should_continue;
        });

        try {
            transaction.run (cancellable);
        } catch (Error e) {
            // Don't overwrite any previous errors as the first is probably most important
            if (job.error == null) {
                job.error = e;
            }
        }

        job.results_ready ();
    }

    public async void install_package (Package package, ChangeInformation change_info) throws GLib.Error {
        var job_args = new InstallPackageArgs ();
        job_args.package = package;
        job_args.change_info = change_info;

        var job = yield launch_job (Job.Type.INSTALL_PACKAGE, job_args);
        if (job.error != null) {
            throw job.error;
        }
    }

    private void remove_package_internal (Job job) {
        unowned var args = (RemovePackageArgs)job.args;
        unowned var package = args.package;
        unowned var fp_package = package as FlatpakPackage;
        unowned var change_info = args.change_info;
        unowned var cancellable = change_info.cancellable;

        unowned var bundle = package.component.get_bundle (AppStream.BundleKind.FLATPAK);
        if (bundle == null) {
            warning ("Failed to remove package: component %s has no flatpak bundle", package.component.get_name ());
            job.error = new IOError.FAILED (_("Component has no flatpak bundle"));
            job.results_ready ();
            return;
        }

        Flatpak.Ref flatpak_ref;
        try {
            flatpak_ref = Flatpak.Ref.parse (bundle.get_id ());
        } catch (Error e) {
            critical ("Error parsing flatpak ref for removal: %s", e.message);
            job.error = e;
            job.results_ready ();
            return;
        }

        if (fp_package == null || fp_package.installation == null) {
            critical ("Error getting flatpak installation for removal");
            job.error = new IOError.FAILED (_("Error getting flatpak installation for removal"));
            job.results_ready ();
            return;
        }

        Flatpak.Transaction transaction;
        try {
            transaction = new Flatpak.Transaction.for_installation (fp_package.installation, cancellable);
            transaction.add_default_dependency_sources ();
        } catch (Error e) {
            critical ("Error creating transaction for flatpak removal: %s", e.message);
            job.error = e;
            job.results_ready ();
            return;
        }

        try {
            transaction.add_uninstall (bundle.get_id ());
        } catch (Error e) {
            critical ("Error setting up transaction for flatpak removal: %s", e.message);
            job.error = e;
            job.results_ready ();
            return;
        }

        transaction.set_no_pull (true);

        watch_progress (transaction, fp_package.installation == system_installation, change_info, _("Uninstalling"));

        transaction.operation_error.connect ((operation, e, detail) => {
            warning ("Flatpak removal failed: %s (detail: %d)", e.message, detail);

            // Only cancel the transaction if this is fatal
            var should_continue = detail == Flatpak.TransactionErrorDetails.NON_FATAL;
            if (!should_continue) {
                job.error = e;
            }

            return should_continue;
        });

        try {
            transaction.run (cancellable);
        } catch (Error e) {
            // Don't overwrite any previous errors as the first is probably most important
            if (job.error == null) {
                job.error = e;
            }
        }

        job.results_ready ();
    }

    public async void remove_package (Package package, ChangeInformation change_info) throws GLib.Error {
        var job_args = new RemovePackageArgs ();
        job_args.package = package;
        job_args.change_info = change_info;

        var job = yield launch_job (Job.Type.REMOVE_PACKAGE, job_args);
        if (job.error != null) {
            throw job.error;
        }
    }

    // Reports each ref of a transaction, which ChangeInformation turns into one fraction
    private static void watch_progress (
        Flatpak.Transaction transaction, bool system, ChangeInformation change_info, string status
    ) {
        transaction.new_operation.connect ((operation, progress) => {
            var key = DownloadPlan.key_for (system, operation.get_ref ());
            var size = operation.get_download_size ();

            progress.set_update_frequency (200);
            progress.changed.connect (() => {
                if (change_info.cancellable.is_cancelled ()) {
                    return;
                }

                // Flatpak's percentage counts objects, so it races ahead and then stands still through a large
                // file. Bytes against the size follow the download; operation_done finishes what they fall short of.
                var bytes = progress.get_bytes_transferred ();
                var fraction = size > 0 ?
                    double.min (bytes / (double) size, 0.99) :
                    progress.get_progress () / 100.0;

                change_info.callback (status, ChangeInformation.Status.RUNNING, key, size, fraction, bytes);
            });
        });

        transaction.operation_done.connect ((operation) => {
            change_info.callback (
                status, ChangeInformation.Status.RUNNING, DownloadPlan.key_for (system, operation.get_ref ()),
                operation.get_download_size (), 1.0, operation.get_download_size ()
            );
        });
    }

    private void update_package_internal (Job job) {
        unowned var args = (UpdatePackageArgs)job.args;
        unowned var package = args.package;
        unowned var change_info = args.change_info;
        unowned var cancellable = change_info.cancellable;

        if (user_installation == null && system_installation == null) {
            critical ("Error getting flatpak installation");
            job.error = new IOError.FAILED (_("Error getting flatpak installation"));
            job.results_ready ();
            return;
        }

        string[] user_updates = {};
        string[] system_updates = {};

        foreach (var updatable in package.change_information.updatable_packages) {
            bool system = false;
            string bundle_id = "";

            var split_success = get_package_list_key_parts (updatable, out system, null, out bundle_id);
            if (!split_success) {
                warning ("Failed to update package: failed to split package key \"%s\"", updatable);
                job.error = new IOError.FAILED (_("Failed to split package key"));
                job.results_ready ();
                return;
            }

            if (system) {
                system_updates += (owned) bundle_id;
            } else {
                user_updates += (owned) bundle_id;
            }
        }

        uint transactions = 0;
        bool run_system = false, run_user = false;
        if (system_updates.length > 0) {
            run_system = true;
            transactions++;
        }

        if (user_updates.length > 0) {
            run_user = true;
            transactions++;
        }

        bool renamed = false;

        if (run_system) {
            try {
                renamed = run_updates_transaction (true, system_updates, change_info, cancellable);
            } catch (Error e) {
                job.error = e;
                job.results_ready ();
                return;
            }
        }

        if (run_user) {
            try {
                renamed = run_updates_transaction (false, user_updates, change_info, cancellable) || renamed;
            } catch (Error e) {
                job.error = e;
                job.results_ready ();
                return;
            }
        }

        // Drop the old app from the catalog and show its replacement as installed
        if (renamed) {
            reload_appstream_pool ();
            Idle.add (() => {
                reload_installed_packages ();
                return Source.REMOVE;
            });
        }

        job.results_ready ();
    }

    // Returns whether an app was moved to a new ID
    private bool run_updates_transaction (bool system, string[] ids, ChangeInformation? change_info, Cancellable? cancellable) throws GLib.Error {
        Flatpak.Transaction transaction;
        try {
            if (system) {
                transaction = new Flatpak.Transaction.for_installation (system_installation, cancellable);
            } else {
                transaction = new Flatpak.Transaction.for_installation (user_installation, cancellable);
                transaction.add_default_dependency_sources ();
            }
        } catch (Error e) {
            critical ("Error creating transaction for flatpak updates: %s", e.message);
            throw e;
        }

        try {
            foreach (unowned string bundle_id in ids) {
                transaction.add_update (bundle_id, null, null);
            }
        } catch (Error e) {
            critical ("Error adding update to flatpak transaction: %s", e.message);
        }

        transaction.choose_remote_for_ref.connect ((@ref, runtime_ref, remotes) => {
            if (remotes.length > 0) {
                return 0;
            } else {
                return -1;
            }
        });

        watch_progress (transaction, system, change_info, _("Updating"));

        transaction.operation_error.connect ((operation, e, detail) => {
            warning ("Flatpak installation failed: %s", e.message);
            return false;
        });

        follow_renames (transaction);
        var renamed = false;
        transaction.operation_done.connect ((operation) => {
            if (operation.get_operation_type () == Flatpak.TransactionOperationType.UNINSTALL) {
                renamed = true;
            }
        });

        transaction.run (cancellable);

        return renamed;
    }

    public async void update_package (Package package, ChangeInformation change_info) throws GLib.Error {
        var job_args = new UpdatePackageArgs ();
        job_args.package = package;
        job_args.change_info = change_info;

        var job = yield launch_job (Job.Type.UPDATE_PACKAGE, job_args);
        if (job.error != null) {
            throw job.error;
        }
    }

    private void get_updates_internal (Job job) {
        var args = (GetUpdatesArgs)job.args;
        var cancellable = args.cancellable;

        var updatable_ids = new Gee.ArrayList<string> ();
        var versions = new Gee.HashMap<string, string> ();
        args.versions = versions;

        if (user_installation == null && system_installation == null) {
            critical ("Unable to get flatpak installation when checking for updates");
            job.result = Value (typeof (Object));
            job.result.take_object ((owned) updatable_ids);
            job.results_ready ();
            return;
        }

        GLib.GenericArray<weak Flatpak.InstalledRef> update_refs;

        if (user_installation != null) {
            try {
                update_refs = user_installation.list_installed_refs_for_update (cancellable);
                for (int i = 0; i < update_refs.length; i++) {
                    unowned Flatpak.InstalledRef updatable_ref = update_refs[i];
                    var key = generate_package_list_key (false, updatable_ref.origin, updatable_ref.format_ref ());
                    updatable_ids.add (key);
                    var version = updatable_ref.get_appdata_version ();
                    if (version != null) {
                        versions[key] = version;
                    }
                }
            } catch (Error e) {
                critical ("Unable to get list of updatable flatpaks: %s", e.message);
                job.result = Value (typeof (Object));
                job.result.take_object ((owned) updatable_ids);
                job.results_ready ();
                return;
            }
        }

        if (system_installation != null) {
            try {
                update_refs = system_installation.list_installed_refs_for_update (cancellable);

                for (int i = 0; i < update_refs.length; i++) {
                    unowned Flatpak.InstalledRef updatable_ref = update_refs[i];
                    var key = generate_package_list_key (true, updatable_ref.origin, updatable_ref.format_ref ());
                    updatable_ids.add (key);
                    var version = updatable_ref.get_appdata_version ();
                    if (version != null) {
                        versions[key] = version;
                    }
                }
            } catch (Error e) {
                critical ("Unable to get list of updatable flatpaks: %s", e.message);
                job.result = Value (typeof (Object));
                job.result.take_object ((owned) updatable_ids);
                job.results_ready ();
                return;
            }
        }

        // A renamed app may have nothing new under its old ID, but it still has to move
        foreach (unowned var installation in new Flatpak.Installation?[] { user_installation, system_installation }) {
            var installed = get_installed_keys (installation);
            foreach (var key in get_renamed_keys (installation)) {
                if (key in installed && !(key in updatable_ids) && key.contains ("/app/")) {
                    updatable_ids.add (key);
                }
            }
        }

        job.result = Value (typeof (Object));
        job.result.take_object ((owned) updatable_ids);
        job.results_ready ();
        return;
    }

    private void fill_runtime_updates () {
        if (!runtime_updates.update_available) {
            return;
        }

        string runtime_desc = "";

        foreach (var update in runtime_updates.change_information.updatable_packages) {
            string bundle_id;
            if (!get_package_list_key_parts (update, null, null, out bundle_id)) {
                continue;
            }

            Flatpak.Ref flatpak_ref;
            try {
                flatpak_ref = Flatpak.Ref.parse (bundle_id);
            } catch (Error e) {
                warning ("Error parsing flatpak bundle ID: %s", e.message);
                continue;
            }

            runtime_desc += Markup.printf_escaped (
                " • %s\n\t%s\n",
                flatpak_ref.get_name (),
                _("Version: %s").printf (flatpak_ref.get_branch ())
            );
        }

        var latest_version = ngettext (
            "%u runtime with updates",
            "%u runtimes with updates",
            runtime_updates.change_information.updatable_packages.size
        ).printf (runtime_updates.change_information.updatable_packages.size);
        runtime_updates.latest_version = latest_version;
        runtime_updates.description = "%s\n%s\n".printf (GLib.Markup.printf_escaped (_("%s:"), latest_version), runtime_desc);
    }

    public async void get_updates (Cancellable? cancellable = null) {
        var job_args = new GetUpdatesArgs ();
        job_args.cancellable = cancellable;

        var job = yield launch_job (Job.Type.GET_UPDATES, job_args);

        var updates = new Gee.HashMap<Package, Gee.ArrayList<string>> ();
        foreach (var update in (Gee.ArrayList<string>)job.result.get_object ()) {
            var package = package_list[update] ?? runtime_updates;
            if (!updates.has_key (package)) {
                updates[package] = new Gee.ArrayList<string> ();
            }
            updates[package].add (update);
        }

        // Only what no longer has an update is cleared, so the list on screen never empties and fills again
        for (int i = (int) updatable_packages.get_n_items () - 1; i >= 0; i--) {
            var package = (Package) updatable_packages.get_item (i);
            if (!updates.has_key (package) && !package.working) {
                package.change_information.clear_update_info ();
                package.update_state ();
            }
        }

        // Publish every row first: working out the sizes takes a while
        foreach (var entry in updates.entries) {
            var package = entry.key;
            if (package.working) {
                continue;
            }

            package.change_information.updatable_packages = entry.value;
            package.change_information.installed_version = job_args.versions[entry.value[0]];
            package.update_state ();
        }

        fill_runtime_updates ();

        foreach (var entry in updates.entries) {
            var package = entry.key;
            var plan = new DownloadPlan ();
            foreach (var update in entry.value) {
                bool system;
                string bundle_id;
                if (!get_package_list_key_parts (update, out system, null, out bundle_id)) {
                    continue;
                }

                try {
                    // The runtime package stands for many refs, so each is asked about by its own ID
                    plan.merge (yield get_download_plan_by_id (
                        update, cancellable, true, package.is_runtime_updates ? null : package
                    ));
                } catch (Error e) {
                    warning ("Error getting download size for package %s: %s", update, e.message);
                }
            }

            if (!package.working) {
                package.change_information.plan = plan;
            }
        }

        notify_property ("updates-size");
        updates_checked ();
    }

    private void repair_internal (Job job) {
        unowned var args = (RepairArgs)job.args;
        unowned var cancellable = args.cancellable;

        bool success = true;

        try {
            int status;

            Process.spawn_command_line_sync ("flatpak --user repair", null, null, out status);

            if (status != 0) {
                success = false;
            }
        } catch (Error e) {
            job.error = e;
            job.results_ready ();
            return;
        }

        if (!success || cancellable.is_cancelled ()) {
            job.result = Value (typeof (bool));
            job.result = success;
            job.results_ready ();
            return;
        }

        try {
            int status;

            Process.spawn_command_line_sync ("pkexec " + Build.REPAIR_HELPER, null, null, out status);

            if (status != 0) {
                success = false;
            }
        } catch (Error e) {
            job.error = e;
            job.results_ready ();
            return;
        }

        job.result = Value (typeof (bool));
        job.result = success;
        job.results_ready ();
    }

    public async bool repair (Cancellable? cancellable = null) throws GLib.Error {
        var job_args = new RepairArgs ();
        job_args.cancellable = cancellable;

        var job = yield launch_job (Job.Type.REPAIR, job_args);
        if (job.error != null) {
            throw job.error;
        }

        return job.result.get_boolean ();
    }

    public Package? add_local_component_file (File file) throws Error {
        var metadata = new AppStream.Metadata ();
        try {
            metadata.parse_file (file, AppStream.FormatKind.XML);
        } catch (Error e) {
            throw e;
        }

        var component = metadata.get_component ();
        if (component == null) {
            return null;
        }

        string name = _("%s (local)").printf (component.get_name ());
        string id = "%s%s".printf (component.get_id (), Package.LOCAL_ID_SUFFIX);

        component.set_name (name, null);
        component.set_id (id);
        component.set_origin (Package.OCULUS_PACKAGE_ORIGIN);

        var component_box = new AppStream.ComponentBox.simple ();
        try {
            component_box.add (component);
        } catch (Error e) {
            throw e;
        }

        user_appstream_pool.add_components (component_box);

        var package = new AppCenterCore.FlatpakPackage (id, user_installation, component);
        package_list[id] = package;

        return package;
    }

    private static GLib.Once<FlatpakBackend> instance;
    public static unowned FlatpakBackend get_default () {
        return instance.once (() => { return new FlatpakBackend (); });
    }
}

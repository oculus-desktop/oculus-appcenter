/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* One row of the updates list. The same object stays from "available" to "done", so its row never moves. */
public class AppCenterCore.UpdateItem : Object {
    public enum State {
        READY,
        WAITING,
        ACTIVE,
        DONE,
        SKIPPED,
        FAILED,
        /* Asks for more access than was allowed */
        HELD
    }

    /* Null for a mise tool */
    public Package? package { get; construct; }
    public string? tool_name { get; construct; }
    /* The row for runtimes and extensions, whose package is the backend's runtime updates */
    public bool is_components { get; construct; }

    public State state { get; set; default = State.READY; }
    public double fraction { get; set; }
    public uint64 downloaded { get; set; }
    public uint64 size { get; set; }
    public string? old_version { get; set; }
    public string? new_version { get; set; }
    public string? error_message { get; set; }

    /* Stops the upgrade of a tool */
    internal Cancellable? cancellable;

    public bool is_tool {
        get {
            return tool_name != null;
        }
    }

    public string name {
        get {
            return is_tool ? tool_name : package.name;
        }
    }

    /* Refs this row downloads */
    internal DownloadPlan plan = new DownloadPlan ();

    public UpdateItem (Package package, bool is_components) {
        Object (package: package, is_components: is_components);
    }

    public UpdateItem.for_tool (string tool_name) {
        Object (tool_name: tool_name, is_components: false);
    }

    public bool finished {
        get {
            return state == DONE || state == SKIPPED || state == FAILED || state == HELD;
        }
    }
}

/* The updates on offer and, while they install, how far along they are. Rows are only added or removed when the set
 * of updates changes, never because one of them made progress. */
public class AppCenterCore.UpdateSession : Object {
    /* mise does not say how much it downloads. For overall progress a tool counts as much as this. */
    private const uint64 TOOL_WEIGHT = 50 * 1000 * 1000;

    public GLib.ListStore items { get; private set; }

    public bool running { get; private set; }
    public double fraction { get; private set; }
    public uint64 downloaded { get; private set; }
    /* Bytes per second and seconds to go, 0 while unknown */
    public double speed { get; private set; }
    public uint seconds_left { get; private set; }
    public UpdateItem? current { get; private set; }
    public uint position { get; private set; }
    public uint total { get; private set; }

    /* Something a summary of the list would show has changed */
    public signal void changed ();

    private Gee.ArrayList<UpdateItem> queue = new Gee.ArrayList<UpdateItem> ();
    private ProgressTracker tracker = new ProgressTracker ();
    private Gee.HashMap<string, uint64?> bytes = new Gee.HashMap<string, uint64?> ();
    /* Stop was asked for; Flatpak takes a moment to let go */
    public bool stopping { get; private set; }

    private uint sample_timeout_id;
    private int64 started;
    private int64 sampled_at;
    private uint64 sampled_bytes;

    private UpdateItem? components;
    private string last_key = "";

    construct {
        items = new GLib.ListStore (typeof (UpdateItem));

        unowned var backend = FlatpakBackend.get_default ();
        backend.updatable_packages.items_changed.connect (() => sync_soon ());
        backend.updates_checked.connect (sync);
        MiseBackend.get_default ().changed.connect (sync);
    }

    private uint sync_id;

    private void sync_soon () {
        if (sync_id == 0) {
            sync_id = Idle.add (() => {
                sync_id = 0;
                sync ();
                return Source.REMOVE;
            });
        }
    }

    public uint count (UpdateItem.State state) {
        uint n = 0;
        for (uint i = 0; i < items.n_items; i++) {
            if (((UpdateItem) items.get_item (i)).state == state) {
                n++;
            }
        }
        return n;
    }

    /* Whether the bytes arriving now are a runtime's, not those of the app being updated */
    public bool fetching_components {
        get {
            return running && components != null && components.plan.lookup (last_key) != null;
        }
    }

    /* What is left to download for the rows that have not finished, each runtime counted once */
    public uint64 pending_size () {
        var plan = new DownloadPlan ();
        for (uint i = 0; i < items.n_items; i++) {
            var item = (UpdateItem) items.get_item (i);
            if (item.state != DONE) {
                plan.merge (item.plan);
            }
        }
        return plan.total_size;
    }

    public bool has_package (Package package) {
        for (uint i = 0; i < items.n_items; i++) {
            if (((UpdateItem) items.get_item (i)).package == package) {
                return true;
            }
        }
        return false;
    }

    private UpdateItem? find (Package package) {
        for (uint i = 0; i < items.n_items; i++) {
            var item = (UpdateItem) items.get_item (i);
            if (item.package == package) {
                return item;
            }
        }
        return null;
    }

    /* Brings the rows in line with the backend. Rows that are there already are kept. */
    public void sync () {
        unowned var backend = FlatpakBackend.get_default ();
        var updatable = new Gee.ArrayList<Package> ();
        var shared = new DownloadPlan ();
        Package? runtimes = null;

        for (uint i = 0; i < backend.updatable_packages.get_n_items (); i++) {
            var package = (Package) backend.updatable_packages.get_item (i);
            var plan = package.change_information.plan;
            if (package.is_runtime_updates) {
                runtimes = package;
                shared.merge (plan);
                continue;
            }

            updatable.add (package);
            foreach (var item in plan.get_items ()) {
                if (item.shared) {
                    shared.add (item.key, item.size, true);
                }
            }
        }

        foreach (var package in updatable) {
            var item = find (package);
            if (item == null) {
                item = new UpdateItem (package, false);
                items.append (item);
                package.notify["state"].connect (on_package_state_changed);
            } else if (item.finished) {
                reset (item);
            }

            // A row that is under way keeps what it started with
            if (item.state == READY) {
                describe (item, package.change_information.plan);
            }
        }

        // New runtimes an app needs are not updates of their own, but they are downloaded all the same
        if (runtimes != null || shared.total_size > 0) {
            if (components == null) {
                components = new UpdateItem (runtimes ?? backend.get_runtime_updates (), true);
                items.insert (0, components);
                components.package.notify["state"].connect (on_package_state_changed);
            } else if (components.finished && !running) {
                reset (components);
            }

            if (components.state == READY) {
                components.plan = shared;
                components.size = shared.total_size;
            }
        }

        unowned var mise = MiseBackend.get_default ();
        foreach (var tool in mise.outdated) {
            var item = find_tool (tool.name);
            if (item == null) {
                item = new UpdateItem.for_tool (tool.name);
                describe_tool (item, tool);
                items.append (item);
            } else {
                if (item.finished) {
                    reset (item);
                }
                if (item.state == READY) {
                    describe_tool (item, tool);
                }
            }
        }

        for (int i = (int) items.n_items - 1; i >= 0; i--) {
            var item = (UpdateItem) items.get_item (i);
            bool wanted;
            if (item.is_tool) {
                wanted = mise.lookup (item.tool_name) != null;
            } else if (item.is_components) {
                wanted = runtimes != null || shared.total_size > 0;
            } else {
                wanted = item.package in updatable;
            }

            // Finished rows stay to show what happened, until the list is cleared
            if (!wanted && item.state == READY && (item.is_tool || !item.package.working)) {
                remove (i);
            }
        }

        changed ();
    }

    private UpdateItem? find_tool (string name) {
        for (uint i = 0; i < items.n_items; i++) {
            var item = (UpdateItem) items.get_item (i);
            if (item.tool_name == name) {
                return item;
            }
        }
        return null;
    }

    private static void describe_tool (UpdateItem item, MiseTool tool) {
        item.old_version = tool.current;
        item.new_version = tool.latest;
    }

    private static string tool_key (UpdateItem item) {
        return "tool/%s".printf (item.tool_name);
    }

    private void reset (UpdateItem item) {
        // A failed or skipped row stays that way until someone asks again; a done one has a newer update
        if (item.state == DONE) {
            item.state = READY;
            item.fraction = 0;
            item.downloaded = 0;
        }
    }

    private void describe (UpdateItem item, DownloadPlan package_plan) {
        var own = new DownloadPlan ();
        foreach (var entry in package_plan.get_items ()) {
            if (!entry.shared) {
                own.add (entry.key, entry.size, false);
            }
        }

        item.plan = own;
        item.size = own.total_size;
        item.old_version = item.package.change_information.installed_version;
        item.new_version = item.package.get_version ();
    }

    private void remove (uint position) {
        var item = (UpdateItem) items.get_item (position);
        if (!item.is_tool) {
            item.package.notify["state"].disconnect (on_package_state_changed);
        }
        if (item == components) {
            components = null;
        }
        items.remove (position);
    }

    /* Forgets what finished, for when the list is looked at anew */
    public void clear_finished () {
        if (running) {
            return;
        }

        for (int i = (int) items.n_items - 1; i >= 0; i--) {
            if (((UpdateItem) items.get_item (i)).finished) {
                remove (i);
            }
        }

        sync ();
    }

    // An update started somewhere else, such as on the app's own page, shows here too
    private void on_package_state_changed (Object object, ParamSpec pspec) {
        var item = find ((Package) object);
        if (item == null || running) {
            return;
        }

        if (item.package.state == Package.State.UPDATING) {
            item.state = ACTIVE;
            item.package.change_information.notify["progress"].connect (mirror_progress);
        } else if (item.state == ACTIVE && !item.package.working) {
            item.package.change_information.notify["progress"].disconnect (mirror_progress);
            item.state = item.package.update_available ? UpdateItem.State.READY : UpdateItem.State.DONE;
        }

        changed ();
    }

    private void mirror_progress (Object object, ParamSpec pspec) {
        for (uint i = 0; i < items.n_items; i++) {
            var item = (UpdateItem) items.get_item (i);
            if (!item.is_tool && item.package.change_information == object) {
                item.fraction = item.package.change_information.progress;
            }
        }
    }

    public async void run_all () {
        for (uint i = 0; i < items.n_items; i++) {
            var item = (UpdateItem) items.get_item (i);
            if (item.state == READY || item.state == FAILED || item.state == SKIPPED) {
                enqueue_item (item);
            }
        }

        yield run ();
    }

    public async void run_one (UpdateItem item) {
        enqueue_item (item);
        yield run ();
    }

    private void enqueue_item (UpdateItem item) {
        if (item.state == ACTIVE || item in queue) {
            return;
        }

        if (!running && queue.is_empty) {
            tracker = new ProgressTracker ();
            bytes.clear ();
            position = 0;
            total = 0;
            fraction = 0;
            downloaded = 0;
        }

        item.state = WAITING;
        item.error_message = null;
        item.fraction = 0;
        item.downloaded = 0;
        foreach (var entry in item.plan.get_items ()) {
            tracker.expect (entry.key, entry.size);
        }
        if (item.is_tool) {
            item.cancellable = new Cancellable ();
            tracker.expect (tool_key (item), TOOL_WEIGHT);
        }

        // Runtimes go first, so that each is downloaded once and under its own row. A row with only new
        // runtimes has no step of its own: the apps that need them bring them.
        if (!item.is_components) {
            queue.add (item);
            total++;
        } else if (item.package.update_available) {
            queue.insert (0, item);
            total++;
        }
        changed ();
    }

    /* Leaves one row out and carries on with the rest */
    public void skip (UpdateItem item) {
        if (item.state == ACTIVE) {
            if (item.is_tool) {
                item.cancellable.cancel ();
            } else {
                item.package.change_information.action_group.activate_action (
                    ChangeInformation.CANCEL_ACTION_NAME, null
                );
            }
            changed ();
        } else if (queue.remove (item)) {
            item.state = SKIPPED;
            drop (item);
            total--;
            changed ();
        }
    }

    public void stop () {
        stopping = true;
        foreach (var item in queue.to_array ()) {
            skip (item);
        }
        if (current != null) {
            skip (current);
        }
        changed ();
    }

    // Work that is not going to happen leaves the totals, unless another row still needs it
    private void drop (UpdateItem item) {
        if (item.is_tool) {
            tracker.forget (tool_key (item));
            return;
        }

        foreach (var entry in item.plan.get_items ()) {
            var needed = false;
            foreach (var other in queue) {
                if (other.is_tool) {
                    continue;
                } else if (other.is_components) {
                    needed = needed || other.package.change_information.plan.lookup (entry.key) != null;
                } else {
                    needed = needed || needs (other, entry.key);
                }
            }
            if (!needed) {
                tracker.forget (entry.key);
            }
        }
    }

    private bool needs (UpdateItem item, string key) {
        return item.package.change_information.plan.lookup (key) != null;
    }

    private async void run () {
        if (running) {
            return;
        }

        running = true;
        stopping = false;
        last_key = "";
        start_sampling ();

        while (!queue.is_empty && !stopping) {
            var item = queue.remove_at (0);
            current = item;
            position++;
            yield run_item (item);
        }

        current = null;
        running = false;
        forget_downloaded ();
        stop_sampling ();
        sync ();
    }

    private async void run_tool (UpdateItem item) {
        item.state = ACTIVE;
        changed ();

        try {
            yield MiseBackend.get_default ().upgrade (item.tool_name, item.cancellable);
            tracker.report (tool_key (item), 1.0);
            fraction = tracker.fraction;
            item.fraction = 1;
            item.state = DONE;
        } catch (IOError.CANCELLED e) {
            item.state = SKIPPED;
            drop (item);
        } catch (Error e) {
            item.error_message = e.message;
            item.state = FAILED;
            drop (item);
        }

        changed ();
    }

    private async void run_item (UpdateItem item) {
        if (item.is_tool) {
            yield run_tool (item);
            return;
        }

        var package = item.package;
        var change_info = package.change_information;

        item.state = ACTIVE;
        changed ();

        var handler = change_info.ref_progress.connect (on_ref_progress);
        try {
            if (package.working) {
                yield wait_until_idle (package);
            } else {
                yield package.update ();
            }

            if (item.is_components) {
                // New runtimes are still to come, with the apps
                item.state = WAITING;
            } else {
                complete (item);
            }
        } catch (IOError.CANCELLED e) {
            item.state = SKIPPED;
            drop (item);
        } catch (Error e) {
            if ((yield AppAccess.held (package)) != null) {
                item.state = HELD;
                held (package);
            } else {
                item.state = FAILED;
                item.error_message = e.message;
            }
            drop (item);
        } finally {
            change_info.disconnect (handler);
        }

        update_components ();
        changed ();
    }

    public signal void held (Package package);

    private async void wait_until_idle (Package package) {
        ulong handler = 0;
        handler = package.notify["state"].connect (() => {
            if (!package.working) {
                package.disconnect (handler);
                Idle.add (wait_until_idle.callback);
            }
        });
        yield;
    }

    private void complete (UpdateItem item) {
        foreach (var entry in item.plan.get_items ()) {
            tracker.report (entry.key, 1.0);
        }
        item.fraction = 1;
        item.state = DONE;
    }

    private void on_ref_progress (string key, double ref_fraction, uint64 ref_bytes) {
        uint64 size = 1;
        for (uint i = 0; i < items.n_items; i++) {
            var entry = ((UpdateItem) items.get_item (i)).plan.lookup (key);
            if (entry != null) {
                size = entry.size;
            }
        }

        last_key = key;
        tracker.expect (key, size);
        tracker.report (key, ref_fraction);
        bytes[key] = uint64.max (bytes.has_key (key) ? bytes[key] : 0, ref_bytes);

        uint64 sum = 0;
        foreach (var value in bytes.values) {
            sum += value;
        }
        downloaded = sum;
        fraction = tracker.fraction;

        update_rows ();
        update_components ();
        changed ();
    }

    // Each row's share comes from its own refs, whichever transaction is fetching them
    private void update_rows () {
        if (current != null && !current.is_components) {
            set_row_progress (current);
        }
    }

    private void set_row_progress (UpdateItem item) {
        double done = 0, size = 0;
        uint64 got = 0;
        foreach (var entry in item.plan.get_items ()) {
            var weight = (double) uint64.max (entry.size, 1);
            done += tracker.fraction_of (entry.key) * weight;
            size += weight;
            if (bytes.has_key (entry.key)) {
                got += bytes[entry.key];
            }
        }

        if (size > 0) {
            item.fraction = double.max (item.fraction, done / size);
        }
        item.downloaded = got;
    }

    private void update_components () {
        if (components == null || components.state == READY || components.state == SKIPPED ||
            components.state == FAILED || components.state == HELD) {
            return;
        }

        set_row_progress (components);
        if (components.fraction >= 1) {
            components.state = DONE;
            queue.remove (components);
        } else if (components != current) {
            // An app's transaction may be fetching a runtime this row stands for
            components.state = components.plan.lookup (last_key) != null ?
                UpdateItem.State.ACTIVE : UpdateItem.State.WAITING;
        }
    }

    // After a run: the row is done if nothing it stands for is still to be downloaded
    private void settle_components () {
        if (components == null || components.finished) {
            return;
        }

        var outstanding = components.package.update_available;
        for (uint i = 0; i < items.n_items; i++) {
            var item = (UpdateItem) items.get_item (i);
            if (!item.is_components && !item.is_tool && item.state != DONE) {
                foreach (var entry in item.package.change_information.plan.get_items ()) {
                    outstanding = outstanding || entry.shared;
                }
            }
        }

        if (!outstanding) {
            components.fraction = 1;
            components.state = DONE;
        } else {
            components.state = stopping ? UpdateItem.State.SKIPPED : UpdateItem.State.READY;
        }
    }

    // A runtime that arrived with one app is no longer part of what the others have to download
    private void forget_downloaded () {
        for (uint i = 0; i < items.n_items; i++) {
            var item = (UpdateItem) items.get_item (i);
            if (item.is_components || item.is_tool || item.state == DONE) {
                continue;
            }

            var plan = item.package.change_information.plan;
            foreach (var entry in plan.get_items ().to_array ()) {
                if (entry.shared && tracker.fraction_of (entry.key) >= 1) {
                    plan.remove (entry.key);
                }
            }
        }
    }

    private void start_sampling () {
        started = sampled_at = get_monotonic_time ();
        sampled_bytes = 0;
        speed = 0;
        seconds_left = 0;

        sample_timeout_id = Timeout.add_seconds (1, () => {
            var now = get_monotonic_time ();
            var elapsed = (now - sampled_at) / (double) TimeSpan.SECOND;
            var rate = (downloaded - sampled_bytes) / elapsed;
            speed = speed == 0 ? rate : speed * 0.7 + rate * 0.3;

            var total_elapsed = (now - started) / (double) TimeSpan.SECOND;
            // Too early, the guess would swing about
            if (total_elapsed >= 3 && fraction > 0.02) {
                var left = total_elapsed * (1 - fraction) / fraction;
                seconds_left = seconds_left == 0 ? (uint) left : (uint) (seconds_left * 0.7 + left * 0.3);
            }

            sampled_at = now;
            sampled_bytes = downloaded;
            changed ();
            return Source.CONTINUE;
        });
    }

    private void stop_sampling () {
        Source.remove (sample_timeout_id);
        sample_timeout_id = 0;
        speed = 0;
        seconds_left = 0;

        settle_components ();
        changed ();
    }
}

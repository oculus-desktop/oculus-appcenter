// -*- Mode: vala; indent-tabs-mode: nil; tab-width: 4 -*-
/*-
 * Copyright (c) 2014-2016 elementary LLC. (https://elementary.io)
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
 * Authored by: Corentin Noël <corentin@elementary.io>
 */

public class AppCenterCore.ChangeInformation : Object {
    public const string CANCEL_ACTION_NAME = "cancel";

    public enum Status {
        UNKNOWN,
        CANCELLED,
        WAITING,
        RUNNING,
        FINISHED
    }

    public Gee.ArrayList<string> updatable_packages { get; set; }
    /* What an update of this package downloads. Empty until it has been worked out. */
    public DownloadPlan plan { get; set; }
    /* The version that is installed now, when an update replaces it */
    public string? installed_version { get; set; }

    /* One ref of the running operation moved, on the main thread. bytes is what was downloaded of it so far. */
    public signal void ref_progress (string key, double fraction, uint64 bytes);

    private ProgressTracker tracker;

    public ActionGroup action_group { get; private set; }

    public Cancellable cancellable { get; private set; }
    public double progress { public get; private set; default=0.0f; }
    public Status status { public get; private set; default=Status.UNKNOWN; }
    public string status_description { public get; private set; default=_("Waiting"); }

    private SimpleAction cancel_action;

    construct {
        updatable_packages = new Gee.ArrayList<string> ();
        plan = new DownloadPlan ();
        tracker = new ProgressTracker ();

        cancel_action = new SimpleAction (CANCEL_ACTION_NAME, null);
        cancel_action.activate.connect (cancel);

        var simple_action_group = new SimpleActionGroup ();
        simple_action_group.add_action (cancel_action);
        action_group = simple_action_group;
    }

    public bool has_changes () {
        return updatable_packages.size > 0;
    }

    public void start () {
        cancel_action.set_enabled (true);
        cancellable = new Cancellable ();
        progress = 0.0f;
        tracker = new ProgressTracker ();
        foreach (var item in plan.get_items ()) {
            tracker.expect (item.key, item.size);
        }
        status = Status.WAITING;
        status_description = _("Waiting");
    }

    public void complete () {
        cancel_action.set_enabled (false);
        status = Status.FINISHED;
        status_description = _("Finished");
        reset_progress ();
    }

    private void cancel () {
        cancellable.cancel ();
        cancel_action.set_enabled (false);
        status = Status.CANCELLED;
        status_description = _("Cancelling");
    }

    public void clear_update_info () {
        updatable_packages = new Gee.ArrayList<string> ();
        plan = new DownloadPlan ();
    }

    public void reset_progress () {
        status = Status.UNKNOWN;
        status_description = _("Starting");
        progress = 0.0f;
    }

    /**
     * This method is thread safe. It will queue any updates on the main thread.
     */
    public void callback (
        string status_description, Status status, string key, uint64 size, double fraction, uint64 bytes
    ) {
        Idle.add (() => {
            /* A late report must not bring back an operation that is over */
            if (!cancel_action.enabled) {
                return Source.REMOVE;
            }

            if (this.status_description != status_description || this.status != status) {
                this.status_description = status_description;
                this.status = status;
            }

            tracker.expect (key, size);
            tracker.report (key, fraction);
            if (this.progress != tracker.fraction) {
                this.progress = tracker.fraction;
            }

            ref_progress (key, fraction, bytes);
            return Source.REMOVE;
        });
    }
}

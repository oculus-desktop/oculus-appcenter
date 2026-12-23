/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

const string APP = "app/org.example.One/x86_64/stable";
const string RUNTIME = "user/runtime/org.example.Platform/x86_64/2";

AppCenterCore.DownloadPlan plan_for (string app_ref, uint64 size) {
    var plan = new AppCenterCore.DownloadPlan ();
    plan.add (AppCenterCore.DownloadPlan.key_for (false, app_ref), size, false);
    plan.add (RUNTIME, 700, true);
    return plan;
}

void add_download_plan_tests () {
    Test.add_func ("/download-plan/shared-runtime-counted-once", () => {
        var total = new AppCenterCore.DownloadPlan ();
        total.merge (plan_for (APP, 98));
        total.merge (plan_for ("app/org.example.Two/x86_64/stable", 6));

        assert (total.own_size == 104);
        assert (total.shared_size == 700);
        assert (total.total_size == 804);
    });

    Test.add_func ("/download-plan/own-refs", () => {
        assert (AppCenterCore.DownloadPlan.is_own_ref (APP, APP));
        assert (AppCenterCore.DownloadPlan.is_own_ref ("runtime/org.example.One.Locale/x86_64/stable", APP));
        assert (!AppCenterCore.DownloadPlan.is_own_ref ("runtime/org.example.Platform/x86_64/2", APP));
        assert (!AppCenterCore.DownloadPlan.is_own_ref ("runtime/org.example.OneMore/x86_64/stable", APP));
        /* A runtime on its own is nobody's app */
        assert (!AppCenterCore.DownloadPlan.is_own_ref ("runtime/org.example.Platform/x86_64/2",
            "runtime/org.example.Platform/x86_64/2"));
    });

    Test.add_func ("/progress-tracker/weighted-and-forward-only", () => {
        var tracker = new AppCenterCore.ProgressTracker ();
        tracker.expect ("big", 900);
        tracker.expect ("small", 100);

        tracker.report ("small", 1.0);
        assert (tracker.fraction == 0.1);
        tracker.report ("big", 0.5);
        assert (tracker.fraction == 0.55);
        /* Flatpak restarting a count never takes the bar back */
        tracker.report ("big", 0.1);
        assert (tracker.fraction == 0.55);
        /* Work found later does not either */
        tracker.expect ("late", 1000);
        assert (tracker.fraction == 0.55);
    });

    Test.add_func ("/progress-tracker/forget", () => {
        var tracker = new AppCenterCore.ProgressTracker ();
        tracker.expect ("done", 100);
        tracker.expect ("skipped", 300);
        tracker.report ("done", 1.0);
        tracker.forget ("done");
        tracker.forget ("skipped");
        assert (tracker.fraction == 1.0);
    });
}

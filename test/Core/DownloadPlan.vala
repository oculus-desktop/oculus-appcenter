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

        assert_cmpint64 ((int64) total.own_size, CompareOperator.EQ, 104);
        assert_cmpint64 ((int64) total.shared_size, CompareOperator.EQ, 700);
        assert_cmpint64 ((int64) total.total_size, CompareOperator.EQ, 804);
    });

    Test.add_func ("/download-plan/own-refs", () => {
        assert_true (AppCenterCore.DownloadPlan.is_own_ref (APP, APP));
        assert_true (AppCenterCore.DownloadPlan.is_own_ref ("runtime/org.example.One.Locale/x86_64/stable", APP));
        assert_false (AppCenterCore.DownloadPlan.is_own_ref ("runtime/org.example.Platform/x86_64/2", APP));
        assert_false (AppCenterCore.DownloadPlan.is_own_ref ("runtime/org.example.OneMore/x86_64/stable", APP));
        /* A runtime on its own is nobody's app */
        assert_false (AppCenterCore.DownloadPlan.is_own_ref ("runtime/org.example.Platform/x86_64/2",
            "runtime/org.example.Platform/x86_64/2"));
    });

    Test.add_func ("/progress-tracker/weighted-and-forward-only", () => {
        var tracker = new AppCenterCore.ProgressTracker ();
        tracker.expect ("big", 900);
        tracker.expect ("small", 100);

        tracker.report ("small", 1.0);
        assert_cmpfloat (tracker.fraction, CompareOperator.EQ, 0.1);
        tracker.report ("big", 0.5);
        assert_cmpfloat (tracker.fraction, CompareOperator.EQ, 0.55);
        /* Flatpak restarting a count never takes the bar back */
        tracker.report ("big", 0.1);
        assert_cmpfloat (tracker.fraction, CompareOperator.EQ, 0.55);
        /* Work found later does not either */
        tracker.expect ("late", 1000);
        assert_cmpfloat (tracker.fraction, CompareOperator.EQ, 0.55);
    });

    Test.add_func ("/progress-tracker/forget", () => {
        var tracker = new AppCenterCore.ProgressTracker ();
        tracker.expect ("done", 100);
        tracker.expect ("skipped", 300);
        tracker.report ("done", 1.0);
        tracker.forget ("done");
        tracker.forget ("skipped");
        assert_cmpfloat (tracker.fraction, CompareOperator.EQ, 1.0);
    });
}

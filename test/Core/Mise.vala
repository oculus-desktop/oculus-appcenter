/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

void add_mise_tests () {
    Test.add_func ("/mise/outdated", () => {
        try {
            var tools = AppCenterCore.MiseBackend.parse_outdated ("""{
                "shfmt": { "current": "3.7.0", "latest": "3.15.0" },
                "just": { "current": null, "latest": "1.60.0" },
                "skill:docs": { "current": "1", "latest": "2" },
                "node": { "current": "22.1.0", "latest": "22.3.0" }
            }""");

            // Only installed tools, by name
            assert_cmpint ((int) tools.size, CompareOperator.EQ, 2);
            assert_cmpstr (tools[0].name, CompareOperator.EQ, "node");
            assert_cmpstr (tools[1].name, CompareOperator.EQ, "shfmt");
            assert_cmpstr (tools[1].current, CompareOperator.EQ, "3.7.0");
            assert_cmpstr (tools[1].latest, CompareOperator.EQ, "3.15.0");
            assert_cmpint ((int) AppCenterCore.MiseBackend.parse_outdated ("{}").size, CompareOperator.EQ, 0);
        } catch (Error e) {
            Test.fail_printf ("%s", e.message);
        }
    });

    Test.add_func ("/mise/not-a-list", () => {
        try {
            AppCenterCore.MiseBackend.parse_outdated ("[]");
            Test.fail ();
        } catch (Error e) {
            assert_true (e is IOError.INVALID_DATA);
        }
    });
}

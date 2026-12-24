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
            assert (tools.size == 2);
            assert (tools[0].name == "node");
            assert (tools[1].name == "shfmt");
            assert (tools[1].current == "3.7.0");
            assert (tools[1].latest == "3.15.0");
            assert (AppCenterCore.MiseBackend.parse_outdated ("{}").size == 0);
        } catch (Error e) {
            Test.fail_printf ("%s", e.message);
        }
    });

    Test.add_func ("/mise/not-a-list", () => {
        try {
            AppCenterCore.MiseBackend.parse_outdated ("[]");
            Test.fail ();
        } catch (Error e) {
            assert (e is IOError.INVALID_DATA);
        }
    });
}

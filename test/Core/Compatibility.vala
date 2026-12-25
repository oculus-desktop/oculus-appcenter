/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* Facts with one device block on the smbus bus and the services given */
bool runs (AppCenterCore.Compatibility.Host host, string services) {
    var facts = """{"devices":[{"name":"l","buses":["smbus"]}],"services":[%s]}""";
    return AppCenterCore.Compatibility.runs_here (facts.printf (services), host);
}

void add_compatibility_tests () {
    Test.add_func ("/compatibility", () => {
        try {
            var root = DirUtils.make_tmp ("software-host-XXXXXX");
            foreach (unowned var directory in new string[] { "usr/lib64", "usr/bin" }) {
                assert_cmpint ((int) DirUtils.create_with_parents (Path.build_filename (root, directory), 0755), CompareOperator.EQ, 0);
            }
            FileUtils.set_contents (Path.build_filename (root, "usr/lib64/libhere.so.1"), "");
            var host = new AppCenterCore.Compatibility.Host ("27.0", root);
            assert_true (runs (host, """{"name":"a"}"""));
            assert_true (runs (host, """{"name":"a","min-platform":"27","needs-libraries":["libhere.so.1"]}"""));
            assert_false (runs (host, """{"name":"a","min-platform":"27.10"}"""));
            assert_false (runs (host, """{"name":"a","needs-libraries":["libgone.so.1"]}"""));
            assert_false (runs (host, """{"name":"a","needs-programs":["/usr/bin/gone"]}"""));
            assert_false (runs (host, """{"name":"a","devices":["l"]}"""));
            // Only what the app can't do without keeps it off the computer
            assert_true (runs (host, """{"name":"a","required":false,"needs-libraries":["libgone.so.1"]}"""));
            assert_false (runs (host, """{"name":"a","uses":"b"},{"name":"b","required":false,"min-platform":"28"}"""));
            assert_true (AppCenterCore.Compatibility.runs_here ("not json", host));
        } catch (Error e) {
            error ("%s", e.message);
        }
    });
}


/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2023 elementary, Inc. (https://elementary.io)
 */

void add_soup_client_tests () {
    // Test post
    Test.add_func ("/SoupClient/post", () => {
        var client = new AppCenterCore.SoupClient ();

        var loop = new MainLoop ();
        AppCenterCore.HttpClient.Response? response = null;
        client.post.begin ("https://httpbin.org/post", "foobar", null, (obj, res) => {
            try {
                response = client.post.end (res);
            } catch (Error e) {
                assert_not_reached ();
            } finally {
                loop.quit ();
            }
        });
        loop.run ();

        assert_nonnull (response);
        assert_cmpint ((int) response.status_code, CompareOperator.EQ, 200);

        try {
            var json = new Json.Parser ();
            json.load_from_data (response.body, -1);

            assert_cmpstr (json.get_root ().get_object ().get_string_member ("data"), CompareOperator.EQ, "foobar");
            assert_cmpstr (json.get_root ().get_object ().get_object_member ("headers").get_string_member ("User-Agent"), CompareOperator.EQ, "AppCenterCore.SoupClient/1.0");
        } catch (Error e) {
            assert_not_reached ();
        }
    });

    // Test post with headers
    Test.add_func ("/SoupClient/post_with_headers", () => {
        var client = new AppCenterCore.SoupClient ();

        var loop = new MainLoop ();
        AppCenterCore.HttpClient.Response? response = null;
        var headers = new GLib.HashTable<string, string> (str_hash, str_equal);
        headers.insert ("X-Foo", "Bar");
        client.post.begin ("https://httpbin.org/post", "foobar", headers, (obj, res) => {
            try {
                response = client.post.end (res);
            } catch (Error e) {
                assert_not_reached ();
            } finally {
                loop.quit ();
            }
        });
        loop.run ();

        assert_nonnull (response);
        assert_cmpint ((int) response.status_code, CompareOperator.EQ, 200);

        try {
            var json = new Json.Parser ();
            json.load_from_data (response.body, -1);

            assert_cmpstr (json.get_root ().get_object ().get_string_member ("data"), CompareOperator.EQ, "foobar");
            assert_cmpstr (json.get_root ().get_object ().get_object_member ("headers").get_string_member ("X-Foo"), CompareOperator.EQ, "Bar");
        } catch (Error e) {
            assert_not_reached ();
        }
    });
}

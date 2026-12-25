/*-
 * Copyright (c) 2023 elementary LLC. (https://elementary.io)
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
 */

void add_houston_tests () {
    Test.add_func ("/houston/payment_request_builder", () => {
        var builder = new AppCenterCore.Houston.PaymentRequestBuilder ()
            .amount (100)
            .stripe_key ("pk_test_123456")
            .token ("tok_1NxAA7HS9fmgRLTdMytLPrAi")
            .app_id ("com.github.elementary.houston")
            .email ("houston@example.com");

        Error? caught_error = null;
        AppCenterCore.Houston.PaymentRequest? request = null;
        try {
            request = builder.build ();
        } catch (AppCenterCore.HoustonError e) {
            caught_error = e;
        }

        assert_nonnull (request);
        assert_true (caught_error == null);
        assert_cmpint ((int) request.amount, CompareOperator.EQ, 100);
        assert_cmpstr (request.token, CompareOperator.EQ, "tok_1NxAA7HS9fmgRLTdMytLPrAi");
        assert_cmpstr (request.app_id, CompareOperator.EQ, "com.github.elementary.houston");
        assert_cmpstr (request.stripe_key, CompareOperator.EQ, "pk_test_123456");
        assert_cmpstr (request.email, CompareOperator.EQ, "houston@example.com");
    });

    Test.add_func ("/houston/payment_request_builder/invalid", () => {
        var builder = new AppCenterCore.Houston.PaymentRequestBuilder ();

        Error? caught_error = null;
        try {
            builder
                .amount (100)
                .token ("pk_test_123456")
                .app_id ("com.github.elementary.houston")
                .build ();
        } catch (AppCenterCore.HoustonError e) {
            caught_error = e;
        }

        assert_true (caught_error != null);
        assert_true (caught_error is AppCenterCore.HoustonError.MISSING_PARAMETERS);
    });

    Test.add_func ("/houston/payment_request/build_payload", () => {
        var request = new AppCenterCore.Houston.PaymentRequest (
            "com.github.elementary.houston",
            "pk_test_123456",
            "tok_1NxAA7HS9fmgRLTdMytLPrAi",
            "houston@example.com",
            100
        );

        var payload = request._build_payload ();

        var parser = new Json.Parser ();
        Json.Node? root = null;

        try {
            parser.load_from_data (payload);
            root = parser.get_root ();
        } catch (Error e) {
            assert_not_reached ();
        }

        assert_nonnull (root);
        assert_cmpint ((int) root.get_object ().get_size (), CompareOperator.EQ, 1);

        var data = root.get_object ().get_object_member ("data");
        assert_cmpint ((int) data.get_size (), CompareOperator.EQ, 5);
        assert_true (data.has_member ("key"));
        assert_true (data.has_member ("amount"));
        assert_true (data.has_member ("currency"));
        assert_true (data.has_member ("email"));
        assert_true (data.has_member ("token"));

        assert_cmpstr (data.get_member ("key").get_string (), CompareOperator.EQ, "pk_test_123456");
        assert_cmpint64 ((int64) data.get_member ("amount").get_int (), CompareOperator.EQ, 100);
        assert_cmpstr (data.get_member ("currency").get_string (), CompareOperator.EQ, "USD");
        assert_cmpstr (data.get_member ("email").get_string (), CompareOperator.EQ, "houston@example.com");
        assert_cmpstr (data.get_member ("token").get_string (), CompareOperator.EQ, "tok_1NxAA7HS9fmgRLTdMytLPrAi");
    });

    Test.add_func ("/houston/payment_request/send", () => {
        var request = new AppCenterCore.Houston.PaymentRequest (
            "com.github.elementary.houston",
            "pk_test_123456",
            "tok_1NxAA7HS9fmgRLTdMytLPrAi",
            "houston@example.com",
            100
        );

        var http_client = new MockHttpClient ("{}");

        var loop = new MainLoop ();
        request.send.begin (http_client, (obj, res) => {
            try {
                request.send.end (res);
            } catch (Error e) {
                assert_not_reached ();
            } finally {
                loop.quit ();
            }
        });
        loop.run ();

        assert_cmpstr (http_client.request_uri, CompareOperator.EQ, "https://developer.elementary.io/api/payment/com.github.elementary.houston");
        assert_cmpstr (http_client.headers["Content-Type"], CompareOperator.EQ, "application/vnd.api+json");
        assert_cmpstr (http_client.headers["Accepts"], CompareOperator.EQ, "application/vnd.api+json");

        var parser = new Json.Parser ();
        Json.Node? root = null;

        try {
            parser.load_from_data (http_client.data);
            root = parser.get_root ();
        } catch (Error e) {
            assert_not_reached ();
        }

        assert_nonnull (root);
        assert_cmpint ((int) root.get_object ().get_size (), CompareOperator.EQ, 1);

        var data = root.get_object ().get_object_member ("data");
        assert_cmpint ((int) data.get_size (), CompareOperator.EQ, 5);
        assert_true (data.has_member ("key"));
        assert_true (data.has_member ("amount"));
        assert_true (data.has_member ("currency"));
        assert_true (data.has_member ("email"));
        assert_true (data.has_member ("token"));

        assert_cmpstr (data.get_member ("key").get_string (), CompareOperator.EQ, "pk_test_123456");
        assert_cmpint64 ((int64) data.get_member ("amount").get_int (), CompareOperator.EQ, 100);
        assert_cmpstr (data.get_member ("currency").get_string (), CompareOperator.EQ, "USD");
        assert_cmpstr (data.get_member ("email").get_string (), CompareOperator.EQ, "houston@example.com");
        assert_cmpstr (data.get_member ("token").get_string (), CompareOperator.EQ, "tok_1NxAA7HS9fmgRLTdMytLPrAi");
    });

    Test.add_func ("/houston/payment_request/send/error", () => {
        var request = new AppCenterCore.Houston.PaymentRequest (
            "com.github.elementary.houston",
            "pk_test_123456",
            "tok_1NxAA7HS9fmgRLTdMytLPrAi",
            "houston@example.com",
            100
        );

        var http_client = new MockHttpClient ("{}", true);

        var loop = new MainLoop ();
        Error? caught_error = null;
        request.send.begin (http_client, (obj, res) => {
            try {
                request.send.end (res);
            } catch (Error e) {
                caught_error = e;
            } finally {
                loop.quit ();
            }
        });
        loop.run ();

        assert_true (caught_error != null);
        assert_true (caught_error is AppCenterCore.HoustonError.NETWORK_ERROR);
    });

    Test.add_func ("/houston/payment_request/send/error/invalid_response", () => {
        var request = new AppCenterCore.Houston.PaymentRequest (
            "com.github.elementary.houston",
            "pk_test_123456",
            "tok_1NxAA7HS9fmgRLTdMytLPrAi",
            "houston@example.com",
            100
        );

        var http_client = new MockHttpClient (
            """
            {"errors":[{"code":"StripeCardError","title":"Error","detail":"Your card was declined."}]}
            """
        );

        var loop = new MainLoop ();
        Error? caught_error = null;
        request.send.begin (http_client, (obj, res) => {
            try {
                request.send.end (res);
            } catch (Error e) {
                caught_error = e;
            } finally {
                loop.quit ();
            }
        });
        loop.run ();

        assert_true (caught_error != null);
        assert_true (caught_error is AppCenterCore.HoustonError.SERVER_ERROR);
    });
}

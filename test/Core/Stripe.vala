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

// The request the cases below start from, made anew for each
private AppCenterCore.Stripe.TokenRequest token_request;

private void set_up_token_request (void* fixture) {
    token_request = new AppCenterCore.Stripe.TokenRequest ("4242424242424242", "123", 12, 2023, "pk_test_123456");
}

private void tear_down_token_request (void* fixture) {
    token_request = null;
}

private void token_request_build_payload () {
    var request = token_request;
    var payload = request._build_payload ();

    GLib.HashTable<string, string>? parsed = null;
    Error? caught_error = null;
    try {
        parsed = Uri.parse_params (payload);
    } catch (GLib.Error e) {
        caught_error = e;
    }

    assert_true (caught_error == null);
    assert_cmpint ((int) parsed.length, CompareOperator.EQ, 4);
    assert_cmpstr (parsed["card[number]"], CompareOperator.EQ, "4242424242424242");
    assert_cmpstr (parsed["card[exp_month]"], CompareOperator.EQ, "12");
    assert_cmpstr (parsed["card[exp_year]"], CompareOperator.EQ, "2023");
    assert_cmpstr (parsed["card[cvc]"], CompareOperator.EQ, "123");
}

private void token_request_success () {
    var request = token_request;

    var http_client = new MockHttpClient (
        """
        {
        "id": "tok_1NuMf52eZvKYlo2ChWEONofg",
        "object": "token",
        "card": {
            "id": "card_1NuMf52eZvKYlo2CtQImWMwH",
            "object": "card",
            "address_city": null,
            "address_country": null,
            "address_line1": null,
            "address_line1_check": null,
            "address_line2": null,
            "address_state": null,
            "address_zip": null,
            "address_zip_check": null,
            "brand": "Visa",
            "country": "US",
            "cvc_check": "pass",
            "dynamic_last4": null,
            "exp_month": 8,
            "exp_year": 2024,
            "fingerprint": "Xt5EWLLDS7FJjR1c",
            "funding": "credit",
            "last4": "4242",
            "metadata": {},
            "name": null,
            "redaction": null,
            "tokenization_method": null,
            "wallet": null
        },
        "client_ip": null,
        "created": 1695678591,
        "livemode": false,
        "redaction": null,
        "type": "card",
        "used": false
        }
        """
    );

    var loop = new MainLoop ();
    Error? caught_error = null;
    AppCenterCore.Stripe.Response<AppCenterCore.Stripe.Token>? token = null;

    request.send.begin (http_client, (obj, res) => {
        try {
            token = request.send.end (res);
        } catch (Error e) {
            caught_error = e;
        } finally {
            loop.quit ();
        }
    });
    loop.run ();

    assert_cmpstr (http_client.request_uri, CompareOperator.EQ, "https://api.stripe.com/v1/tokens");
    assert_cmpstr (http_client.headers["Stripe-Version"], CompareOperator.EQ, "2023-08-16");
    assert_cmpstr (http_client.headers["Authorization"], CompareOperator.EQ, "Bearer pk_test_123456");

    assert_true (caught_error == null);
    assert_nonnull (token);
    assert_null (token.error);
    assert_nonnull (token.data);
    assert_cmpstr (token.data.id, CompareOperator.EQ, "tok_1NuMf52eZvKYlo2ChWEONofg");
    assert_cmpstr (token.data.object, CompareOperator.EQ, "token");
    assert_false (token.data.livemode);
    assert_false (token.data.used);
}

private void token_request_error () {
    var request = token_request;

    var http_client = new MockHttpClient (
        """
        {
            "error": {
              "message": "Request validation error: validator 0xc0011ceb10 failed: object property 'card' validation failed: could not validate against any of the constraints",
              "type": "invalid_request_error"
            }
        }
        """,
        false,
        400
    );

    var loop = new MainLoop ();
    Error? caught_error = null;
    AppCenterCore.Stripe.Response<AppCenterCore.Stripe.Token>? token = null;

    request.send.begin (http_client, (obj, res) => {
        try {
            token = request.send.end (res);
        } catch (Error e) {
            caught_error = e;
        } finally {
            loop.quit ();
        }
    });
    loop.run ();

    assert_cmpstr (http_client.request_uri, CompareOperator.EQ, "https://api.stripe.com/v1/tokens");
    assert_cmpstr (http_client.headers["Stripe-Version"], CompareOperator.EQ, "2023-08-16");
    assert_cmpstr (http_client.headers["Authorization"], CompareOperator.EQ, "Bearer pk_test_123456");

    assert_true (caught_error == null);
    assert_nonnull (token.error);
    assert_cmpstr (token.error.message, CompareOperator.EQ, "Request validation error: validator 0xc0011ceb10 failed: object property 'card' validation failed: could not validate against any of the constraints");
    assert_cmpstr (token.error.error_type, CompareOperator.EQ, "invalid_request_error");
}

void add_stripe_tests () {
    Test.add_func ("/stripe/token_request_builder", () => {
        var builder = new AppCenterCore.Stripe.TokenRequestBuilder ()
            .card_number ("4242424242424242")
            .expiration_month (12)
            .expiration_year (2023)
            .cvc ("123")
            .stripe_key ("pk_test_123456");

        Error? caught_error = null;
        AppCenterCore.Stripe.TokenRequest? request = null;
        try {
            request = builder.build ();
        } catch (AppCenterCore.StripeError e) {
            caught_error = e;
        }

        assert_nonnull (request);
        assert_true (caught_error == null);
        assert_cmpstr (request.card_number, CompareOperator.EQ, "4242424242424242");
        assert_cmpint ((int) request.card_exp_month, CompareOperator.EQ, 12);
        assert_cmpint ((int) request.card_exp_year, CompareOperator.EQ, 2023);
        assert_cmpstr (request.card_cvc, CompareOperator.EQ, "123");
        assert_cmpstr (request.stripe_key, CompareOperator.EQ, "pk_test_123456");
    });

    Test.add_func ("/stripe/token_request_builder/invalid", () => {
        var builder = new AppCenterCore.Stripe.TokenRequestBuilder ()
            .card_number ("4242424242424242")
            .expiration_month (12)
            .expiration_year (2023)
            .cvc ("123");

        Error? caught_error = null;
        AppCenterCore.Stripe.TokenRequest? request = null;
        try {
            request = builder.build ();
        } catch (AppCenterCore.StripeError e) {
            caught_error = e;
        }

        assert_null (request);
        assert_true (caught_error != null);
        assert_true (caught_error is AppCenterCore.StripeError.MISSING_PARAMETERS);
    });

    var stripe_root = new TestSuite ("stripe");
    var token_request_suite = new TestSuite ("token_request");
    token_request_suite.add (new TestCase ("build_payload", set_up_token_request,
        (fixture) => token_request_build_payload (), tear_down_token_request));
    token_request_suite.add (new TestCase ("success", set_up_token_request,
        (fixture) => token_request_success (), tear_down_token_request));
    token_request_suite.add (new TestCase ("error", set_up_token_request,
        (fixture) => token_request_error (), tear_down_token_request));
    stripe_root.add_suite ((owned) token_request_suite);
    TestSuite.get_root ().add_suite ((owned) stripe_root);
}

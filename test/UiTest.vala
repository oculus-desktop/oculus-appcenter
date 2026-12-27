// Software's own classes against stand-ins on a private bus that doubles as the system bus

private class FakeBackend : Object, AppCenterCore.Backend {
    public void notify_package_changed (AppCenterCore.Package package) {}

    public async void install_package (AppCenterCore.Package package, AppCenterCore.ChangeInformation info) {}

    public async void remove_package (AppCenterCore.Package package, AppCenterCore.ChangeInformation info) {}

    public async void update_package (AppCenterCore.Package package, AppCenterCore.ChangeInformation info) {}
}

[DBus (name = "com.oculusdesktop.AppServices")]
public class FakeServices : Object {
    [DBus (visible = false)]
    public bool waiting = true;
    [DBus (visible = false)]
    public string approved = "";

    public void review (string app_id, out string facts, out string[] added, out string[] changed) throws Error {
        facts = "{\"digest\": \"abc\", \"for\": \"%s\"}".printf (app_id);
        added = {};
        changed = {};
        if (waiting) {
            added = { "services" };
        }
    }

    public void approve (string app_id, string digest) throws Error {
        approved = app_id + " " + digest;
    }

    [DBus (visible = false)]
    public bool identify = true;

    public string list_features (uint user) throws Error {
        return ("[{\"app\": \"com.example.App\", \"feature\": \"identify-callers\", \"allowed\": %s," +
            " \"blocked\": false}, {\"app\": \"com.example.App\", \"feature\": \"verify-user\"," +
            " \"allowed\": false, \"blocked\": true}, {\"app\": \"org.other.App\", \"feature\": \"verify-user\"," +
            " \"allowed\": true, \"blocked\": false}]").printf (identify.to_string ());
    }

    public void set_feature (string app_id, string feature, bool allowed) throws Error {
        identify = allowed;
    }
}

[DBus (name = "com.oculusdesktop.Family1")]
public class FakeFamily : Object {
    public signal void requests_changed ();

    [DBus (visible = false)]
    public string state = "waiting";
    [DBus (visible = false)]
    public string asked = "";

    public bool can_ask () throws Error {
        return true;
    }

    public HashTable<string, string> get_age_filter () throws Error {
        var filter = new HashTable<string, string> (str_hash, str_equal);
        filter["violence-cartoon"] = "mild";
        return filter;
    }

    public void ask_install (string app_ref, string remote) throws Error {
        asked = remote + " " + app_ref;
    }

    public string get_requests () throws Error {
        return ("[{\"request\": {\"incoming\": false, \"kind\": \"install\", \"detail\": \"app/a.b.C/x/stable\"," +
            " \"state\": \"%s\"}}, {\"request\": {\"incoming\": true, \"kind\": \"install\"," +
            " \"detail\": \"app/in.coming/x/stable\", \"state\": \"done\"}}]").printf (state);
    }
}

private FakeServices services;
private FakeFamily family;

private const string FACTS = """{
    "root-helper": true,
    "action-capabilities": ["CAP_CHOWN", "CAP_MADE_UP"],
    "writable": ["{store}", "/var/lib/thing"],
    "readable": ["{caller.home}", "{app.extra}"],
    "changed": {"writable": "new", "commands": "changed"},
    "caller-actions": ["run-helper"],
    "commands": ["mount"],
    "host-mounts": true,
    "units": ["sshd.service"],
    "extensions": ["com.example.Extra"],
    "sysexts": ["driver"],
    "owned-folders": ["/var/lib/example"],
    "shares-folders": true,
    "devices": [{"name": "kbd", "description": "For macros", "hid": ["a", "b"], "usb": ["c"],
                 "buses": ["smbus", "i2c"], "changed": "new"}],
    "policies": [
        {"name": "Fan control", "description": "Sets fan speed", "auth": "admin",
         "capabilities": ["CAP_SYS_ADMIN", "CAP_SETUID", "CAP_DAC_OVERRIDE", "CAP_DAC_READ_SEARCH",
                          "CAP_FOWNER", "CAP_NET_ADMIN", "CAP_NET_BIND_SERVICE"]},
        {"description": "Remembers things", "auth": "yes", "persist": true}
    ],
    "services": [
        {"name": "one", "activation": ["persistent", "dbus", "socket", "timer"], "network": true,
         "listen": ["8080"], "home": "read-only", "open-schedule": true, "talk": ["org.a"],
         "system-talk": ["org.b"], "uses": "two", "devices": ["kbd"], "session-audio": true,
         "paths": ["/srv/data:rw", "/srv/docs:ro"], "capabilities": ["CAP_CHOWN"], "system": true},
        {"name": "two", "activation": [], "network": false, "home": "read-write", "system": false,
         "needs-libraries": ["libnothing.so.9"]}
    ]
}""";

private AppCenterCore.AppAccess.Item? titled (AppCenterCore.AppAccess.Item[] items, string title) {
    foreach (unowned var item in items) {
        if (item.title == title) {
            return item;
        }
    }
    return null;
}

private void access_is_described_in_plain_words () {
    AppCenterCore.AppAccess.Item[] items = {};
    try {
        items = AppCenterCore.AppAccess.describe (FACTS);
    } catch (Error e) {
        error ("%s", e.message);
    }

    // What won't work here comes first
    assert_cmpstr (items[0].title, EQ, "Part of this app won't work on this computer");
    assert_true ("the smbus bus" in items[0].detail);
    assert_true ("libnothing.so.9" in items[1].detail);

    var helper = titled (items, "Runs its own program with more access than an app has");
    assert_true ("Change who owns files in its folders (CAP_CHOWN)" in helper.detail);
    assert_true ("CAP_MADE_UP (CAP_MADE_UP)" in helper.detail);

    var folders = titled (items, "Reaches folders outside the app");
    assert_true ("Can change files in its own stored files" in folders.detail);
    assert_true ("Can read files in your home folder" in folders.detail);
    assert_true ("Can read files in the parts of the app it downloaded" in folders.detail);
    assert_cmpstr (folders.changed, EQ, "new");
    assert_cmpstr (titled (items, "Runs system commands as administrator").changed, EQ, "changed");

    var hardware = titled (items, "Uses your hardware directly");
    assert_true ("For macros" in hardware.detail);
    assert_true ("2 models of keyboards" in hardware.detail);
    assert_true ("1 model of USB device" in hardware.detail);
    assert_true ("The system management bus" in hardware.detail);
    assert_true ("Everything on the i2c bus" in hardware.detail);

    assert_true ("Asks for a password first" in titled (items, "Fan control").detail);
    var persisting = titled (items, "Remembers things");
    assert_true ("keeps this until you remove it" in persisting.detail);
    assert_false ("Asks for a password first" in persisting.detail);

    var system = titled (items, "Background service for the whole computer");
    foreach (unowned var words in new string[] {
        "Always running", "Started when the app needs it", "Started by a connection", "Runs on a schedule",
        "Uses the network", "Accepts connections on 8080", "Can read your files", "Controls org.a in your session",
        "Controls the system service org.b", "Shares files and sockets with the two service", "Uses hardware directly",
        "listen to your microphone", "Can change files in /srv/data", "Can read files in /srv/docs"
    }) {
        assert_true (words in system.detail);
    }
    assert_true ("Can read and change your files" in titled (items, "Background service, running as you").detail);

    var list = new AppCenter.Widgets.AccessList (items);
    assert_true (has_text (list, "Fan control"));
    assert_true (has_text (list, "New"));
    assert_true (has_text (list, "Changed"));
}

private void access_in_nothing_but_facts () {
    try {
        AppCenterCore.AppAccess.describe ("not json");
        assert_not_reached ();
    } catch (Error e) {
        assert_nonnull (e.message);
    }
}

private AppCenterCore.Package package_with_ref (string? flatpak_ref) {
    var component = new AppStream.Component ();
    component.id = "com.example.App";
    if (flatpak_ref != null) {
        var bundle = new AppStream.Bundle ();
        bundle.set_kind (AppStream.BundleKind.FLATPAK);
        bundle.set_id (flatpak_ref);
        component.add_bundle (bundle);
    }
    return new AppCenterCore.Package (new FakeBackend (), "uid", component);
}

private AppCenterCore.AppAccess.Held? held (AppCenterCore.Package package) {
    AppCenterCore.AppAccess.Held? result = null;
    var done = false;
    AppCenterCore.AppAccess.held.begin (package, (obj, res) => {
        result = AppCenterCore.AppAccess.held.end (res);
        done = true;
    });
    wait_for (() => done);
    return result;
}

// The cases that ask the stand-ins start with them as at first
private void set_up_services (void* fixture) {
    services.waiting = true;
    services.approved = "";
    family.state = "waiting";
    family.asked = "";
}

private void tear_down_services (void* fixture) {
    set_up_services (fixture);
    family.requests_changed ();
}

private void held_updates_are_approved_as_shown () {
    assert_null (held (package_with_ref (null)));
    assert_null (held (package_with_ref ("runtime/com.example.App/x86_64/stable")));

    var found = held (package_with_ref ("app/com.example.App/x86_64/stable"));
    assert_cmpstr (found.app_id, EQ, "com.example.App");

    var done = false;
    AppCenterCore.AppAccess.approve.begin (found, (obj, res) => {
        try {
            AppCenterCore.AppAccess.approve.end (res);
        } catch (Error e) {
            error ("%s", e.message);
        }
        done = true;
    });
    wait_for (() => done);
    assert_cmpstr (services.approved, EQ, "com.example.App abc");

    services.waiting = false;
    assert_null (held (package_with_ref ("app/com.example.App/x86_64/stable")));
}

private Gtk.Button[] buttons (Gtk.Widget widget) {
    Gtk.Button[] result = {};
    if (widget is Gtk.Button) {
        result += (Gtk.Button) widget;
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        foreach (var button in buttons (child)) {
            result += button;
        }
    }
    return result;
}

private void an_app_that_only_asks_is_not_said_to_install_anything () {
    try {
        var asks = "{\"services\": [], \"identify-callers\": true}";
        assert_true (AppCenterCore.AppAccess.explanation (asks).contains ("asks this computer"));
        var installs = "{\"services\": [{}], \"verify-user\": true}";
        assert_true (AppCenterCore.AppAccess.explanation (installs).contains ("run outside the app"));
        var keeps = "{\"services\": [], \"keep-secrets\": true}";
        assert_true (AppCenterCore.AppAccess.explanation (keeps).contains ("asks this computer"));
    } catch (Error e) {
        assert_not_reached ();
    }
}

private void features_are_shown_and_switched () {
    var facts = "{\"root-helper\": false, \"host-mounts\": false, \"commands\": [], \"policies\": []," +
        " \"services\": [], \"identify-callers\": true, \"verify-user\": true, \"keep-secrets\": true," +
        " \"changed\": {\"verify-user\": \"new\"}}";
    try {
        var items = AppCenterCore.AppAccess.describe (facts);
        assert_nonnull (titled (items, "Identify other apps"));
        assert_cmpstr (titled (items, "Ask you to confirm it's you").changed, EQ, "new");
        var keeps = titled (items, "Keep its data locked to you");
        assert_cmpstr (keeps.icon, EQ, "changes-prevent-symbolic");
        assert_cmpstr (keeps.detail, EQ,
                       "Keeps the key to its saved data in the security chip, opened when you sign in.");
    } catch (Error e) {
        error ("%s", e.message);
    }

    services.identify = true;
    var list = new AppCenter.Widgets.FeatureList (package_with_ref ("app/com.example.App/x86_64/stable"));
    list.load.begin ();
    wait_for (() => buttons (list).length == 2);
    assert_cmpstr (buttons (list)[0].label, EQ, "Turn Off");
    // What a parent turned off stays off
    assert_false (buttons (list)[1].sensitive);
    assert_true (has_text (list, "Turned off by an administrator or parent"));

    buttons (list)[0].clicked ();
    wait_for (() => buttons (list).length == 2 && buttons (list)[0].label == "Allow…");
    assert_false (services.identify);
}

private void progress_of_a_change () {
    var change = new AppCenterCore.ChangeInformation ();
    assert_false (change.has_changes ());
    change.updatable_packages.add ("a");
    assert_true (change.has_changes ());
    change.plan.add ("system/a", 300, false);
    change.plan.add ("system/b", 100, true);

    change.start ();
    assert_true (change.status == WAITING);
    double seen = 0;
    change.ref_progress.connect ((key, fraction) => seen = fraction);
    change.callback ("Downloading", RUNNING, "system/a", 300, 1.0, 300);
    wait_for (() => seen > 0);
    assert_cmpfloat (change.progress, EQ, 0.75);
    assert_cmpstr (change.status_description, EQ, "Downloading");

    change.action_group.activate_action (AppCenterCore.ChangeInformation.CANCEL_ACTION_NAME, null);
    assert_true (change.cancellable.is_cancelled ());
    assert_true (change.status == CANCELLED);
    // A late report does not bring it back
    change.callback ("Downloading", RUNNING, "system/b", 100, 1.0, 100);
    var later = false;
    Idle.add (() => {
        later = true;
        return Source.REMOVE;
    });
    wait_for (() => later);
    assert_true (change.status == CANCELLED);
    assert_cmpfloat (change.progress, EQ, 0.75);

    // Once over, it is ready to be started again
    change.complete ();
    assert_true (change.status == UNKNOWN);
    assert_cmpfloat (change.progress, EQ, 0);
    change.clear_update_info ();
    assert_false (change.has_changes ());
}

private AppCenterCore.Package.PermissionsFlags flags_of (string context) {
    var metadata = new KeyFile ();
    try {
        metadata.load_from_data ("[Context]\n" + context, -1, NONE);
    } catch (Error e) {
        error ("%s", e.message);
    }
    var package = new AppCenterCore.Package (new FakeBackend (), "a.b", new AppStream.Component ());
    AppCenterCore.FlatpakBackend.set_permissionflags_from_metadata (metadata, package);
    return package.permissions_flags;
}

private void vr_hardware_is_told_apart () {
    var vr = flags_of ("hidraw=vr;\n");
    assert_true (AppCenterCore.Package.PermissionsFlags.VR_DEVICES in vr);
    // Not the same as every device
    assert_false (AppCenterCore.Package.PermissionsFlags.DEVICES in vr);
    assert_false (AppCenterCore.Package.PermissionsFlags.VR_DEVICES in flags_of ("hidraw=other;\n"));
    assert_false (AppCenterCore.Package.PermissionsFlags.VR_DEVICES in flags_of ("hidraw=!vr;\n"));
    assert_false (AppCenterCore.Package.PermissionsFlags.VR_DEVICES in flags_of ("devices=all;\n"));

    var card = AppCenter.Views.AppInfoView.vr_content_type (vr);
    assert_nonnull (card);
    assert_true (has_text (card, "VR Hardware Access"));
    assert_true (has_text (card, "Can use VR controllers and trackers"));
    assert_null (AppCenter.Views.AppInfoView.vr_content_type (flags_of ("devices=all;\n")));
}

private void card_numbers_are_grouped () {
    var entry = new AppCenter.Widgets.CardNumberEntry ();
    entry.text = "4242-4242 4242x4242";
    assert_cmpstr (entry.card_number, EQ, "4242424242424242");
    assert_cmpstr (entry.text, EQ, "4242 4242 4242 4242");
    assert_nonnull (entry.secondary_icon_gicon);

    string[] numbers = { "5555555555554444", "378282246310005", "6011111111111117", "30569309025904",
                         "3530111333300000", "6200000000000005" };
    string[] icons = { "mastercard", "amex", "discover", "diners-club", "jcb", "unionpay" };
    for (int i = 0; i < numbers.length; i++) {
        entry.text = numbers[i];
        assert_true (icons[i] in ((ThemedIcon) entry.secondary_icon_gicon).get_names ()[0]);
    }
    entry.text = "378282246310005";
    assert_cmpstr (entry.text, EQ, "3782 822463 10005");
    entry.text = "9";
    assert_null (entry.secondary_icon_gicon);
}

private Gtk.Entry entry_placed (Gtk.Widget within, string placeholder) {
    foreach (var widget in all (within, typeof (Gtk.Entry))) {
        if (((Gtk.Entry) widget).placeholder_text == placeholder) {
            return (Gtk.Entry) widget;
        }
    }
    error ("No entry %s", placeholder);
}

private void paying_needs_a_complete_card () {
    var dialog = new AppCenter.Widgets.StripeDialog (3, "Example", "com.example.App", "pk_test");
    var pay = button_labelled (dialog, "Pay $3.00");
    assert_false (pay.sensitive);
    assert_true (has_text (dialog, "Pay $3 for Example"));

    button_labelled (dialog, "$10").clicked ();
    assert_cmpint (dialog.amount, EQ, 10);
    assert_cmpstr (pay.label, EQ, "Pay $10.00");

    var email = entry_placed (dialog, "Email");
    email.text = "ada @example.org";
    assert_cmpstr (email.text, EQ, "ada@example.org");
    entry_placed (dialog, "Card Number").text = "4242424242424242";
    var expiry = entry_placed (dialog, "MM / YY");
    expiry.text = "12 /3";
    assert_cmpstr (expiry.text, EQ, "12/3");
    var cvc = entry_placed (dialog, "CVC");
    cvc.text = " 123";
    assert_cmpstr (cvc.text, EQ, "123");
    // The date is not complete yet
    assert_false (pay.sensitive);
    expiry.text = "12/34";
    assert_true (pay.sensitive);
    entry_placed (dialog, "Card Number").text = "4242424242424241";
    assert_false (pay.sensitive);
}

private void paying_nothing_just_downloads () {
    var dialog = new AppCenter.Widgets.StripeDialog (5, "Example", "com.example.App", "pk_test");
    var downloads = 0;
    dialog.download_requested.connect (() => downloads++);
    button_labelled (dialog, "$1").clicked ();
    assert_cmpint (dialog.amount, EQ, 1);
    dialog.amount = 0;
    var free = button_labelled (dialog, "Try for Free");
    assert_true (free.sensitive);
    dialog.response (Gtk.ResponseType.APPLY);
    assert_cmpint (downloads, EQ, 1);

    // Cancelling before paying asks for nothing
    dialog = new AppCenter.Widgets.StripeDialog (5, "Example", "com.example.App", "pk_test");
    dialog.download_requested.connect (() => downloads++);
    dialog.response (Gtk.ResponseType.CLOSE);
    assert_cmpint (downloads, EQ, 1);
}

private void download_sizes () {
    var label = new AppCenter.Widgets.SizeLabel ();
    var revealer = (Gtk.Revealer) all (label, typeof (Gtk.Revealer))[0];
    assert_false (revealer.reveal_child);
    label.size = 2000000;
    assert_true (revealer.reveal_child);
    assert_true (has_text (label, "Up to %s".printf (format_size (2000000))));
    label.set_sizes (1000, 2000);
    assert_true (has_text (label, "App up to %s · Runtime up to %s".printf (format_size (1000), format_size (2000))));
}

private void release_notes () {
    var release = new AppStream.Release ();
    release.set_version ("2.1");
    release.set_description ("<p>Fixes a crash</p>", "C");
    var issue = new AppStream.Issue ();
    issue.set_id ("#42");
    issue.set_url ("https://example.org/42");
    release.add_issue (issue);
    var row = new AppCenter.Widgets.ReleaseRow (release);
    assert_true (has_text (row, "2.1"));
    assert_true (has_text (row, "Unknown date"));
    assert_true (has_text (row, "Fixed Issues"));
    assert_true (has_text (row, "#42"));

    var bare = new AppStream.Release ();
    bare.set_version ("1.0");
    bare.set_timestamp (1000000);
    row = new AppCenter.Widgets.ReleaseRow (bare);
    assert_true (has_text (row, "No description available"));
    assert_false (has_text (row, "Unknown date"));
    assert_false (has_text (row, "Fixed Issues"));
}

private void supervised_accounts_ask () {
    unowned var service = AppCenterCore.Family.get_default ();
    wait_for (() => service.supervised && service.state_of ("app/a.b.C/x/stable") != "");
    assert_cmpstr (service.state_of ("app/a.b.C/x/stable"), EQ, "waiting");
    assert_cmpstr (service.state_of ("app/in.coming/x/stable"), EQ, "");

    var component = new AppStream.Component ();
    assert_false (service.is_above_age_limit (component));
    assert_false (service.bypasses_website_filter (component));
    var rating = new AppStream.ContentRating ();
    rating.set_kind ("oars-1.1");
    rating.set_value ("violence-cartoon", AppStream.ContentRatingValue.INTENSE);
    component.add_content_rating (rating);
    assert_true (service.is_above_age_limit (component));
    component = new AppStream.Component ();
    var mild = new AppStream.ContentRating ();
    mild.set_kind ("oars-1.1");
    mild.set_value ("violence-cartoon", AppStream.ContentRatingValue.MILD);
    component.add_content_rating (mild);
    assert_false (service.is_above_age_limit (component));

    family.state = "approved";
    family.requests_changed ();
    wait_for (() => service.state_of ("app/a.b.C/x/stable") == "approved");

    var done = false;
    service.ask.begin ("app/x.y.Z/x/stable", "remote", () => done = true);
    wait_for (() => done);
    assert_cmpstr (family.asked, EQ, "remote app/x.y.Z/x/stable");
}

private void small_helpers () {
    assert_cmpstr (Utils.unescape_markup ("a &lt;b&gt; &amp; c&#39;s"), EQ, "a <b> & c's");
    assert_cmpstr (Utils.normalize_component_id ("org.example.App.desktop"), EQ, "org.example.App");
    assert_cmpstr (Utils.normalize_component_id ("org.example.App"), EQ, "org.example.App");

    string[] letters = { "a", "b", "c", "d", "e" };
    Utils.shuffle_array<string> (letters);
    // The same five, in whatever order
    var found = new GenericSet<string> (str_hash, str_equal);
    foreach (unowned var letter in letters) {
        found.add (letter);
    }
    assert_cmpuint (found.length, EQ, 5);

    try {
        FileIOStream stream;
        var file = File.new_tmp ("age-XXXXXX", out stream);
        assert_cmpuint (Utils.get_file_age (file), LT, 60);
        // A time in the future is not an age
        file.set_attribute_uint64 (FileAttribute.TIME_MODIFIED, uint64.MAX / 2, FileQueryInfoFlags.NONE);
        assert_cmpuint (Utils.get_file_age (file), EQ, uint.MAX);
        file.delete ();
        Test.expect_message (null, LogLevelFlags.LEVEL_WARNING, "*Error while getting file age*");
        assert_cmpuint (Utils.get_file_age (file), EQ, uint.MAX);
        Test.assert_expected_messages ();
    } catch (Error e) {
        error ("%s", e.message);
    }
}

private void serve (DBusConnection bus, string name) {
    var owned = false;
    Bus.own_name_on_connection (bus, name, BusNameOwnerFlags.NONE, () => owned = true);
    wait_for (() => owned);
}

public static int main (string[] args) {
    try {
        var home = DirUtils.make_tmp ("software-test-XXXXXX");
        Environment.set_variable ("HOME", home, true);
        Environment.set_variable ("XDG_CONFIG_HOME", Path.build_filename (home, "config"), true);
        Environment.set_variable ("XDG_DATA_HOME", Path.build_filename (home, "data"), true);
        Environment.set_variable ("XDG_CACHE_HOME", Path.build_filename (home, "cache"), true);
    } catch (FileError e) {
        error ("%s", e.message);
    }
    if (!start_display_and_bus ()) {
        return 77;
    }
    // Nothing may reach the real system bus
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", test_bus.get_bus_address (), true);
    Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);

    try {
        var bus = Bus.get_sync (BusType.SYSTEM);
        services = new FakeServices ();
        family = new FakeFamily ();
        bus.register_object ("/com/oculusdesktop/AppServices", services);
        bus.register_object ("/com/oculusdesktop/Family1", family);
        serve (bus, "com.oculusdesktop.AppServices");
        serve (bus, "com.oculusdesktop.Family1");
    } catch (IOError e) {
        error ("%s", e.message);
    }

    // Ahead of the other /access cases, so that they join this suite
    var access = new TestSuite ("access");
    access.add (new TestCase ("held", set_up_services,
        (fixture) => held_updates_are_approved_as_shown (), tear_down_services));
    TestSuite.get_root ().add_suite ((owned) access);
    Test.add_func ("/access/describe", access_is_described_in_plain_words);
    Test.add_func ("/access/vr-hardware", vr_hardware_is_told_apart);
    Test.add_func ("/access/unreadable", access_in_nothing_but_facts);
    Test.add_func ("/access/features", features_are_shown_and_switched);
    Test.add_func ("/access/explanation", an_app_that_only_asks_is_not_said_to_install_anything);
    Test.add_func ("/change/progress", progress_of_a_change);
    Test.add_func ("/payment/card-number", card_numbers_are_grouped);
    Test.add_func ("/payment/complete-card", paying_needs_a_complete_card);
    Test.add_func ("/payment/free", paying_nothing_just_downloads);
    Test.add_func ("/widgets/sizes", download_sizes);
    Test.add_func ("/widgets/release", release_notes);
    var family_suite = new TestSuite ("family");
    family_suite.add (new TestCase ("supervised", set_up_services,
        (fixture) => supervised_accounts_ask (), tear_down_services));
    TestSuite.get_root ().add_suite ((owned) family_suite);
    Test.add_func ("/utils", small_helpers);
    var result = Test.run ();
    test_bus.stop ();
    return result;
}

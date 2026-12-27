// The whole program against a throwaway Flatpak installation, a remote built from nothing (make-remote.sh), a private
// bus that doubles as the system bus, a fake mise and a web server on 127.0.0.1. Nothing of the computer is changed.

private string root;
private string web;
private AppCenter.App app;
private Soup.Server server;
private FakeServices services;
private FakeFamily family;
private FakeNotifications notifications;

[DBus (name = "com.oculusdesktop.AppServices.Error")]
public errordomain FakeServiceError {
    NOT_ALLOWED,
    FAILED
}

[DBus (name = "com.oculusdesktop.AppServices")]
public class FakeServices : Object {
    [DBus (visible = false)]
    public bool waiting = false;
    [DBus (visible = false)]
    public string approved = "";

    public void review (string app_id, out string facts, out string[] added, out string[] changed) throws Error {
        facts = """{"digest": "abc", "services": [{"name": "sync", "activation": ["persistent"], "network": false, "system": false}]}""";
        added = {};
        changed = {};
        reviews++;
        if (waiting) {
            added = { "services" };
        }
    }

    /* Refuses with what the service would: a closed password prompt is NOT_ALLOWED */
    [DBus (visible = false)]
    public FakeServiceError? refusal = null;
    [DBus (visible = false)]
    public int reviews = 0;
    /* The Editor's feature, "" for none: "off", "on" or "blocked" */
    [DBus (visible = false)]
    public string feature = "";

    public void approve (string app_id, string digest) throws Error {
        if (refusal != null) {
            throw refusal.copy ();
        }
        approved = app_id + " " + digest;
        waiting = false;
    }

    public string list_features (uint user) throws Error {
        if (feature == "") {
            return "[]";
        }
        return """[{"app": "com.example.Other", "feature": "verify-user", "allowed": false, "blocked": true},
            {"app": "com.example.Editor", "feature": "verify-user", "allowed": %s, "blocked": %s}]""".printf (
            (feature == "on").to_string (), (feature == "blocked").to_string ());
    }

    public void set_feature (string app_id, string name, bool allowed) throws Error {
        if (refusal != null) {
            throw refusal.copy ();
        }
        assert_cmpstr (app_id + " " + name, CompareOperator.EQ, "com.example.Editor verify-user");
        feature = allowed ? "on" : "off";
    }
}

[DBus (name = "com.oculusdesktop.Family1")]
public class FakeFamily : Object {
    public signal void requests_changed ();

    [DBus (visible = false)]
    public bool supervised = false;
    [DBus (visible = false)]
    public string asked = "";
    [DBus (visible = false)]
    public bool refuse = false;

    public bool can_ask () throws Error {
        return supervised;
    }

    public HashTable<string, string> get_age_filter () throws Error {
        var filter = new HashTable<string, string> (str_hash, str_equal);
        filter["violence-fantasy"] = "mild";
        return filter;
    }

    public void ask_install (string app_ref, string remote) throws Error {
        if (refuse) {
            throw new IOError.FAILED ("No parent is linked");
        }
        asked = remote + " " + app_ref;
    }

    public string get_requests () throws Error {
        if (asked == "") {
            return "[]";
        }
        return "[{\"request\": {\"incoming\": false, \"kind\": \"install\", \"detail\": \"%s\", \"state\": \"waiting\"}}]"
            .printf (asked.split (" ")[1]);
    }
}

/* The desktop's notification service, keeping what it was last sent under each ID */
[DBus (name = "org.gtk.Notifications")]
public class FakeNotifications : Object {
    [DBus (visible = false)]
    public HashTable<string, HashTable<string, Variant>> sent =
        new HashTable<string, HashTable<string, Variant>> (str_hash, str_equal);

    public void add_notification (string app_id, string id, HashTable<string, Variant> notification) throws Error {
        sent[id] = notification;
    }

    public void remove_notification (string app_id, string id) throws Error {
        sent.remove (id);
    }
}

private void settle (uint milliseconds = 100) {
    var loop = new MainLoop ();
    Timeout.add (milliseconds, () => {
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();
}

private void until (string what, Condition condition, uint seconds = 30) {
    var end = get_monotonic_time () + seconds * TimeSpan.SECOND;
    while (!condition ()) {
        if (get_monotonic_time () > end) {
            foreach (var window in Gtk.Window.list_toplevels ()) {
                if (window.visible) {
                    printerr ("window %s: %s\n", window.get_type ().name (), texts (window));
                }
            }
            error ("Timed out waiting for %s", what);
        }
        settle (20);
    }
}

private string texts (Gtk.Widget from) {
    var builder = new StringBuilder ();
    var labels = all (from, typeof (Gtk.Label));
    for (int i = 0; i < labels.length; i++) {
        builder.append (((Gtk.Label) labels[i]).label).append ("|");
    }
    return builder.str;
}

private void run (string[] argv) {
    try {
        string errors;
        int status;
        Process.spawn_sync (null, argv, null, SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL, null, null,
                            out errors, out status);
        if (status != 0) {
            error ("%s: %s", string.joinv (" ", argv), errors);
        }
    } catch (SpawnError e) {
        error (e.message);
    }
}

private void publish (bool update = false) {
    string[] argv = { "sh", Environment.get_variable ("SOFTWARE_TEST_REMOTE"), Path.build_filename (root, "repo"),
                      root, web };
    if (update) {
        argv += "update";
    }
    run (argv);
}

private void put_file (string path, string contents) {
    try {
        DirUtils.create_with_parents (Path.get_dirname (path), 0700);
        FileUtils.set_contents (path, contents);
    } catch (FileError e) {
        error (e.message);
    }
}

private unowned AppCenterCore.FlatpakBackend backend () {
    return AppCenterCore.FlatpakBackend.get_default ();
}

private AppCenterCore.Package package (string id) {
    until ("the package " + id, () => backend ().get_package_for_component_id (id) != null);
    return backend ().get_package_for_component_id (id);
}

private AppCenter.MainWindow window () {
    return (AppCenter.MainWindow) app.active_window;
}

private Adw.NavigationView navigation () {
    return (Adw.NavigationView) all (window (), typeof (Adw.NavigationView))[0];
}

private Gtk.Widget page () {
    return navigation ().visible_page;
}

private void home () {
    while (navigation ().pop ()) {
        settle (10);
    }
    settle ();
}

private Gtk.Widget first (Gtk.Widget from, Type type) {
    var found = all (from, type);
    assert_cmpint (found.length, CompareOperator.GT, 0);
    return found[0];
}

private Gtk.Button? find_button (Gtk.Widget from, string label) {
    var buttons = all (from, typeof (Gtk.Button));
    for (int i = 0; i < buttons.length; i++) {
        var button = (Gtk.Button) buttons[i];
        if (button.label == label || button.tooltip_text == label) {
            return button;
        }
    }
    return null;
}

private Gtk.Window? window_of (Type type) {
    foreach (var found in Gtk.Window.list_toplevels ()) {
        if (found.get_type ().is_a (type) && found.visible) {
            return found;
        }
    }
    return null;
}

private Gtk.Window wait_window (Type type) {
    until ("a %s".printf (type.name ()), () => window_of (type) != null);
    return window_of (type);
}

private void answer (Type type, int response) {
    var dialog = wait_window (type);
    ((Gtk.Dialog) dialog).response (response);
    until ("the dialog to close", () => window_of (type) == null);
}

// The app's own button, not one of those listed further down its page
private AppCenter.ActionStack actions_for (Gtk.Widget from, AppCenterCore.Package of) {
    var stacks = all (from, typeof (AppCenter.ActionStack));
    for (int i = 0; i < stacks.length; i++) {
        if (((AppCenter.ActionStack) stacks[i]).package == of) {
            return (AppCenter.ActionStack) stacks[i];
        }
    }
    error ("No button for %s", of.name);
}

// ---- finding apps ----

private void home_page () {
    until ("the apps", () => backend ().get_package_for_component_id ("com.example.Game") != null);
    home ();
    assert_true (page () is AppCenter.Homepage);

    assert_false (package ("com.example.Game").installed);
    assert_true (package ("com.example.Editor").installed);
    assert_cmpstr (package ("com.example.Editor").author, CompareOperator.EQ, "Example Studio");
    assert_true (package ("com.example.Game").is_explicit);
    assert_false (package ("com.example.Editor").is_explicit);
    assert_true (package ("com.example.Editor").is_native);
    assert_true (package ("com.example.Editor").has_multiple_origins);
    assert_cmpstr (package ("com.example.Editor").origin_description, CompareOperator.EQ, "oculus");

    var author = backend ().get_packages_by_author ("Example Studio", 10);
    assert_cmpint (author.size, CompareOperator.EQ, 2);
    assert_cmpint (backend ().get_packages_by_author_id ("org.other", 10).size, CompareOperator.EQ, 1);
    assert_cmpstr (backend ().get_package_for_desktop_id ("com.example.Paint").name, CompareOperator.EQ, "Example Paint");
    assert_nonnull (backend ().get_package_by_uid (package ("com.example.Paint").uid));
}

private Gtk.FlowBoxChild child_saying (Gtk.Widget from, string text) {
    var children = all (from, typeof (Gtk.FlowBoxChild));
    for (int i = 0; i < children.length; i++) {
        if (text in texts (children[i])) {
            return (Gtk.FlowBoxChild) children[i];
        }
    }
    error ("Nothing says %s", text);
}

private void categories () {
    home ();
    var card = child_saying (page (), "Fun & Games");
    ((Gtk.FlowBox) card.parent).child_activated (card);
    until ("the games", () => page () is AppCenter.CategoryView && "Example Game" in texts (page ()));
    assert_false ("Example Paint" in texts (page ()));

    var found = child_saying (page (), "Example Game");
    ((Gtk.FlowBox) found.parent).child_activated (found);
    until ("the game's page", () => page () is AppCenter.Views.AppInfoView);

    home ();
    card = child_saying (page (), "Graphics");
    ((Gtk.FlowBox) card.parent).child_activated (card);
    until ("the graphics apps", () => "Example Paint" in texts (page ()));
}

private void searching () {
    home ();
    app.active_window.activate_action ("win.search", null);
    until ("the search page", () => page () is AppCenter.SearchView);
    var view = page ();
    var entry = (Gtk.SearchEntry) first (view, typeof (Gtk.SearchEntry));
    var grid = (Gtk.GridView) first (view, typeof (Gtk.GridView));

    entry.text = "Ex";
    until ("too short", () => "The search term must be at least 3 characters long." in texts (view));
    entry.text = "Paint";
    until ("the result", () => grid.model.get_n_items () == 1 && "Example Paint" in texts (grid));
    grid.activate (0);
    until ("its page", () => page () is AppCenter.Views.AppInfoView);
    assert_cmpstr (((AppCenter.Views.AppInfoView) page ()).package.name, CompareOperator.EQ, "Example Paint");
    navigation ().pop ();

    // There is nothing to scroll to, and GTK complains if asked to
    var complaints = 0;
    var handler = Log.set_handler ("Gtk", LogLevelFlags.LEVEL_CRITICAL, () => complaints++);
    entry.text = "nothing like this";
    until ("no results", () => grid.model.get_n_items () == 0);
    assert_true ("No Apps Found" in texts (view));
    Log.remove_handler ("Gtk", handler);
    assert_cmpint (complaints, CompareOperator.EQ, 0);

    assert_cmpint (backend ().search_applications ("Shoot", null).size, CompareOperator.EQ, 1);
}

// ---- an app's page ----

private AppCenter.Views.AppInfoView show (string id) {
    home ();
    window ().show_package (package (id));
    until ("the page of " + id, () => page () is AppCenter.Views.AppInfoView);
    return (AppCenter.Views.AppInfoView) page ();
}

private bool says (Gtk.Widget from, string text) {
    return (text + "|") in texts (from);
}

private void content_warnings () {
    var view = show ("com.example.Game");
    until ("the size", () => "Up to " in texts (view));
    foreach (unowned var warning in new string[] {
        "Fantasy Violence", "Illicit Substances", "Sex & Nudity", "Offensive Language", "Gambling", "Multiplayer",
        "Play With a Controller", "Made for Oculus", "Version History…"
    }) {
        if (warning == "Version History…") {
            assert_nonnull (find_button (view, warning));
        } else if (warning != "Made for Oculus") {
            assert_true (says (view, warning));
        }
    }
    assert_false (says (view, "Above Your Age Limit"));
    assert_false (says (view, "Online Interactions"));
}

private void the_editors_page () {
    var view = show ("com.example.Editor");
    foreach (unowned var warning in new string[] { "Online Interactions", "Location Sharing", "Info Sharing",
                                                   "Version 1.0", "Spelling" }) {
        until (warning, () => warning in texts (view));
    }
    assert_true ("Unmoderated Audio, Video, or Text messaging with other people|" in texts (view));
    until ("the screenshots", () => all (view, typeof (AppCenter.Screenshot)).length == 2);
    assert_true (says (view, "Writing"));
    until ("the arrows", () => find_arrow (view, "go-next-symbolic").visible);

    var carousels = all (view, typeof (Adw.Carousel));
    var carousel = (Adw.Carousel) carousels[0];
    // The arrows show before the carousel has been laid out, and until then it has nowhere to scroll to
    until ("the screenshots to be laid out", () => {
        Graphene.Rect bounds;
        return carousel.get_nth_page (1).compute_bounds (carousel, out bounds) && bounds.origin.x > 0;
    });
    find_arrow (view, "go-next-symbolic").clicked ();
    until ("the second screenshot", () => carousel.position == 1);
    until ("no further", () => !find_arrow (view, "go-next-symbolic").sensitive);
    find_arrow (view, "go-previous-symbolic").clicked ();
    until ("the first screenshot", () => carousel.position == 0);

    find_button (view, "Version History…").clicked ();
    var dialog = wait_window (typeof (AppCenter.ReleasesDialog));
    assert_true (says (dialog, "1.0"));
    ((Gtk.Window) dialog).close ();
    settle ();

    // The same app from the other source
    var origins = (Gtk.DropDown) first (view, typeof (Gtk.DropDown));
    assert_cmpuint (origins.model.get_n_items (), CompareOperator.EQ, 2);
    var shown = view.package;
    origins.selected = origins.selected == 0 ? 1 : 0;
    until ("the other source", () => page () != view && page () is AppCenter.Views.AppInfoView);
    assert_true (((AppCenter.Views.AppInfoView) page ()).package != shown);
}

private Gtk.Button find_arrow (Gtk.Widget from, string icon) {
    var buttons = all (from, typeof (Gtk.Button));
    for (int i = 0; i < buttons.length; i++) {
        if (((Gtk.Button) buttons[i]).icon_name == icon && buttons[i].has_css_class ("arrow")) {
            return (Gtk.Button) buttons[i];
        }
    }
    error ("No arrow %s", icon);
}

private void a_screenshot_that_is_gone () {
    var view = show ("com.example.Paint");
    until ("the missing screenshot", () => {
        var stacks = all (view, typeof (Gtk.Stack));
        for (int i = 0; i < stacks.length; i++) {
            var visible = ((Gtk.Stack) stacks[i]).visible_child;
            if (visible is Adw.Clamp && says (visible, "Screenshot Not Available")) {
                return true;
            }
        }
        return false;
    });
    assert_true (says (view, "System Access"));
}

// ---- installing and removing ----

private void install_and_uninstall () {
    var game = package ("com.example.Game");
    var view = show ("com.example.Game");
    var actions = actions_for (view, game);
    until ("the install button", () => actions.action_button.label == "Install");

    var finished = new GenericArray<string> ();
    var handler = backend ().operation_finished.connect ((what, state, failure) => {
        finished.add ("%s %s %s".printf (what.name, state.to_string (), failure == null ? "ok" : failure.message));
    });
    actions.action_button.clicked ();
    until ("the install", () => game.installed && !game.working);
    assert_cmpstr (finished[0], CompareOperator.EQ, "Example Game APP_CENTER_CORE_PACKAGE_STATE_INSTALLING ok");
    assert_true (game.state == AppCenterCore.Package.State.INSTALLED);
    var remove = find_button (view, "Uninstall");
    remove.clicked ();
    until ("the removal", () => !game.installed && !game.working);
    assert_cmpuint (finished.length, CompareOperator.EQ, 2);
    backend ().disconnect (handler);
    until ("the install button again", () => actions.action_button.label == "Install");

    // What is not installed cannot be removed
    var refused = "";
    game.uninstall.begin ((obj, res) => {
        try {
            game.uninstall.end (res);
        } catch (Error e) {
            refused = e.message;
        }
    });
    until ("the refusal", () => refused != "");
    try {
        game.launch ();
        assert_not_reached ();
    } catch (Error e) {
        assert_nonnull (e.message);
    }
}

private void an_authors_app_from_another_source () {
    // Installed from each source in turn, whichever of them would otherwise be listed
    foreach (var source in backend ().get_packages_for_component_id ("com.example.Paint").to_array ()) {
        source.install.begin ();
        until ("the install", () => source.installed && !source.working);

        foreach (var found in backend ().get_packages_by_author_id ("org.other", 10)) {
            assert_true (found == source);
        }
        foreach (var found in backend ().get_packages_by_author ("Other People", 10)) {
            assert_true (found == source);
        }

        source.uninstall.begin ();
        until ("the removal", () => !source.installed && !source.working);
    }
}

private void hiding_an_app () {
    var view = show ("com.example.Game");
    find_button (view, "Hide from Software").clicked ();
    until ("the page to go", () => page () != view);
    assert_true ("com.example.Game" in AppCenter.App.settings.get_strv ("hidden-apps"));
    assert_true (package ("com.example.Game").is_hidden);
    assert_cmpint (backend ().search_applications ("Shoot", null).size, CompareOperator.EQ, 0);
    AppCenter.App.settings.reset ("hidden-apps");
}

private void toasts_and_failures () {
    var game = package ("com.example.Game");
    home ();
    window ().send_toast (game, AppCenterCore.Package.State.INSTALLING);
    until ("the toast", () => says (window (), "“Example Game” has been installed"));
    assert_nonnull (find_button (window (), "Open"));
    // Opening what is not there says why
    ((Granite.Toast) first (window (), typeof (Granite.Toast))).default_action ();
    var dialog = wait_window (typeof (Granite.MessageDialog));
    assert_true ("Failed to launch" in ((Granite.MessageDialog) dialog).primary_text);
    answer (typeof (Granite.MessageDialog), Gtk.ResponseType.CLOSE);
    window ().send_toast (game, AppCenterCore.Package.State.REMOVING);
    until ("the next toast", () => says (window (), "“Example Game” has been uninstalled"));

    backend ().operation_finished (game, AppCenterCore.Package.State.INSTALLING, new IOError.FAILED ("disk gone"));
    wait_window (typeof (InstallFailDialog));
    answer (typeof (InstallFailDialog), Gtk.ResponseType.CLOSE);
    Error in_use = new IOError.FAILED ("still in use");
    backend ().operation_finished (game, AppCenterCore.Package.State.REMOVING, in_use);
    // The dialog only reads it: the caller goes on to throw the same error
    assert_cmpstr (in_use.message, CompareOperator.EQ, "still in use");
    var failed = wait_window (typeof (UninstallFailDialog));
    assert_cmpstr (((UninstallFailDialog) failed).primary_text, CompareOperator.EQ, "Failed to uninstall “Example Game”");
    answer (typeof (UninstallFailDialog), Gtk.ResponseType.CLOSE);
    // Cancelling is not a failure
    backend ().operation_finished (game, AppCenterCore.Package.State.REMOVING, new IOError.CANCELLED ("no"));
    settle ();
    assert_null (window_of (typeof (UninstallFailDialog)));

    var manager = AppCenterCore.UpdateManager.get_default ();
    manager.cache_update_failed (new IOError.FAILED ("No network. "));
    manager.cache_update_failed (new IOError.FAILED ("No network. "));
    var update_failed = wait_window (typeof (UpdateFailDialog));
    ((Gtk.Window) update_failed).close ();
    until ("it to close", () => window_of (typeof (UpdateFailDialog)) == null);
}

private void repairing () {
    var log = Path.build_filename (root, "pkexec.log");
    app.activate_action ("repair", null);
    until ("the repair", () => FileUtils.test (log, FileTest.EXISTS) && !backend ().working);
    settle (300);
    assert_null (window_of (typeof (RepairFailDialog)));

    put_file (Path.build_filename (root, "pkexec.fail"), "");
    app.activate_action ("repair", null);
    wait_window (typeof (RepairFailDialog));
    answer (typeof (RepairFailDialog), Gtk.ResponseType.CLOSE);
    FileUtils.unlink (Path.build_filename (root, "pkexec.fail"));
}

// ---- the installed list and updates ----

private AppCenterCore.UpdateSession session () {
    return AppCenterCore.UpdateManager.get_default ().session;
}

private AppCenterCore.UpdateItem? row_named (string name) {
    for (uint i = 0; i < session ().items.n_items; i++) {
        var item = (AppCenterCore.UpdateItem) session ().items.get_item (i);
        if (item.name == name) {
            return item;
        }
    }
    return null;
}

private void installed_list () {
    home ();
    app.activate_action ("show-updates", null);
    until ("the installed list", () => page () is AppCenter.Views.AppListUpdateView && "Example Editor" in texts (page ()));
    assert_true (says (page (), "Everything Is Up to Date"));

    var list = (Gtk.ListView) first (page (), typeof (Gtk.ListView));
    list.activate (0);
    until ("the app's page", () => page () is AppCenter.Views.AppInfoView);
    navigation ().pop ();

    var rows = all (page (), typeof (AppCenter.Widgets.InstalledPackageRowGrid));
    assert_cmpint (rows.length, CompareOperator.GT, 0);
    find_button (rows[0], "Release notes").clicked ();
    wait_window (typeof (AppCenter.ReleasesDialog)).close ();
    settle ();
}

private void refresh () {
    var done = false;
    AppCenterCore.UpdateManager.get_default ().refresh.begin ((obj, res) => {
        AppCenterCore.UpdateManager.get_default ().refresh.end (res);
        done = true;
    });
    until ("the check", () => done && !AppCenterCore.UpdateManager.get_default ().refreshing);
}

private void updating_apps () {
    publish (true);
    // The app lists are only fetched again once they are an hour old
    run ({ "find", Path.build_filename (root, "flatpak-user", "appstream"), "-name", ".timestamp", "-exec",
           "touch", "-h", "-d", "2 hours ago", "{}", "+" });
    refresh ();
    until ("the updates", () => row_named ("Example Editor") != null);
    var editor = package ("com.example.Editor");
    assert_true (editor.update_available);
    var row = row_named ("Example Editor");
    assert_cmpstr (row.old_version, CompareOperator.EQ, "1.0");
    assert_cmpstr (row.new_version, CompareOperator.EQ, "2.0");
    assert_cmpuint (AppCenterCore.UpdateManager.get_default ().n_updates, CompareOperator.GT, 0);
    assert_true (backend ().updates_size > 0);

    home ();
    app.activate_action ("show-updates", null);
    until ("the rows", () => "1.0 → 2.0" in texts (page ()));
    assert_true ("Available" in texts (page ()));
    var rows = all (page (), typeof (AppCenter.Widgets.UpdateRow));
    for (int i = 0; i < rows.length; i++) {
        if (says (rows[i], "Example Editor")) {
            find_button (rows[i], "What's New").clicked ();
        }
    }
    wait_window (typeof (AppCenter.ReleasesDialog)).close ();
    settle ();

    app.activate_action ("update-all", null);
    until ("the update", () => row.state == AppCenterCore.UpdateItem.State.DONE && !session ().running, 60);
    assert_false (editor.update_available);
    until ("the row to say so", () => "Updated to 2.0" in texts (page ()));
    assert_true (says (page (), "Everything Is Up to Date"));
    session ().clear_finished ();
    assert_null (row_named ("Example Editor"));
}

private void developer_tools () {
    put_file (Path.build_filename (root, "outdated.json"),
              "{\"broken\": {\"current\": \"1\", \"latest\": \"2\"}, \"node\": {\"current\": \"20\", \"latest\": \"22\"}}");
    home ();
    app.activate_action ("show-updates", null);
    refresh ();
    until ("the tools", () => "20 → 22" in texts (page ()));
    assert_true (says (page (), "2 Updates Available"));

    app.activate_action ("update-all", null);
    until ("both to finish", () => !session ().running && row_named ("node").finished && row_named ("broken").finished);
    assert_true (row_named ("node").state == AppCenterCore.UpdateItem.State.DONE);
    assert_true (row_named ("broken").state == AppCenterCore.UpdateItem.State.FAILED);
    assert_cmpstr (row_named ("broken").error_message, CompareOperator.EQ, "no such version");
    until ("the summary", () => says (page (), "1 Update Could Not Be Installed"));
    assert_true (says (page (), "Updated to 22"));
    assert_true (says (page (), "Could not be updated"));
    assert_nonnull (find_button (page (), "Retry"));
    session ().clear_finished ();

    // One that takes long can be left out
    put_file (Path.build_filename (root, "outdated.json"), "{\"slow\": {\"current\": \"1\", \"latest\": \"2\"}}");
    refresh ();
    until ("the slow tool", () => row_named ("slow") != null && find_button (page (), "Update") != null);
    find_button (first (page (), typeof (AppCenter.Widgets.UpdateRow)), "Update").clicked ();
    until ("it to run", () => row_named ("slow").state == AppCenterCore.UpdateItem.State.ACTIVE);
    until ("the row to say so", () => says (page (), "Updating…"));
    find_button (page (), "Skip").clicked ();
    until ("it to stop", () => row_named ("slow").state == AppCenterCore.UpdateItem.State.SKIPPED);
    until ("the row to say so", () => says (page (), "Skipped"));

    find_button (first (page (), typeof (AppCenter.Widgets.UpdateRow)), "Update").clicked ();
    until ("it to run again", () => row_named ("slow").state == AppCenterCore.UpdateItem.State.ACTIVE);
    find_button (page (), "Stop").clicked ();
    until ("all to stop", () => !session ().running);
    assert_true (row_named ("slow").state == AppCenterCore.UpdateItem.State.SKIPPED);

    FileUtils.unlink (Path.build_filename (root, "outdated.json"));
    session ().clear_finished ();
    refresh ();
    assert_null (row_named ("slow"));
}

// ---- links, the desktop's services ----

private void links () {
    home ();
    app.open ({ File.new_for_uri ("appstream://com.example.Paint/") }, "");
    until ("the linked app", () => page () is AppCenter.Views.AppInfoView);
    assert_cmpstr (((AppCenter.Views.AppInfoView) page ()).package.name, CompareOperator.EQ, "Example Paint");

    home ();
    app.open ({ File.new_for_uri ("appstream://com.example.Missing") }, "");
    until ("a search for it", () => page () is AppCenter.SearchView);
    assert_cmpstr (((Gtk.SearchEntry) first (page (), typeof (Gtk.SearchEntry))).text, CompareOperator.EQ,
                   "com.example.Missing");

    home ();
    app.open ({ File.new_for_uri ("type://text/plain") }, "");
    until ("a search for the type", () => page () is AppCenter.SearchView);
    assert_cmpstr (((AppCenter.SearchView) page ()).search_term, CompareOperator.EQ, "text/plain");
    home ();
}

private void the_desktops_services () {
    var provider = new SearchProvider ();
    string[]? found = null;
    provider.get_initial_result_set.begin ({ "Example" }, (obj, res) => {
        try {
            found = provider.get_initial_result_set.end (res);
        } catch (Error e) {
            error (e.message);
        }
    });
    until ("the results", () => found != null);
    assert_true ("com.example.Paint" in found);
    try {
        var metas = provider.get_result_metas ({ "com.example.Paint", "com.example.Missing" });
        assert_cmpint (metas.length, CompareOperator.EQ, 1);
        assert_cmpstr (metas[0]["name"].get_string (), CompareOperator.EQ, "Example Paint");

        provider.activate_result ("com.example.Paint", {}, 0);
        until ("the app's page", () => page () is AppCenter.Views.AppInfoView);
        home ();
        provider.launch_search ({ "draw", "things" }, 0);
        until ("the search", () => page () is AppCenter.SearchView);
        home ();

        var dbus = DBusServer.get_default ();
        assert_true ("com.example.Game" in dbus.search_components ("Shoot"));
        assert_cmpstr (dbus.get_component_from_desktop_id ("com.example.Game.desktop"), CompareOperator.EQ,
                       "com.example.Game");
        assert_cmpstr (dbus.get_component_from_desktop_id ("nothing.desktop"), CompareOperator.EQ, "");

        var game = package ("com.example.Game");
        dbus.install ("com.example.Game");
        until ("the install", () => game.installed && !game.working);
        dbus.uninstall ("com.example.Game");
        answer (typeof (UninstallConfirmDialog), Gtk.ResponseType.CANCEL);
        assert_true (game.installed);
        dbus.uninstall ("com.example.Game");
        answer (typeof (UninstallConfirmDialog), Gtk.ResponseType.ACCEPT);
        until ("the removal", () => !game.installed && !game.working);
        dbus.update ("com.example.Game");

        foreach (unowned var method in new string[] { "install", "update", "uninstall" }) {
            try {
                if (method == "install") {
                    dbus.install ("com.example.Missing");
                } else if (method == "update") {
                    dbus.update ("com.example.Missing");
                } else {
                    dbus.uninstall ("com.example.Missing");
                }
                error ("%s did not refuse", method);
            } catch (IOError e) {
                assert_true ("com.example.Missing" in e.message);
            }
        }
        answer (typeof (UninstallFailDialog), Gtk.ResponseType.CLOSE);
    } catch (Error e) {
        error (e.message);
    }
}

// ---- held back for approval, and supervised accounts ----

private void allowing_more_access () {
    var editor = package ("com.example.Editor");
    services.waiting = true;
    var view = show ("com.example.Editor");
    var actions = actions_for (view, editor);
    until ("the allow button", () => actions.action_button.label == "Allow…");
    actions.action_button.clicked ();
    answer (typeof (AppCenter.ApproveAccessDialog), Gtk.ResponseType.CANCEL);
    assert_cmpstr (services.approved, CompareOperator.EQ, "");
    actions.action_button.clicked ();
    answer (typeof (AppCenter.ApproveAccessDialog), Gtk.ResponseType.ACCEPT);
    until ("the approval", () => services.approved == "com.example.Editor abc");
    assert_true (editor.installed);
}

private void a_supervised_account () {
    family.supervised = true;
    family.requests_changed ();
    until ("supervision", () => AppCenterCore.Family.get_default ().supervised);

    var view = show ("com.example.Game");
    var actions = actions_for (view, package ("com.example.Game"));
    until ("asking", () => actions.action_button.label == "Ask to Install");
    until ("the warnings", () => says (view, "Above Your Age Limit") && says (view, "Can Get Around Website Limits"));

    actions.action_button.clicked ();
    answer (typeof (Granite.MessageDialog), Gtk.ResponseType.CANCEL);
    assert_cmpstr (family.asked, CompareOperator.EQ, "");

    family.refuse = true;
    actions.action_button.clicked ();
    answer (typeof (Granite.MessageDialog), Gtk.ResponseType.ACCEPT);
    var refused = wait_window (typeof (Granite.MessageDialog));
    assert_cmpstr (((Granite.MessageDialog) refused).secondary_text, CompareOperator.EQ, "No parent is linked");
    answer (typeof (Granite.MessageDialog), Gtk.ResponseType.CLOSE);
    family.refuse = false;

    actions.action_button.clicked ();
    answer (typeof (Granite.MessageDialog), Gtk.ResponseType.ACCEPT);
    until ("the request", () => actions.action_button.label == "Asked");
    assert_false (actions.action_button.sensitive);
    assert_true (family.asked.has_prefix ("oculus app/com.example.Game/"));
    assert_false (package ("com.example.Game").installed);

    family.supervised = false;
    family.requests_changed ();
    until ("no supervision", () => actions.action_button.label == "Install");
    assert_false (says (view, "Above Your Age Limit"));
}

// ---- InstallWithAccess, as another program calls it ----

private class Call {
    public string? result = null;
    public Error? error = null;
    public bool done {
        get { return result != null || error != null; }
    }
}

private Call install_with_access (string app_id, string parent_window = "") {
    var call = new Call ();
    try {
        var bus = Bus.get_sync (BusType.SESSION);
        bus.call.begin ("com.oculusdesktop.software", "/com/oculusdesktop/software", "com.oculusdesktop.software",
                        "InstallWithAccess", new Variant ("(ss)", app_id, parent_window), new VariantType ("(s)"),
                        DBusCallFlags.NONE, int.MAX, null, (obj, res) => {
            try {
                call.result = bus.call.end (res).get_child_value (0).get_string ();
            } catch (Error e) {
                call.error = e;
            }
        });
    } catch (Error e) {
        error (e.message);
    }
    return call;
}

private void answers (Call call, string result) {
    until ("the answer " + result, () => call.done);
    if (call.error != null) {
        error (call.error.message);
    }
    assert_cmpstr (call.result, CompareOperator.EQ, result);
}

private void fails (Call call, string saying) {
    until ("the failure", () => call.done);
    assert_true (call.error != null);
    if (!(saying in call.error.message)) {
        error ("%s does not say %s", call.error.message, saying);
    }
}

private void removed (AppCenterCore.Package what) {
    what.uninstall.begin ();
    until ("the removal", () => !what.installed && !what.working);
}

/* Flatpak cannot install while its remote is gone */
private void remote_gone (bool gone) {
    var here = Path.build_filename (root, "repo");
    var away = here + ".away";
    assert_cmpint (FileUtils.rename (gone ? here : away, gone ? away : here), CompareOperator.EQ, 0);
}

private void asked_to_install () {
    var game = package ("com.example.Game");
    assert_false (game.installed);
    // Nothing to allow: installed without asking anything
    answers (install_with_access ("com.example.Game"), "ready");
    assert_true (game.installed);
    assert_null (window_of (typeof (AppCenter.ApproveAccessDialog)));
    // And then at once, whatever the parent window
    answers (install_with_access ("com.example.Game", "x11:1234"), "ready");
    removed (game);

    fails (install_with_access ("com.example.Nothing"), "Failed to find package");
}

private void asked_to_allow () {
    var editor = package ("com.example.Editor");
    assert_true (editor.installed);
    services.waiting = true;

    var call = install_with_access ("com.example.Editor");
    answer (typeof (AppCenter.ApproveAccessDialog), Gtk.ResponseType.CANCEL);
    answers (call, "cancelled");
    assert_cmpstr (services.approved, CompareOperator.EQ, "");

    services.refusal = new FakeServiceError.NOT_ALLOWED ("Not authorized");
    call = install_with_access ("com.example.Editor");
    answer (typeof (AppCenter.ApproveAccessDialog), Gtk.ResponseType.ACCEPT);
    answers (call, "cancelled");

    services.refusal = new FakeServiceError.FAILED ("The app has changed since this was shown");
    call = install_with_access ("com.example.Editor");
    answer (typeof (AppCenter.ApproveAccessDialog), Gtk.ResponseType.ACCEPT);
    fails (call, "The app has changed");
    services.refusal = null;

    // Two requests for one app are asked about once, and both told
    var first = install_with_access ("com.example.Editor");
    wait_window (typeof (AppCenter.ApproveAccessDialog));
    var reviews = services.reviews;
    var second = install_with_access ("com.example.Editor");
    settle (300);
    assert_cmpint (services.reviews, CompareOperator.EQ, reviews);
    answer (typeof (AppCenter.ApproveAccessDialog), Gtk.ResponseType.ACCEPT);
    answers (first, "ready");
    answers (second, "ready");
    assert_cmpstr (services.approved, CompareOperator.EQ, "com.example.Editor abc");
}

private void asked_for_a_feature_turned_off () {
    services.feature = "on";
    answers (install_with_access ("com.example.Editor"), "ready");

    services.feature = "blocked";
    fails (install_with_access ("com.example.Editor"), "An administrator or parent turned this off");

    services.feature = "off";
    services.refusal = new FakeServiceError.NOT_ALLOWED ("Not authorized");
    answers (install_with_access ("com.example.Editor"), "cancelled");
    services.refusal = new FakeServiceError.FAILED ("No such switch");
    fails (install_with_access ("com.example.Editor"), "No such switch");
    assert_cmpstr (services.feature, CompareOperator.EQ, "off");

    services.refusal = null;
    answers (install_with_access ("com.example.Editor"), "ready");
    assert_cmpstr (services.feature, CompareOperator.EQ, "on");
}

private void asked_to_install_what_is_held () {
    var paint = package ("com.example.Paint");
    assert_false (paint.installed);
    remote_gone (true);

    // Not held back: what went wrong is the answer, with no dialog of Software's own
    var call = install_with_access ("com.example.Paint");
    until ("the failure", () => call.done);
    assert_true (call.error != null);
    assert_null (window_of (typeof (InstallFailDialog)));
    assert_false (paint.installed);

    services.waiting = true;
    call = install_with_access ("com.example.Paint");
    answer (typeof (AppCenter.ApproveAccessDialog), Gtk.ResponseType.CANCEL);
    answers (call, "cancelled");
    assert_null (window_of (typeof (InstallFailDialog)));

    call = install_with_access ("com.example.Paint");
    wait_window (typeof (AppCenter.ApproveAccessDialog));
    remote_gone (false);
    answer (typeof (AppCenter.ApproveAccessDialog), Gtk.ResponseType.ACCEPT);
    answers (call, "ready");
    assert_true (paint.installed);
    assert_cmpstr (services.approved, CompareOperator.EQ, "com.example.Paint abc");
    removed (paint);
}

private void asked_on_a_supervised_account () {
    family.supervised = true;
    family.requests_changed ();
    until ("supervision", () => AppCenterCore.Family.get_default ().supervised);

    // Installed, not yet allowed: a parent is asked
    services.waiting = true;
    answers (install_with_access ("com.example.Editor"), "waiting-for-parent");
    assert_true (family.asked.has_prefix ("oculus app/com.example.Editor/"));
    services.waiting = false;
    family.asked = "";
    family.requests_changed ();

    // An app that can get round the website filter says so first
    var call = install_with_access ("com.example.Game");
    answer (typeof (Granite.MessageDialog), Gtk.ResponseType.CANCEL);
    answers (call, "cancelled");
    assert_cmpstr (family.asked, CompareOperator.EQ, "");

    family.refuse = true;
    call = install_with_access ("com.example.Game");
    answer (typeof (Granite.MessageDialog), Gtk.ResponseType.ACCEPT);
    fails (call, "No parent is linked");
    family.refuse = false;

    call = install_with_access ("com.example.Game");
    answer (typeof (Granite.MessageDialog), Gtk.ResponseType.ACCEPT);
    answers (call, "waiting-for-parent");
    assert_true (family.asked.has_prefix ("oculus app/com.example.Game/"));
    assert_false (package ("com.example.Game").installed);

    // Already asked: not asked again
    until ("the request", () => AppCenterCore.Family.get_default ().state_of (
        family.asked.split (" ")[1]) == "waiting");
    answers (install_with_access ("com.example.Game"), "waiting-for-parent");
    assert_null (window_of (typeof (Granite.MessageDialog)));
}

/* A dialog over another program's window, which only a Wayland compositor can name */
private void asked_over_another_window () {
    var toplevel = window ().get_surface () as Gdk.Wayland.Toplevel;
    if (toplevel == null) {
        Test.skip ("needs Wayland");
        return;
    }
    string? handle = null;
    toplevel.export_handle ((obj, exported) => handle = exported);
    until ("the window's handle", () => handle != null);

    services.waiting = true;
    var call = install_with_access ("com.example.Editor", "wayland:" + handle);
    var dialog = wait_window (typeof (AppCenter.ApproveAccessDialog));
    settle (500);
    assert_true (dialog.get_mapped ());
    answer (typeof (AppCenter.ApproveAccessDialog), Gtk.ResponseType.CANCEL);
    answers (call, "cancelled");
    toplevel.unexport_handle ();
}

private void closing_the_window () {
    var closed = window ();
    closed.close ();
    until ("the window to go", () => app.active_window == null);
}

// Runs after the window is closed, which is how the notification is mostly clicked
private void clicking_the_installed_notification () {
    assert_null (app.active_window);
    notifications.sent.remove ("installed");
    backend ().operation_finished (package ("com.example.Editor"), AppCenterCore.Package.State.INSTALLING, null);
    until ("the notification", () => notifications.sent.contains ("installed"));

    var notification = notifications.sent["installed"];
    assert_nonnull (notification["default-action"]);
    var action = notification["default-action"].get_string ();
    assert_true (action.has_prefix ("app."));
    action = action.substring (4);
    assert_true (app.has_action (action));

    var launched = Path.build_filename (root, "launched");
    assert_false (FileUtils.test (launched, FileTest.EXISTS));
    app.activate_action (action, notification["default-action-target"]);
    until ("the app to be launched", () => FileUtils.test (launched, FileTest.EXISTS));
}

private bool start_web_server (out string url) {
    server = (Soup.Server) Object.new (typeof (Soup.Server));
    server.add_handler ("/fetch", (srv, message, path, query) => {
        message.set_status (200, null);
        message.get_response_body ().append_take ("[{\"rating\": 100}, {\"rating\": 60}, {}]".data);
    });
    try {
        server.listen_local (0, Soup.ServerListenOptions.IPV4_ONLY);
    } catch (Error e) {
        error (e.message);
    }
    url = server.get_uris ().data.to_string ().slice (0, -1);
    return true;
}

// Each case starts on the home page with the stand-ins as at first and nothing open over it
private void set_up (void* fixture) {
    services.waiting = false;
    services.approved = "";
    services.refusal = null;
    services.feature = "";
    family.supervised = false;
    family.refuse = false;
    family.asked = "";
    family.requests_changed ();
    FileUtils.unlink (Path.build_filename (root, "pkexec.fail"));
    FileUtils.unlink (Path.build_filename (root, "pkexec.log"));
    FileUtils.unlink (Path.build_filename (root, "outdated.json"));
    AppCenter.App.settings.reset ("hidden-apps");
    home ();
}

private void tear_down (void* fixture) {
    var toplevels = Gtk.Window.list_toplevels ();
    foreach (unowned var toplevel in toplevels) {
        if (toplevel is Gtk.Dialog) {
            ((Gtk.Window) toplevel).destroy ();
        }
    }
    AppCenter.App.settings.reset ("hidden-apps");
    family.supervised = false;
    family.requests_changed ();
    home ();
}

// ---- panel plugins ----

private string omarchy_file (string name) {
    return Path.build_filename (root, "omarchy", name);
}

/* Makes the stand-in refuse one of its commands, or take it again */
private void omarchy_fails (string command, bool fails = true) {
    if (fails) {
        put_file (omarchy_file ("fail-" + command), "");
    } else {
        FileUtils.remove (omarchy_file ("fail-" + command));
    }
}

private void asked_omarchy (string command) {
    until ("omarchy plugin " + command, () => {
        try {
            string log;
            FileUtils.get_contents (omarchy_file ("log"), out log);
            return "plugin %s\n".printf (command) in log;
        } catch (FileError e) {
            return false;
        }
    });
}

/* A plugin's row if it is added, its card in the catalog if not */
private Gtk.Widget? plugin_row (string name) {
    foreach (var type in new Type[] { typeof (Gtk.ListBoxRow), typeof (Gtk.FlowBoxChild) }) {
        var rows = all (page (), type);
        for (int i = 0; i < rows.length; i++) {
            if (name in texts (rows[i])) {
                return (Gtk.Widget) rows[i];
            }
        }
    }
    return null;
}

private Gtk.ToggleButton category_chip (string label) {
    var chips = all (page (), typeof (Gtk.ToggleButton));
    for (int i = 0; i < chips.length; i++) {
        var chip = (Gtk.ToggleButton) chips[i];
        if (chip.label == label) {
            return chip;
        }
    }
    error ("No chip %s", label);
}

private Gtk.Button plugin_button (string name, string label) {
    until ("%s on %s".printf (label, name), () => {
        var row = plugin_row (name);
        return row != null && find_button (row, label) != null && find_button (row, label).sensitive;
    });
    return find_button (plugin_row (name), label);
}

private Gtk.Switch plugin_switch (string name) {
    until ("the row of " + name, () => plugin_row (name) != null);
    return (Gtk.Switch) first (plugin_row (name), typeof (Gtk.Switch));
}

private void dialog_saying (string text, int response) {
    until ("a dialog saying " + text, () => {
        var dialog = window_of (typeof (Granite.MessageDialog));
        return dialog != null && text in texts (dialog);
    });
    answer (typeof (Granite.MessageDialog), response);
}

private void open_panel_plugins () {
    home ();
    find_button (page (), "Panel Plugins").clicked ();
    until ("the plugins page", () => page () is AppCenter.PanelPluginsView);
}

private void panel_plugins () {
    open_panel_plugins ();
    until ("the marketplace", () => plugin_row ("Example Sketch") != null);
    assert_true (plugin_row ("Example Tides") != null);
    assert_true ("Runs without the sandbox" in texts (plugin_row ("Example Moon")) ||
                 "An update wants to: use the network" in texts (plugin_row ("Example Moon")));
    // What is added is not offered again
    assert_null (find_button (plugin_row ("Example Clock"), "Add…"));

    var search = (Gtk.SearchEntry) first (page (), typeof (Gtk.SearchEntry));
    search.text = "nothing like it";
    until ("no match", () => "No plugins match" in texts (page ()) && plugin_row ("Example Tides") == null);
    search.text = "tide";
    until ("the match", () => plugin_row ("Example Tides") != null && plugin_row ("Example Sketch") == null);
    search.text = "";
    until ("everything", () => plugin_row ("Example Sketch") != null);

    // A category, only what is reviewed, and each order
    category_chip ("Hardware").active = true;
    until ("the hardware plugins", () => plugin_row ("Example Tides") != null && plugin_row ("Example Sketch") == null);
    category_chip ("All").active = true;
    var reviewed = (Gtk.CheckButton) first (page (), typeof (Gtk.CheckButton));
    reviewed.active = true;
    until ("the reviewed ones", () => plugin_row ("Example Tides") != null && plugin_row ("Example Sketch") == null);
    reviewed.active = false;
    var order = (Gtk.DropDown) first (page (), typeof (Gtk.DropDown));
    for (uint i = 1; i < 4; i++) {
        order.selected = i;
        settle ();
    }
    order.selected = 0;

    // The catalog is shown a page at a time
    assert_null (plugin_row ("Filler 30"));
    find_button (page (), "Show More").clicked ();
    until ("the rest", () => plugin_row ("Filler 30") != null);

    // A plugin's own page says more about it
    var card = (Gtk.FlowBoxChild) plugin_row ("Example Tides");
    ((Gtk.FlowBox) card.parent).child_activated (card);
    until ("its page", () => page () is AppCenter.PanelPluginDetailsView);
    until ("its facts", () => "1.2.0" in texts (page ()) && "Hardware" in texts (page ()));
    assert_nonnull (find_button (page (), "Add to Panel…"));
    ((Adw.NavigationView) page ().get_ancestor (typeof (Adw.NavigationView))).pop ();
    until ("the catalog again", () => page () is AppCenter.PanelPluginsView);

    plugin_switch ("Example Clock").active = false;
    asked_omarchy ("disable -- example.clock");
    plugin_switch ("Example Moon").active = true;
    asked_omarchy ("enable -- example.moon");
    settle (500);
    // A change that fails leaves the switch as things are
    omarchy_fails ("disable");
    plugin_switch ("Example Clock").active = false;
    dialog_saying ("disable went wrong", Gtk.ResponseType.CLOSE);
    until ("the switch to go back", () => plugin_switch ("Example Clock").active);
    omarchy_fails ("disable", false);

    omarchy_fails ("update");
    plugin_button ("Example Moon", "Allow and Update").clicked ();
    dialog_saying ("update went wrong", Gtk.ResponseType.CLOSE);
    omarchy_fails ("update", false);
    plugin_button ("Example Moon", "Allow and Update").clicked ();
    asked_omarchy ("update --approve -- example.moon");
    settle ();

    omarchy_fails ("remove");
    plugin_button ("Example Clock", "Remove").clicked ();
    dialog_saying ("remove went wrong", Gtk.ResponseType.CLOSE);
    omarchy_fails ("remove", false);
    plugin_button ("Example Clock", "Remove").clicked ();
    asked_omarchy ("remove -- example.clock");
    settle ();

    // Adding shows what is asked for first, and can lift the sandbox
    plugin_button ("Example Tides", "Add…").clicked ();
    var offer = wait_window (typeof (Granite.MessageDialog));
    assert_true ("has reviewed this version" in texts (offer));
    assert_true ("use the network" in texts (offer));
    ((Gtk.CheckButton) first (offer, typeof (Gtk.CheckButton))).active = true;
    answer (typeof (Granite.MessageDialog), Gtk.ResponseType.ACCEPT);
    asked_omarchy ("add --allow={\"network\":true,\"full_access\":true} -- example.tides");

    omarchy_fails ("check");
    plugin_button ("Example Sketch", "Add…").clicked ();
    dialog_saying ("check went wrong", Gtk.ResponseType.CLOSE);
    omarchy_fails ("check", false);

    put_file (omarchy_file ("check.json"), """{"name": "Example Sketch", "needs": [], "wants": {}}""");
    omarchy_fails ("add");
    plugin_button ("Example Sketch", "Add…").clicked ();
    dialog_saying ("has not reviewed", Gtk.ResponseType.ACCEPT);
    dialog_saying ("add went wrong", Gtk.ResponseType.CLOSE);
    omarchy_fails ("add", false);

    // From an address the marketplace does not list
    find_button (page (), "Add from Repository…").clicked ();
    var ask = wait_window (typeof (Granite.MessageDialog));
    ((Gtk.Entry) first (ask, typeof (Gtk.Entry))).text = " https://example.com/plugin.git ";
    answer (typeof (Granite.MessageDialog), Gtk.ResponseType.ACCEPT);
    dialog_saying ("It does not seem to need anything", Gtk.ResponseType.CANCEL);
    asked_omarchy ("check -- https://example.com/plugin.git");

    // The daily check says what is waiting, and nothing once all is current
    refresh ();
    asked_omarchy ("update --json --check");
    settle (300);
    put_file (omarchy_file ("update.json"), """{"example.clock": "current"}""");
    refresh ();
    settle (300);
    omarchy_fails ("update");
    refresh ();
    settle (300);
    omarchy_fails ("update", false);

    omarchy_fails ("list");
    omarchy_fails ("catalog");
    open_panel_plugins ();
    dialog_saying ("list went wrong", Gtk.ResponseType.CLOSE);
    until ("why there is no marketplace", () => "catalog went wrong" in texts (page ()));
    omarchy_fails ("list", false);
    omarchy_fails ("catalog", false);
}

private void add_scenarios () {
    var app_suite = new TestSuite ("app");
    app_suite.add (new TestCase ("home", set_up, (fixture) => home_page (), tear_down));
    app_suite.add (new TestCase ("categories", set_up, (fixture) => categories (), tear_down));
    app_suite.add (new TestCase ("search", set_up, (fixture) => searching (), tear_down));
    app_suite.add (new TestCase ("page-warnings", set_up, (fixture) => content_warnings (), tear_down));
    app_suite.add (new TestCase ("page-editor", set_up, (fixture) => the_editors_page (), tear_down));
    app_suite.add (new TestCase ("page-screenshot-gone", set_up, (fixture) => a_screenshot_that_is_gone (), tear_down));
    app_suite.add (new TestCase ("install", set_up, (fixture) => install_and_uninstall (), tear_down));
    app_suite.add (new TestCase ("author-source", set_up,
        (fixture) => an_authors_app_from_another_source (), tear_down));
    app_suite.add (new TestCase ("hide", set_up, (fixture) => hiding_an_app (), tear_down));
    app_suite.add (new TestCase ("failures", set_up, (fixture) => toasts_and_failures (), tear_down));
    app_suite.add (new TestCase ("repair", set_up, (fixture) => repairing (), tear_down));
    app_suite.add (new TestCase ("installed", set_up, (fixture) => installed_list (), tear_down));
    app_suite.add (new TestCase ("updates", set_up, (fixture) => updating_apps (), tear_down));
    app_suite.add (new TestCase ("developer-tools", set_up, (fixture) => developer_tools (), tear_down));
    app_suite.add (new TestCase ("links", set_up, (fixture) => links (), tear_down));
    app_suite.add (new TestCase ("panel-plugins", set_up, (fixture) => panel_plugins (), tear_down));
    app_suite.add (new TestCase ("desktop-services", set_up, (fixture) => the_desktops_services (), tear_down));
    app_suite.add (new TestCase ("allow", set_up, (fixture) => allowing_more_access (), tear_down));
    app_suite.add (new TestCase ("supervised", set_up, (fixture) => a_supervised_account (), tear_down));
    app_suite.add (new TestCase ("request-install", set_up, (fixture) => asked_to_install (), tear_down));
    app_suite.add (new TestCase ("request-allow", set_up, (fixture) => asked_to_allow (), tear_down));
    app_suite.add (new TestCase ("request-feature", set_up,
        (fixture) => asked_for_a_feature_turned_off (), tear_down));
    app_suite.add (new TestCase ("request-held", set_up, (fixture) => asked_to_install_what_is_held (), tear_down));
    app_suite.add (new TestCase ("request-supervised", set_up,
        (fixture) => asked_on_a_supervised_account (), tear_down));
    app_suite.add (new TestCase ("request-parent-window", set_up,
        (fixture) => asked_over_another_window (), tear_down));
    TestSuite.get_root ().add_suite ((owned) app_suite);
    // Last: it closes the window the others use
    Test.add_func ("/app/close", closing_the_window);
    Test.add_func ("/app/installed-notification", clicking_the_installed_notification);
}

private void prepare () {
    try {
        root = DirUtils.make_tmp ("software-app-test-XXXXXX");
    } catch (FileError e) {
        error (e.message);
    }
    foreach (unowned var name in new string[] { "home", "config", "data", "cache", "flatpak-user", "flatpak-system",
                                                "flatpak-config", "bin" }) {
        DirUtils.create (Path.build_filename (root, name), 0700);
    }
    Environment.set_variable ("HOME", Path.build_filename (root, "home"), true);
    Environment.set_variable ("XDG_CONFIG_HOME", Path.build_filename (root, "config"), true);
    Environment.set_variable ("XDG_DATA_HOME", Path.build_filename (root, "data"), true);
    Environment.set_variable ("XDG_CACHE_HOME", Path.build_filename (root, "cache"), true);
    Environment.set_variable ("FLATPAK_USER_DIR", Path.build_filename (root, "flatpak-user"), true);
    Environment.set_variable ("FLATPAK_SYSTEM_DIR", Path.build_filename (root, "flatpak-system"), true);
    Environment.set_variable ("FLATPAK_CONFIG_DIR", Path.build_filename (root, "flatpak-config"), true);
    Environment.set_variable ("XDG_DATA_DIRS", "%s:/usr/local/share:/usr/share".printf (
        Path.build_filename (root, "flatpak-user", "exports", "share")), true);
    Environment.set_variable ("GIO_USE_NETWORK_MONITOR", "base", true);
    Environment.set_variable ("GIO_USE_PROXY_RESOLVER", "dummy", true);
    Environment.set_variable ("GIO_USE_VFS", "local", true);

    // Stand-ins for mise and for running the repair as root
    put_file (Path.build_filename (root, "bin", "mise"), """#!/bin/sh
list='%s/outdated.json'
if [ "$1" = outdated ]; then
    cat "$list" 2>/dev/null || echo '{}'
    exit
fi
case "$4" in
    broken) echo 'no such version' >&2; exit 1 ;;
    slow) exec sleep 60 ;;
esac
sed -i "s/\"$4\": {[^}]*}, *//; s/,* *\"$4\": {[^}]*}//" "$list"
""".printf (root));
    put_file (Path.build_filename (root, "bin", "pkexec"),
              "#!/bin/sh\necho \"$@\" >> '%s/pkexec.log'\n[ ! -e '%s/pkexec.fail' ]\n".printf (root, root));
    FileUtils.chmod (Path.build_filename (root, "bin", "mise"), 0700);
    FileUtils.chmod (Path.build_filename (root, "bin", "pkexec"), 0700);
    // Stand-in for the command of oculus-panel-omarchy: what it prints is in files, and so is what it was asked
    DirUtils.create (Path.build_filename (root, "omarchy"), 0700);
    put_file (Path.build_filename (root, "bin", "omarchy"), """#!/bin/sh
dir='%s/omarchy'
echo "$*" >> "$dir/log"
if [ -e "$dir/fail-$2" ]; then
    echo "omarchy: $2 went wrong" >&2
    exit 1
fi
case "$2" in
    catalog|list|check) cat "$dir/$2.json" ;;
    update) if [ "$3" = --json ]; then cat "$dir/update.json"; fi ;;
esac
""".printf (root));
    put_file (omarchy_file ("catalog.json"), """[
        {"id": "example.clock", "name": "Example Clock", "description": "Tells the time", "author": "Ann"},
        {"id": "example.tides", "name": "Example Tides", "description": "High and low water", "author": "Ann",
         "license": "MIT", "repo": "https://example.com/tides", "preview": "https://127.0.0.1:1/tides.png",
         "commit": "abc", "verified_commit": "abc", "copies": 5, "hearts": 2, "stars": 3, "category": "Hardware",
         "tags": ["sea"], "version": "1.2.0", "added": "2026-08-01", "updated": "2026-09-01T10:00:00Z",
         "image": "https://127.0.0.1:1/tides.png", "second_image": "https://127.0.0.1:1/more.png"},
        {"id": "example.sketch", "name": "Example Sketch", "description": "Draws", "author": "Bo"}
        %s
    ]""".printf (fillers ()));
    put_file (omarchy_file ("list.json"), """[
        {"id": "example.clock", "name": "Example Clock", "description": "Tells the time", "enabled": true,
         "allowed": {}},
        {"id": "example.moon", "name": "Example Moon", "description": "Phases", "enabled": false,
         "allowed": {"full_access": true}, "held_needs": ["use the network"]}
    ]""");
    put_file (omarchy_file ("check.json"), """{"name": "Example Tides", "verified": true,
        "needs": ["use the network"], "wants": {"network": true}}""");
    put_file (omarchy_file ("update.json"),
              """{"example.clock": "updated", "example.moon": "held", "example.gone": "failed: no repository"}""");
    FileUtils.chmod (Path.build_filename (root, "bin", "omarchy"), 0700);
    Environment.set_variable ("PATH", "%s:%s".printf (Path.build_filename (root, "bin"),
                                                      Environment.get_variable ("PATH")), true);

    // Stands in for the installed Editor, to see that it was launched: this folder comes before Flatpak's export
    DirUtils.create_with_parents (Path.build_filename (root, "data", "applications"), 0700);
    put_file (Path.build_filename (root, "data", "applications", "com.example.Editor.desktop"),
              "[Desktop Entry]\nType=Application\nName=Example Editor\nExec=touch %s/launched\n".printf (root));

    var shots = Path.build_filename (root, "shots");
    DirUtils.create (shots, 0700);
    web = File.new_for_path (shots).get_uri ();
}

/* Enough plugins for a second page of the catalog */
private string fillers () {
    var result = new StringBuilder ();
    for (int i = 1; i <= 30; i++) {
        result.append_printf (
            ",{\"id\": \"example.filler%d\", \"name\": \"Filler %d\", \"author\": \"Cy\"}", i, i
        );
    }
    return result.str;
}

private void make_screenshots () {
    var pixels = new uint8[64 * 40 * 3];
    var texture = new Gdk.MemoryTexture (64, 40, Gdk.MemoryFormat.R8G8B8, new Bytes (pixels), 64 * 3);
    foreach (unowned var name in new string[] { "one.png", "two.png" }) {
        assert_true (texture.save_to_png (Path.build_filename (root, "shots", name)));
    }
}

private void remove_tree (string path) {
    run ({ "rm", "-rf", path });
}

public static int main (string[] args) {
    if (Environment.find_program_in_path ("flatpak") == null) {
        return 77;
    }
    prepare ();
    if (!start_display_and_bus ()) {
        remove_tree (root);
        return 77;
    }
    // Nothing may reach the real system bus
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", test_bus.get_bus_address (), true);
    Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR);

    // Scrolling and page changes happen at once
    Gtk.Settings.get_default ().gtk_enable_animations = false;
    make_screenshots ();
    publish ();
    var repo = File.new_for_path (Path.build_filename (root, "repo")).get_uri ();
    foreach (unowned var remote in new string[] { "oculus", "elsewhere" }) {
        run ({ "flatpak", "--user", "remote-add", "--no-gpg-verify", remote, repo });
    }
    run ({ "flatpak", "--user", "remote-modify", "--prio=5", "oculus" });
    run ({ "flatpak", "--user", "install", "--noninteractive", "oculus", "com.example.Editor" });

    string url;
    start_web_server (out url);
    Environment.set_variable ("OCULUS_SOFTWARE_REVIEW_SERVER", url, true);

    try {
        var bus = Bus.get_sync (BusType.SYSTEM);
        bus.exit_on_close = false;
        Bus.get_sync (BusType.SESSION).exit_on_close = false;
        // Owned before the program sends its first notification, which is when GLib picks who to send to
        notifications = new FakeNotifications ();
        var session = Bus.get_sync (BusType.SESSION);
        session.register_object ("/org/gtk/Notifications", notifications);
        session.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                           new Variant ("(su)", "org.gtk.Notifications", 0), null, DBusCallFlags.NONE, -1);
        services = new FakeServices ();
        family = new FakeFamily ();
        bus.register_object ("/com/oculusdesktop/AppServices", services);
        bus.register_object ("/com/oculusdesktop/Family1", family);
        foreach (unowned var name in new string[] { "com.oculusdesktop.AppServices", "com.oculusdesktop.Family1" }) {
            var owned = false;
            Bus.own_name_on_connection (bus, name, BusNameOwnerFlags.NONE, () => owned = true);
            until (name, () => owned);
        }

        AppCenter.App.settings = new GLib.Settings ("io.elementary.appcenter.settings");
        AppCenter.App.settings.set_int64 ("last-refresh-time", new DateTime.now_utc ().to_unix ());
        AppCenter.App.settings.set_boolean ("automatic-updates", false);
        app = new AppCenter.App ();
        app.register ();
        app.activate ();
    } catch (Error e) {
        error (e.message);
    }

    add_scenarios ();
    var result = Test.run ();
    remove_tree (root);
    return result;
}

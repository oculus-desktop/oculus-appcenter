/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* One app or developer tool in the updates list. Its height never changes: status and progress take the line under the name. */
public class AppCenter.Widgets.UpdateRow : Granite.Bin {
    private AppCenterCore.UpdateItem? item;
    private ulong item_handler;
    private ulong session_handler;

    private uint pulse_id;

    private AppIcon app_icon;
    private Gtk.Image tool_icon;
    private Gtk.Label name_label;
    private Gtk.Label status_label;
    private Gtk.ProgressBar progress_bar;
    private Gtk.Button details_button;
    private Gtk.Button release_button;
    private Gtk.Button action_button;
    private Gtk.Stack end_stack;

    public UpdateRow (Gtk.SizeGroup button_group) {
        button_group.add_widget (end_stack);
    }

    construct {
        app_icon = new AppIcon (48);
        tool_icon = new Gtk.Image.from_icon_name ("utilities-terminal") {
            pixel_size = 48,
            valign = START,
            visible = false
        };

        // Granite's H3 heading size. HeaderLabel itself is indented inside a list, where it heads a section.
        name_label = new Gtk.Label (null) {
            ellipsize = END,
            xalign = 0
        };
        name_label.add_css_class (Granite.HeaderLabel.Size.H3.to_string ());

        progress_bar = new Gtk.ProgressBar () {
            valign = CENTER,
            width_request = 168,
            margin_end = 12,
            visible = false
        };

        status_label = new Gtk.Label (null) {
            ellipsize = END,
            xalign = 0
        };
        status_label.add_css_class (Granite.CssClass.SMALL);
        status_label.add_css_class ("numeric");

        details_button = new Gtk.Button.with_label (_("Details")) {
            has_frame = false,
            margin_start = 6,
            visible = false
        };
        details_button.add_css_class (Granite.CssClass.SMALL);
        details_button.add_css_class (Granite.CssClass.ACCENT);

        var status_box = new Gtk.Box (HORIZONTAL, 0) {
            height_request = 24
        };
        status_box.append (progress_bar);
        status_box.append (status_label);
        status_box.append (details_button);

        var text_box = new Gtk.Box (VERTICAL, 0) {
            hexpand = true,
            valign = CENTER
        };
        text_box.append (name_label);
        text_box.append (status_box);

        release_button = new Gtk.Button.from_icon_name ("view-reader-symbolic") {
            tooltip_text = _("What's New"),
            valign = CENTER
        };

        action_button = new Gtk.Button () {
            valign = CENTER
        };

        var done_box = new Granite.Box (HORIZONTAL, HALF) {
            halign = CENTER
        };
        done_box.append (new Gtk.Image.from_icon_name ("process-completed-symbolic"));
        done_box.append (new Gtk.Label (_("Done")));
        done_box.add_css_class (Granite.CssClass.SUCCESS);

        end_stack = new Gtk.Stack () {
            valign = CENTER
        };
        end_stack.add_named (action_button, "button");
        end_stack.add_named (done_box, "done");
        end_stack.add_named (new Gtk.Box (HORIZONTAL, 0), "none");

        // The same margins as the installed rows below
        var box = new Granite.Box (HORIZONTAL, SINGLE) {
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 12,
            margin_end = 12
        };
        box.append (app_icon);
        box.append (tool_icon);
        box.append (text_box);
        box.append (release_button);
        box.append (end_stack);

        child = box;

        release_button.clicked.connect (() => {
            var dialog = new ReleasesDialog (item.package) {
                transient_for = (Gtk.Window) get_root ()
            };
            dialog.present ();
        });

        details_button.clicked.connect (() => {
            var dialog = new UpgradeFailDialog (item.package, item.error_message ?? "") {
                modal = true,
                transient_for = (Gtk.Window) get_root ()
            };
            dialog.present ();
        });

        action_button.clicked.connect (() => on_action.begin ());
    }

    public void bind (AppCenterCore.UpdateItem new_item) {
        unbind ();
        item = new_item;
        app_icon.visible = !item.is_tool;
        tool_icon.visible = item.is_tool;
        if (!item.is_tool) {
            app_icon.package = item.package;
        }
        name_label.label = item.is_components ? _("App Components") : item.name;
        item_handler = item.notify.connect (() => update ());
        session_handler = AppCenterCore.UpdateManager.get_default ().session.changed.connect (update);
        update ();
    }

    public void unbind () {
        if (item != null) {
            item.disconnect (item_handler);
            AppCenterCore.UpdateManager.get_default ().session.disconnect (session_handler);
            item = null;
        }
        pulse (false);
    }

    /* For work that does not say how far along it is */
    private void pulse (bool on) {
        if (on && pulse_id == 0) {
            pulse_id = Timeout.add (100, () => {
                progress_bar.pulse ();
                return Source.CONTINUE;
            });
        } else if (!on && pulse_id != 0) {
            Source.remove (pulse_id);
            pulse_id = 0;
        }
    }

    private void update () {
        unowned var session = AppCenterCore.UpdateManager.get_default ().session;

        var button_label = "";
        var page = "button";
        var status = "";
        var error = false;

        if (item.is_tool) {
            update_tool ();
            return;
        }

        switch (item.state) {
            case READY:
                status = idle_status ();
                button_label = _("Update");
                // New runtimes arrive with the apps that need them
                if (item.is_components && !item.package.update_available) {
                    page = "none";
                }
                break;
            case WAITING:
                status = item.size > 0 ? _("Waiting · %s").printf (GLib.format_size (item.size)) : _("Waiting");
                button_label = _("Skip");
                if (item.is_components && !item.package.update_available) {
                    page = "none";
                }
                break;
            case ACTIVE:
                if (item.package.change_information.status == CANCELLED) {
                    status = _("Stopping…");
                } else if (item.downloaded > 0) {
                    status = _("Downloading · %s").printf (GLib.format_size (item.downloaded));
                } else if (!item.is_components && session.fetching_components) {
                    status = _("Waiting for app components");
                } else {
                    status = _("Starting…");
                }
                button_label = _("Skip");
                if (item.package.change_information.status == CANCELLED ||
                    session.current != item && item.is_components) {
                    page = "none";
                }
                break;
            case DONE:
                status = item.new_version != null && !item.is_components ?
                    _("Updated to %s").printf (item.new_version) : _("Updated");
                page = "done";
                break;
            case SKIPPED:
                status = _("Skipped");
                button_label = _("Update");
                if (item.is_components && !item.package.update_available) {
                    page = "none";
                }
                break;
            case FAILED:
                status = short_error (item.error_message);
                error = true;
                button_label = _("Retry");
                break;
            case HELD:
                status = _("Asks for more access");
                button_label = _("Review…");
                break;
        }

        show_status (status, error);

        progress_bar.visible = item.state == ACTIVE;
        progress_bar.fraction = item.fraction;
        details_button.visible = item.state == FAILED;

        action_button.label = button_label;
        end_stack.visible_child_name = page;

        release_button.visible = !item.is_components && item.package.get_newest_release () != null;
    }

    private void show_status (string status, bool error) {
        status_label.label = status;
        status_label.tooltip_text = error ? item.error_message : null;
        if (error) {
            status_label.add_css_class (Granite.CssClass.ERROR);
            status_label.remove_css_class (Granite.CssClass.DIM);
        } else {
            status_label.add_css_class (Granite.CssClass.DIM);
            status_label.remove_css_class (Granite.CssClass.ERROR);
        }
    }

    private void update_tool () {
        var button_label = "";
        var page = "button";
        var status = "";
        var error = false;

        switch (item.state) {
            case READY:
                status = "%s · %s → %s".printf (_("Developer tool"), item.old_version, item.new_version);
                button_label = _("Update");
                break;
            case WAITING:
                status = _("Waiting");
                button_label = _("Skip");
                break;
            case ACTIVE:
                var stopping = item.cancellable.is_cancelled ();
                status = stopping ? _("Stopping…") : _("Updating…");
                button_label = _("Skip");
                if (stopping) {
                    page = "none";
                }
                break;
            case DONE:
                status = _("Updated to %s").printf (item.new_version);
                page = "done";
                break;
            case SKIPPED:
                status = _("Skipped");
                button_label = _("Update");
                break;
            case FAILED:
                status = short_error (item.error_message);
                error = true;
                button_label = _("Retry");
                break;
            default:
                break;
        }

        show_status (status, error);
        progress_bar.visible = item.state == ACTIVE;
        pulse (item.state == ACTIVE);
        details_button.visible = false;
        release_button.visible = false;
        action_button.label = button_label;
        end_stack.visible_child_name = page;
    }

    private string idle_status () {
        string[] parts = {};
        if (!item.is_components && item.new_version != null) {
            if (item.old_version != null && item.old_version != item.new_version) {
                parts += "%s → %s".printf (item.old_version, item.new_version);
            } else {
                parts += item.new_version;
            }
        }
        if (item.size > 0) {
            parts += GLib.format_size (item.size);
        }
        return string.joinv (" · ", parts);
    }

    private static string short_error (string? message) {
        if (message == null) {
            return _("Could not be updated");
        }

        if ("No space left" in message || "min-free-space" in message) {
            return _("Not enough disk space");
        }

        return _("Could not be updated");
    }

    private async void on_action () {
        var manager = AppCenterCore.UpdateManager.get_default ();
        var clicked = item;

        switch (clicked.state) {
            case WAITING:
            case ACTIVE:
                manager.session.skip (clicked);
                break;
            case HELD:
                if (yield AppCenter.ApproveAccessDialog.offer (clicked.package, (Gtk.Window) get_root ())) {
                    yield manager.session.run_one (clicked);
                }
                break;
            default:
                yield manager.session.run_one (clicked);
                break;
        }
    }
}

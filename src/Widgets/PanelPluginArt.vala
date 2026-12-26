/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/*
 * A plugin's screenshot on a backdrop in its category's colour. The frame has the size it is given: the picture lies
 * over it, so a large image never makes the page larger. Without a screenshot, the backdrop shows the plugin's initials.
 */
public class AppCenter.Widgets.PanelPluginArt : Granite.Bin {
    private static Soup.Session session;
    private static HashTable<string, Gdk.Texture> cache;

    private Gtk.Picture picture;
    private Gtk.Label placeholder;

    public PanelPluginArt (string url, string name, string category, int height) {
        add_css_class ("plugin-art");
        add_css_class (category_class (category));
        overflow = HIDDEN;

        placeholder = new Gtk.Label (initials (name));
        placeholder.add_css_class ("plugin-initials");

        picture = new Gtk.Picture () {
            content_fit = CONTAIN,
            can_shrink = true,
            margin_top = 12,
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12
        };

        var overlay = new Gtk.Overlay () {
            child = new Gtk.Box (VERTICAL, 0) { height_request = height }
        };
        overlay.add_overlay (placeholder);
        overlay.add_overlay (picture);
        child = overlay;

        if (url.has_prefix ("https://")) {
            load.begin (url);
        }
    }

    /* The first letters of the name's first two words */
    private static string initials (string name) {
        var result = "";
        foreach (unowned var word in name.split_set (" -_.:")) {
            if (result.char_count () < 2 && word.get_char (0).isalnum ()) {
                result += word.get_char (0).toupper ().to_string ();
            }
        }
        return result;
    }

    /* The style class that gives a category its colour */
    public static string category_class (string category) {
        return "category-" + category.down ().replace (" ", "-");
    }

    private async void load (string url) {
        if (cache == null) {
            cache = new HashTable<string, Gdk.Texture> (str_hash, str_equal);
            session = new Soup.Session ();
        }

        var texture = cache[url];
        if (texture == null) {
            try {
                var message = new Soup.Message ("GET", url);
                var bytes = yield session.send_and_read_async (message, Priority.DEFAULT, null);
                // Decoded in another thread: a page of screenshots would otherwise freeze the window
                var pixbuf = yield new Gdk.Pixbuf.from_stream_async (new MemoryInputStream.from_bytes (bytes));
                texture = new Gdk.MemoryTexture (pixbuf.width, pixbuf.height,
                                                 pixbuf.has_alpha ? Gdk.MemoryFormat.R8G8B8A8 : Gdk.MemoryFormat.R8G8B8,
                                                 pixbuf.read_pixel_bytes (), pixbuf.rowstride);
                cache[url] = texture;
            } catch (Error e) {
                // The screenshot is extra
                debug ("No screenshot: %s", e.message);
                return;
            }
        }

        picture.paintable = texture;
        placeholder.visible = false;
    }
}

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* What an install or update has to download, ref by ref. Several apps can need the same runtime, so totals are only
 * ever taken over a plan, where each ref appears once. */
public class AppCenterCore.DownloadPlan : Object {
    public class Item {
        public string key;
        public uint64 size;
        /* Not part of the app itself: a runtime or an extension that other apps can use too */
        public bool shared;

        public Item (string key, uint64 size, bool shared) {
            this.key = key;
            this.size = size;
            this.shared = shared;
        }
    }

    private Gee.HashMap<string, Item> items = new Gee.HashMap<string, Item> ();

    public static string key_for (bool system, string flatpak_ref) {
        return "%s/%s".printf (system ? "system" : "user", flatpak_ref);
    }

    /* Whether flatpak_ref ("kind/name/arch/branch") belongs to the app app_ref: the app and its .Locale and the like */
    public static bool is_own_ref (string flatpak_ref, string app_ref) {
        var ref_parts = flatpak_ref.split ("/");
        var app_parts = app_ref.split ("/");
        if (ref_parts.length != 4 || app_parts.length != 4 || app_parts[0] != "app") {
            return false;
        }

        if (ref_parts[0] == "app") {
            return ref_parts[1] == app_parts[1];
        }

        return ref_parts[1].has_prefix (app_parts[1] + ".");
    }

    public void add (string key, uint64 size, bool shared) {
        var item = items[key];
        if (item == null) {
            items[key] = new Item (key, size, shared);
        } else {
            item.size = uint64.max (item.size, size);
            item.shared = item.shared && shared;
        }
    }

    public void merge (DownloadPlan other) {
        foreach (var item in other.items.values) {
            add (item.key, item.size, item.shared);
        }
    }

    public void remove (string key) {
        items.unset (key);
    }

    public Item? lookup (string key) {
        return items[key];
    }

    public Gee.Collection<Item> get_items () {
        return items.values;
    }

    public uint64 own_size {
        get {
            return sum (false);
        }
    }

    public uint64 shared_size {
        get {
            return sum (true);
        }
    }

    public uint64 total_size {
        get {
            return sum (false) + sum (true);
        }
    }

    private uint64 sum (bool shared) {
        uint64 size = 0;
        foreach (var item in items.values) {
            if (item.shared == shared) {
                size += item.size;
            }
        }
        return size;
    }
}

/* Progress through a set of refs, weighted by size. Flatpak reports each operation on its own, and one update can take
 * several transactions; this turns that into a single fraction that only goes forward. */
public class AppCenterCore.ProgressTracker : Object {
    private class Entry {
        public uint64 size;
        public double fraction;
    }

    private Gee.HashMap<string, Entry> entries = new Gee.HashMap<string, Entry> ();
    private double highest = 0.0;

    public void expect (string key, uint64 size) {
        var entry = entries[key];
        if (entry == null) {
            entry = new Entry ();
            entries[key] = entry;
        }
        /* A ref with no size still has to count for something, or it would be done before it started */
        entry.size = uint64.max (entry.size, uint64.max (size, 1));
    }

    public void report (string key, double fraction) {
        var entry = entries[key];
        if (entry != null) {
            entry.fraction = double.max (entry.fraction, fraction.clamp (0.0, 1.0));
        }
    }

    /* Drops work that will not happen (skipped or failed). What was finished stays. */
    public void forget (string key) {
        var entry = entries[key];
        if (entry != null && entry.fraction < 1.0) {
            entries.unset (key);
        }
    }

    public double fraction_of (string key) {
        var entry = entries[key];
        return entry == null ? 0.0 : entry.fraction;
    }

    public double fraction {
        get {
            double done = 0, total = 0;
            foreach (var entry in entries.values) {
                done += entry.fraction * entry.size;
                total += entry.size;
            }

            if (total > 0) {
                highest = double.max (highest, done / total);
            }
            return highest;
        }
    }
}

/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/* Apart from the rest, so that the tests can compile it */
public static int main (string[] args) {
    var application = new AppCenter.App ();
    return application.run (args);
}

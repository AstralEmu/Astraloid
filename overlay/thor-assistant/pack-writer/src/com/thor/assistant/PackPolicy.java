// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.util.regex.Pattern;

/** The destinations the pack writer touches on behalf of one app. */
final class PackPolicy {

    private static final Pattern PACKAGE = Pattern.compile("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)+");

    static void check(String app, String dest) throws PackManifest.Invalid {
        if (app == null || !PACKAGE.matcher(app).matches()) {
            throw new PackManifest.Invalid("not a package id: " + app);
        }
        if (dest == null) throw new PackManifest.Invalid("no destination");
        PackManifest.checkRelative(dest, "destination");
        String[] parts = dest.split("/");
        // Shared storage ignores case: "android/data" is the same directory.
        if (!parts[0].equalsIgnoreCase("Android")) return;
        boolean own = parts.length > 3 && parts[0].equals("Android")
            && (parts[1].equals("data") || parts[1].equals("media") || parts[1].equals("obb"))
            && parts[2].equals(app);
        if (!own) throw new PackManifest.Invalid(dest + " is not a directory of " + app);
    }
}

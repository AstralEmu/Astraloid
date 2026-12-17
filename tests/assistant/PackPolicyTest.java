// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

/** What the pack writer accepts to touch for one app. */
public final class PackPolicyTest {
    public static void main(String[] args) throws Exception {
        String app = "org.example.app";
        for (String ok : new String[] {"Android/data/org.example.app/files/a.json",
                "Android/media/org.example.app/a", "RetroArch/config/retroarch.cfg"}) {
            PackPolicy.check(app, ok);
        }
        for (String bad : new String[] {"Android/data/org.other/a", "android/data/org.other/a",
                "ANDROID/obb/org.other/a", "Android/data", "Android/data/org.example.app",
                "Android/other/org.example.app/a", "../a", "/etc/a", "a//b"}) {
            refused(app, bad);
        }
        refused("../x", "a");
        refused("", "a");
    }

    private static void refused(String app, String dest) {
        try {
            PackPolicy.check(app, dest);
        } catch (PackManifest.Invalid expected) {
            return;
        }
        throw new AssertionError("accepted " + app + " " + dest);
    }
}

// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.io.File;
import java.nio.file.Files;

/** Mapping profiles (tk-bdf9b4): the validated one stays active, rename, delete. */
public class LayoutProfilesTest {
    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
    }

    private static void put(File dir, String key, String body) throws Exception {
        Files.writeString(new File(dir, key + ".json").toPath(), body);
    }

    public static void main(String[] args) throws Exception {
        File dir = Files.createTempDirectory("profiles").toFile();
        LayoutProfiles p = new LayoutProfiles(dir);
        put(dir, "game", "base");
        put(dir, "game--a", "A");
        put(dir, "game--b", "B");

        check("default".equals(p.active("game")), "no pointer means default");
        check(p.setActive("game", "a"), "activate a");
        // A new instance is what an editor reopen or a reboot sees.
        p = new LayoutProfiles(dir);
        check("a".equals(p.active("game")), "the active profile persists");
        check("A".equals(p.readActive("game")), "the engine reads the active profile");

        check(!p.rename("game", "default", "c"), "default cannot be renamed");
        check(!p.rename("game", "a", "default"), "nothing can take the default name");
        check(!p.rename("game", "a", "b"), "rename never overwrites a profile");
        check(!p.rename("game", "a", "../x"), "no path traversal");
        check(!p.rename("game", "a", "  "), "no blank name");
        check(!p.rename("game", "a", "q\"q"), "no quote: names are JSON keys");
        check(!p.rename("game", "missing", "c"), "unknown source");
        check(p.rename("game", "a", "Course \u00e9t\u00e9"), "rename the active profile");
        check("Course \u00e9t\u00e9".equals(p.active("game")), "the pointer follows a rename");
        check("A".equals(p.readActive("game")), "content follows a rename");

        check(p.delete("game", "b"), "delete an inactive profile");
        check("Course \u00e9t\u00e9".equals(p.active("game")), "the active one is untouched");
        check(p.delete("game", "Course \u00e9t\u00e9"), "delete the active profile");
        check("default".equals(p.active("game")), "deleting the active one falls back");
        check("base".equals(p.readActive("game")), "default content survives");
        check(!new File(dir, "game.slot").exists(), "no dangling pointer");

        // Default is the fallback: deleting it only clears its mappings.
        check(p.delete("game", "default"), "reset default");
        check(p.readActive("game") == null, "default is now empty");
        check("default".equals(p.active("game")), "default still exists");
        check(p.delete("game", "default"), "reset of an empty default is harmless");
        check(!p.delete("game", "../x"), "no path traversal on delete");
        check(!p.setActive("game", "../x"), "no path traversal on activate");
        System.out.println("layout profiles: ok");
    }
}

// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.regex.Pattern;

/**
 * Mapping profiles of a package (tk-c1fb85, tk-bdf9b4). "default" is
 * &lt;pkg&gt;.json and always exists; a named profile is &lt;pkg&gt;--&lt;name&gt;.json; the
 * pointer &lt;pkg&gt;.slot names the one the game applies. Plain Java: host-tested.
 */
final class LayoutProfiles {

    static final String DEFAULT = "default";

    /* Names become file names and unescaped JSON keys: no separator, no quote,
     * no leading dot or space. */
    private static final Pattern NAME =
        Pattern.compile("[\\p{L}\\p{N}](?:[\\p{L}\\p{N} _.-]{0,23})");

    private final File dir;

    LayoutProfiles(File dir) {
        this.dir = dir;
    }

    static boolean validName(String name) {
        return name != null && !DEFAULT.equals(name) && NAME.matcher(name).matches();
    }

    private File layout(String pkg, String slot) {
        return new File(dir, (DEFAULT.equals(slot) ? pkg : pkg + "--" + slot) + ".json");
    }

    private File pointer(String pkg) {
        return new File(dir, pkg + ".slot");
    }

    private static String read(File f) {
        if (!f.exists()) return null;
        try {
            return new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8);
        } catch (IOException e) {
            return null;
        }
    }

    /** The profile the game applies. */
    String active(String pkg) {
        String slot = read(pointer(pkg));
        if (slot == null) return DEFAULT;
        slot = slot.trim();
        return validName(slot) && layout(pkg, slot).exists() ? slot : DEFAULT;
    }

    boolean setActive(String pkg, String slot) {
        if (DEFAULT.equals(slot)) return !pointer(pkg).exists() || pointer(pkg).delete();
        if (!validName(slot)) return false;
        try {
            Files.write(pointer(pkg).toPath(), slot.getBytes(StandardCharsets.UTF_8));
            return true;
        } catch (IOException e) {
            return false;
        }
    }

    /** Layout of the active profile, or null when it holds nothing. */
    String readActive(String pkg) {
        return read(layout(pkg, active(pkg)));
    }

    /** Renames a named profile without overwriting another one. */
    boolean rename(String pkg, String from, String to) {
        if (!validName(from) || !validName(to)) return false;
        File source = layout(pkg, from);
        File target = layout(pkg, to);
        if (!source.exists() || target.exists()) return false;
        boolean wasActive = from.equals(active(pkg));
        if (!source.renameTo(target)) return false;
        return !wasActive || setActive(pkg, to);
    }

    /** Removes a named profile; for "default", only clears its mappings. */
    boolean delete(String pkg, String slot) {
        if (!DEFAULT.equals(slot) && !validName(slot)) return false;
        boolean wasActive = slot.equals(active(pkg));
        File f = layout(pkg, slot);
        if (f.exists() && !f.delete()) return false;
        return !wasActive || setActive(pkg, DEFAULT);
    }
}

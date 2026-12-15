// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * pack.json of a config pack (tk-98547f): format, pack id, app package, pack
 * version, and the files with their source inside the zip and their
 * destination in shared storage. Every field is validated here so a bad pack
 * fails when it is read, not halfway through a write.
 */
final class PackManifest {

    static final int FORMAT = 1;
    static final int MAX_FILES = 128;
    static final String MANIFEST = "pack.json";

    private static final Pattern VERSION = Pattern.compile("[A-Za-z0-9][A-Za-z0-9._+-]{0,63}");
    static final Pattern PACKAGE =
        Pattern.compile("[A-Za-z][A-Za-z0-9_]*(?:\\.[A-Za-z][A-Za-z0-9_]*)+");
    private static final int MAX_PATH = 512;

    static final class Invalid extends Exception {
        private static final long serialVersionUID = 1L;
        Invalid(String message) { super(message); }
    }

    static final class Entry {
        final String source;
        final String dest;
        Entry(String source, String dest) {
            this.source = source;
            this.dest = dest;
        }
    }

    final String id;
    final String version;
    final String app;
    final List<Entry> files;

    private PackManifest(String id, String version, String app, List<Entry> files) {
        this.id = id;
        this.version = version;
        this.app = app;
        this.files = files;
    }

    /** The pack must be the one of the package its zip is named after. */
    void requirePackage(String pkg) throws Invalid {
        if (!id.equals(pkg)) {
            throw new Invalid(MANIFEST + ": the pack is " + quote(id) + ", not " + quote(pkg));
        }
    }

    static PackManifest parse(String json) throws Invalid {
        Object document;
        try {
            document = Json.parse(json);
        } catch (Json.Invalid e) {
            throw new Invalid(MANIFEST + ": " + e.getMessage());
        }
        Map<?, ?> root = object(document, MANIFEST);
        expectKeys(root, MANIFEST, "format", "pack", "version", "app", "files");

        Object format = root.get("format");
        if (!(format instanceof Long) || (Long) format != FORMAT) {
            throw new Invalid(MANIFEST + ": format must be " + FORMAT);
        }
        String id = string(root, "pack", MANIFEST);
        if (!PACKAGE.matcher(id).matches()) {
            throw new Invalid(MANIFEST + ": the pack id must be an Android package id: " + quote(id));
        }
        String version = string(root, "version", MANIFEST);
        if (!VERSION.matcher(version).matches()) {
            throw new Invalid(MANIFEST + ": invalid pack version " + quote(version));
        }
        String app = string(root, "app", MANIFEST);
        if (!PACKAGE.matcher(app).matches()) {
            throw new Invalid(MANIFEST + ": invalid app package " + quote(app));
        }
        if (!id.equals(app)) {
            throw new Invalid(MANIFEST + ": pack " + quote(id) + " and app " + quote(app)
                + " must be the same package id");
        }
        Object filesValue = root.get("files");
        if (!(filesValue instanceof List)) throw new Invalid(MANIFEST + ": files must be an array");
        List<?> list = (List<?>) filesValue;
        if (list.isEmpty()) throw new Invalid(MANIFEST + ": files is empty");
        if (list.size() > MAX_FILES) {
            throw new Invalid(MANIFEST + ": more than " + MAX_FILES + " files");
        }

        List<Entry> files = new ArrayList<>();
        Set<String> sources = new HashSet<>();
        Set<String> dests = new HashSet<>();
        for (Object item : list) {
            Map<?, ?> file = object(item, MANIFEST + ": files entry");
            expectKeys(file, MANIFEST + ": files entry", "source", "dest");
            String source = string(file, "source", MANIFEST);
            String dest = string(file, "dest", MANIFEST);
            checkRelative(source, "source");
            if (!source.startsWith("files/") || source.length() == "files/".length()) {
                throw new Invalid(MANIFEST + ": source must sit under files/: " + quote(source));
            }
            checkRelative(dest, "dest");
            if (!sources.add(source)) {
                throw new Invalid(MANIFEST + ": duplicate source " + quote(source));
            }
            if (!dests.add(dest)) {
                throw new Invalid(MANIFEST + ": duplicate destination " + quote(dest));
            }
            // Android/data belongs to one package: a pack for another app may
            // never write into it.
            String[] parts = dest.split("/");
            if (parts.length >= 3 && "Android".equals(parts[0]) && "data".equals(parts[1])
                    && !parts[2].equals(app)) {
                throw new Invalid(MANIFEST + ": " + quote(dest) + " is the data directory of "
                    + parts[2] + ", not of " + app);
            }
            files.add(new Entry(source, dest));
        }
        return new PackManifest(id, version, app, files);
    }

    /**
     * A relative path with no traversal, no backslash and no control character.
     * Absolute paths, empty segments and "." / ".." are refused; the pack can
     * only name a place inside its own zip and inside the shared storage.
     */
    static void checkRelative(String path, String what) throws Invalid {
        if (path.isEmpty()) throw new Invalid(MANIFEST + ": empty " + what);
        if (path.length() > MAX_PATH) throw new Invalid(MANIFEST + ": " + what + " too long");
        if (path.startsWith("/")) throw new Invalid(MANIFEST + ": absolute " + what + " " + quote(path));
        for (int i = 0; i < path.length(); i++) {
            char c = path.charAt(i);
            if (c < 0x20 || c == 0x7f) {
                throw new Invalid(MANIFEST + ": control character in the " + what);
            }
            if (c == '\\') throw new Invalid(MANIFEST + ": backslash in the " + what);
        }
        if (path.endsWith("/")) throw new Invalid(MANIFEST + ": trailing slash in the " + what);
        for (String segment : path.split("/", -1)) {
            if (segment.isEmpty()) throw new Invalid(MANIFEST + ": empty segment in the " + what);
            if (segment.equals(".") || segment.equals("..")) {
                throw new Invalid(MANIFEST + ": traversal in the " + what + " " + quote(path));
            }
        }
    }

    private static Map<?, ?> object(Object value, String what) throws Invalid {
        if (!(value instanceof Map)) throw new Invalid(what + ": object expected");
        return (Map<?, ?>) value;
    }

    private static void expectKeys(Map<?, ?> map, String what, String... allowed) throws Invalid {
        Set<String> known = new HashSet<>();
        for (String key : allowed) known.add(key);
        for (Object key : map.keySet()) {
            if (!(key instanceof String) || !known.contains(key)) {
                throw new Invalid(what + ": unknown field " + quote(String.valueOf(key)));
            }
        }
        for (String key : allowed) {
            if (!map.containsKey(key)) throw new Invalid(what + ": missing " + key);
        }
    }

    private static String string(Map<?, ?> map, String key, String what) throws Invalid {
        Object value = map.get(key);
        if (!(value instanceof String)) throw new Invalid(what + ": " + key + " must be a string");
        return (String) value;
    }

    private static String quote(String value) {
        return "\"" + value + "\"";
    }
}

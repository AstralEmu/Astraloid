// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/**
 * Reads a config pack zip (tk-98547f): pack.json plus the files it declares,
 * nothing else. The limits keep a hostile or broken archive from filling the
 * device, and an entry the manifest does not name is refused instead of being
 * ignored: a pack is either understood entirely or not applied at all.
 */
final class PackArchive {

    static final String MANIFEST = PackManifest.MANIFEST;
    static final long MAX_ENTRY = PackStore.MAX_ENTRY;
    static final long MAX_TOTAL = 32L << 20;
    static final int MAX_ENTRIES = 512;

    static final class Invalid extends Exception {
        private static final long serialVersionUID = 1L;
        Invalid(String message) { super(message); }
    }

    static final class Content {
        final PackManifest manifest;
        final Map<String, byte[]> files;

        Content(PackManifest manifest, Map<String, byte[]> files) {
            this.manifest = manifest;
            this.files = files;
        }
    }

    private PackArchive() { }

    static Content read(byte[] zip) throws Invalid {
        Map<String, byte[]> entries = new LinkedHashMap<>();
        long total = 0;
        try (ZipInputStream in = new ZipInputStream(new ByteArrayInputStream(zip))) {
            ZipEntry entry;
            while ((entry = in.getNextEntry()) != null) {
                String name = entry.getName();
                if (entry.isDirectory()) throw new Invalid("directory entry in the pack: " + name);
                try {
                    PackManifest.checkRelative(name, "zip entry");
                } catch (PackManifest.Invalid e) {
                    throw new Invalid(e.getMessage());
                }
                if (entries.size() >= MAX_ENTRIES) {
                    throw new Invalid("more than " + MAX_ENTRIES + " entries in the pack");
                }
                if (entries.containsKey(name)) throw new Invalid("duplicate entry " + name);
                ByteArrayOutputStream out = new ByteArrayOutputStream();
                byte[] buffer = new byte[8192];
                int n;
                while ((n = in.read(buffer)) > 0) {
                    out.write(buffer, 0, n);
                    if (out.size() > MAX_ENTRY) {
                        throw new Invalid("entry too large: " + name);
                    }
                }
                total += out.size();
                if (total > MAX_TOTAL) throw new Invalid("pack too large");
                entries.put(name, out.toByteArray());
            }
        } catch (IOException e) {
            throw new Invalid("cannot read the pack: " + e.getMessage());
        }
        byte[] manifestBytes = entries.remove(MANIFEST);
        if (manifestBytes == null) throw new Invalid("the pack has no " + MANIFEST);
        PackManifest manifest;
        try {
            manifest = PackManifest.parse(new String(manifestBytes, StandardCharsets.UTF_8));
        } catch (PackManifest.Invalid e) {
            throw new Invalid(e.getMessage());
        }
        Set<String> declared = new HashSet<>();
        Map<String, byte[]> files = new LinkedHashMap<>();
        for (PackManifest.Entry file : manifest.files) {
            byte[] data = entries.get(file.source);
            if (data == null) throw new Invalid("the pack does not hold " + file.source);
            if (!PackDiff.isText(data)) {
                throw new Invalid("config packs patch text only: " + file.source);
            }
            declared.add(file.source);
            files.put(file.source, data);
        }
        for (String name : entries.keySet()) {
            if (!declared.contains(name)) {
                throw new Invalid("entry not declared in " + MANIFEST + ": " + name);
            }
        }
        return new Content(manifest, files);
    }
}

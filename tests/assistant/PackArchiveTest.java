// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

/** Config pack archive (tk-98547f): declared entries only, bounded sizes. */
public class PackArchiveTest {
    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
    }

    static final String MANIFEST =
        "{\"format\":1,\"pack\":\"com.aurora.store\",\"version\":\"1.0.0\","
        + "\"app\":\"com.aurora.store\",\"files\":["
        + "{\"source\":\"files/a.json\",\"dest\":\"Android/data/com.aurora.store/files/a.json\"},"
        + "{\"source\":\"files/b/c.xml\",\"dest\":\"Documents/c.xml\"}]}";

    private static byte[] zip(Map<String, byte[]> entries) throws Exception {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (ZipOutputStream zip = new ZipOutputStream(out)) {
            for (Map.Entry<String, byte[]> e : entries.entrySet()) {
                zip.putNextEntry(new ZipEntry(e.getKey()));
                zip.write(e.getValue());
                zip.closeEntry();
            }
        }
        return out.toByteArray();
    }

    private static Map<String, byte[]> good() {
        Map<String, byte[]> entries = new LinkedHashMap<>();
        entries.put(PackArchive.MANIFEST, MANIFEST.getBytes(StandardCharsets.UTF_8));
        entries.put("files/a.json", "{\"k\":1}\n".getBytes(StandardCharsets.UTF_8));
        entries.put("files/b/c.xml", "<x/>\n".getBytes(StandardCharsets.UTF_8));
        return entries;
    }

    private static void rejected(Map<String, byte[]> entries, String what) throws Exception {
        try {
            PackArchive.read(zip(entries));
        } catch (PackArchive.Invalid e) {
            return;
        }
        throw new AssertionError(what + ": accepted");
    }

    public static void main(String[] args) throws Exception {
        PackArchive.Content c = PackArchive.read(zip(good()));
        check("com.aurora.store".equals(c.manifest.id), "manifest read");
        check(c.files.size() == 2, "two files");
        check("{\"k\":1}\n".equals(new String(c.files.get("files/a.json"), StandardCharsets.UTF_8)),
            "content read");

        Map<String, byte[]> entries = good();
        entries.remove(PackArchive.MANIFEST);
        rejected(entries, "no manifest");

        entries = good();
        entries.remove("files/b/c.xml");
        rejected(entries, "declared file missing");

        entries = good();
        entries.put("files/extra", "x".getBytes(StandardCharsets.UTF_8));
        rejected(entries, "undeclared entry");

        entries = good();
        entries.put("files/../escape", "x".getBytes(StandardCharsets.UTF_8));
        rejected(entries, "entry traversal");

        // A binary config file is refused: config packs patch text only.
        entries = good();
        entries.put("files/a.json", new byte[]{'a', 0, 'b'});
        rejected(entries, "binary file");

        System.out.println("pack archive: ok");
    }
}

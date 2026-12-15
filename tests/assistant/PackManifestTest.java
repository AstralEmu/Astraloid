// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

/** Config pack manifest and strict JSON (tk-98547f): every malformed field is refused. */
public class PackManifestTest {
    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
    }

    private static void rejected(String json, String what) {
        try {
            PackManifest.parse(json);
        } catch (PackManifest.Invalid e) {
            check(e.getMessage() != null && !e.getMessage().isEmpty(), what + ": no message");
            return;
        }
        throw new AssertionError(what + ": accepted");
    }

    private static boolean accepts(PackManifest m, String pkg) {
        try {
            m.requirePackage(pkg);
            return true;
        } catch (PackManifest.Invalid e) {
            return false;
        }
    }

    private static String manifest(String id, String version, String app, String files) {
        return "{\"format\":1,\"pack\":\"" + id + "\",\"version\":\"" + version
            + "\",\"app\":\"" + app + "\",\"files\":[" + files + "]}";
    }

    private static String file(String source, String dest) {
        return "{\"source\":\"" + source + "\",\"dest\":\"" + dest + "\"}";
    }

    public static void main(String[] args) throws Exception {
        PackManifest m = PackManifest.parse(manifest("com.aurora.store", "1.4.0", "com.aurora.store",
            file("files/a.json", "Android/data/com.aurora.store/files/a.json") + ","
            + file("files/b.xml", "Documents/b.xml")));
        check("com.aurora.store".equals(m.id), "pack id");
        check("1.4.0".equals(m.version), "version");
        check("com.aurora.store".equals(m.app), "app package");
        check(m.files.size() == 2, "two files");
        check("files/a.json".equals(m.files.get(0).source), "source");
        check("Documents/b.xml".equals(m.files.get(1).dest), "dest");

        // JSON strictness.
        try {
            Json.parse("{\"a\":1,}");
            throw new AssertionError("trailing comma accepted");
        } catch (Json.Invalid expected) { }
        try {
            Json.parse("{\"a\":\"\\q\"}");
            throw new AssertionError("bad escape accepted");
        } catch (Json.Invalid expected) { }
        try {
            Json.parse("{\"a\":\"x}");
            throw new AssertionError("unterminated string accepted");
        } catch (Json.Invalid expected) { }
        try {
            Json.parse("{\"a\":1,\"a\":2}");
            throw new AssertionError("duplicate key accepted");
        } catch (Json.Invalid expected) { }
        check("\u00e9".equals(Json.parse("\"\\u00e9\"")), "unicode escape");
        check(((java.util.List<?>) Json.parse("[1,2]")).size() == 2, "array");

        rejected("[]", "not an object");
        // The pack id is the Android package id and equals the app (tk-99f2e6).
        rejected(manifest("aurora-shizuku", "1.0", "com.aurora.store", file("files/x", "x")),
            "a pack id that is not a package id");
        rejected(manifest("com.other.app", "1.0", "com.aurora.store", file("files/x", "x")),
            "pack id different from the app");
        check(accepts(m, "com.aurora.store"), "matching package refused");
        check(!accepts(m, "com.other.app"), "pack.json of another package accepted");
        rejected(manifest("Bad_Id", "1.0", "Bad_Id", file("files/x", "x")), "pack id");
        rejected(manifest("a", "1.0 beta", "com.a.b", file("files/x", "x")), "version");
        rejected(manifest("a", "", "com.a.b", file("files/x", "x")), "empty version");
        rejected(manifest("com.a.b", "1.0", "com.1b", file("files/x", "x")), "app package");
        rejected(manifest("com.a.b", "1.0", "single", file("files/x", "x")), "package without a dot");
        rejected(manifest("com.a.b", "1.0", "com.a.b", ""), "no file");
        rejected(manifest("com.a.b", "1.0", "com.a.b", file("x", "x")), "source outside files/");
        rejected(manifest("com.a.b", "1.0", "com.a.b", file("files/../x", "x")), "source traversal");
        rejected(manifest("com.a.b", "1.0", "com.a.b", file("files/a", "../x")), "dest traversal");
        rejected(manifest("com.a.b", "1.0", "com.a.b", file("files/a", "/etc/x")), "absolute dest");
        rejected(manifest("com.a.b", "1.0", "com.a.b", file("files/a", "a\\\\b")), "backslash dest");
        rejected(manifest("com.a.b", "1.0", "com.a.b", file("files/a", "a//b")), "empty segment");
        rejected(manifest("com.a.b", "1.0", "com.a.b", file("files/a", ".")), "dot dest");
        rejected(manifest("com.a.b", "1.0", "com.a.b", file("files/a", "Android/data/com.other/files/x")),
            "Android/data of another package");
        rejected(manifest("com.a.b", "1.0", "com.a.b",
            file("files/a", "x") + "," + file("files/b", "x")), "duplicate dest");
        rejected(manifest("com.a.b", "1.0", "com.a.b",
            file("files/a", "x") + "," + file("files/a", "y")), "duplicate source");
        rejected("{\"format\":2,\"pack\":\"com.a.b\",\"version\":\"1\",\"app\":\"com.a.b\","
            + "\"files\":[{\"source\":\"files/x\",\"dest\":\"x\"}]}", "format");
        rejected("{\"format\":1,\"pack\":\"com.a.b\",\"version\":\"1\",\"app\":\"com.a.b\","
            + "\"files\":[{\"source\":\"files/x\",\"dest\":\"x\",\"mode\":\"0777\"}]}",
            "unknown field");
        StringBuilder many = new StringBuilder();
        for (int i = 0; i <= PackManifest.MAX_FILES; i++) {
            if (i > 0) many.append(',');
            many.append(file("files/" + i, "f/" + i));
        }
        rejected(manifest("com.a.b", "1.0", "com.a.b", many.toString()), "too many files");
        System.out.println("pack manifest: ok");
    }
}

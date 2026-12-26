// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Config packs (tk-98547f): sources file, last release, digest-required download. */
public class PackClientTest {
    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
    }

    private static void refused(String what, Runnable r) {
        try {
            r.run();
        } catch (RuntimeException e) {
            return;
        }
        throw new AssertionError(what + ": accepted");
    }

    private static String hex(byte[] data) throws Exception {
        StringBuilder sb = new StringBuilder();
        for (byte b : java.security.MessageDigest.getInstance("SHA-256").digest(data)) {
            sb.append(String.format("%02x", b));
        }
        return sb.toString();
    }

    /** The device transport is HTTPS-only; the test one speaks plain HTTP to loopback. */
    static final class Loopback implements PackClient.Transport {
        long lastMax;
        public byte[] get(String url, long maxBytes)
                throws java.io.IOException, PackClient.Invalid {
            lastMax = maxBytes;
            HttpURLConnection c;
            try {
                c = (HttpURLConnection) URI.create(url).toURL().openConnection();
            } catch (IllegalArgumentException e) {
                throw new PackClient.Invalid("cannot open " + url + ": " + e.getMessage());
            }
            c.setConnectTimeout(5000);
            c.setReadTimeout(5000);
            try (InputStream in = c.getInputStream(); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                byte[] buf = new byte[8192];
                int n;
                while ((n = in.read(buf)) > 0) {
                    out.write(buf, 0, n);
                    if (out.size() > maxBytes) throw new PackClient.Invalid("too large: " + url);
                }
                return out.toByteArray();
            }
        }
    }

    private static String asset(String name, String url, String digest) {
        return "{\"name\":\"" + name + "\",\"browser_download_url\":\"" + url + "\""
            + (digest == null ? "" : ",\"digest\":\"sha256:" + digest + "\"") + "}";
    }

    private static String rel(String tag, boolean draft, boolean pre, String... assets) {
        return "{\"tag_name\":\"" + tag + "\",\"draft\":" + draft + ",\"prerelease\":" + pre
            + ",\"assets\":[" + String.join(",", assets) + "]}";
    }

    private static boolean catalogFails(PackClient client, PackSources.Source source) {
        try {
            client.catalog(source);
            return false;
        } catch (java.io.IOException | PackClient.Invalid e) {
            return true;
        }
    }

    /** A transport the platform refuses (SELinux or a missing permission) throws unchecked. */
    private static boolean deniedAsInvalid(PackClient.Transport denied, PackSources.Source source,
            PackClient.Release release) throws java.io.IOException {
        PackClient client = new PackClient("https://api.invalid", denied);
        boolean catalogOk;
        try {
            client.catalog(source);
            catalogOk = false;
        } catch (PackClient.Invalid e) {
            catalogOk = e.getMessage().contains("Permission denied");
        }
        boolean fetchOk;
        try {
            client.fetch(release);
            fetchOk = false;
        } catch (PackClient.Invalid e) {
            fetchOk = e.getMessage().contains("Permission denied");
        }
        return catalogOk && fetchOk;
    }

    public static void main(String[] args) throws Exception {
        // A SecurityException from the transport (no INTERNET permission, SELinux
        // denial) becomes a refused pack, never an uncaught exception of the loader.
        PackSources.Source denied = PackSources.parse(List.of("owner/repo")).get(0);
        check(deniedAsInvalid((url, max) -> {
            throw new SecurityException("Permission denied (missing INTERNET permission?)");
        }, denied, new PackClient.Release(denied, "com.a.app", "v1", "com.a.app.zip",
            "0".repeat(64), "https://example.invalid/p")), "a SecurityException escaped the client");

        // Sources file: mirror repositories only, no pack id, no asset name.
        List<PackSources.Source> sources = PackSources.parse(List.of(
            "# mirror repositories of the config packs", "",
            "AstralEmu/Astraloid-config-packs", "owner/other"));
        check(sources.size() == 2, "two mirrors");
        check("AstralEmu/Astraloid-config-packs".equals(sources.get(0).repo), "repo");
        for (String bad : new String[]{"../x", "owner", "a/b com.a.b.zip",
                "emulators a/b config-pack-{tag}.zip", "a/b extra"}) {
            refused("sources line " + bad, () -> {
                try { PackSources.parse(List.of(bad)); }
                catch (PackSources.Invalid e) { throw new RuntimeException(e); }
            });
        }
        refused("duplicate mirror", () -> {
            try { PackSources.parse(List.of("a/b", "a/b")); }
            catch (PackSources.Invalid e) { throw new RuntimeException(e); }
        });

        // The shipped sources file parses and holds no pack id and no asset name.
        String root = System.getProperty("pack.repo", ".");
        java.io.File shipped = new java.io.File(root, "overlay/apps-ast/config-packs.sources");
        List<String> shippedLines = java.nio.file.Files.readAllLines(shipped.toPath());
        check(!PackSources.parse(shippedLines).isEmpty(), "the shipped file names a mirror");
        for (String line : shippedLines) {
            String t = line.trim();
            if (t.isEmpty() || t.startsWith("#")) continue;
            check(t.split("\\s+").length == 1 && !t.contains(".zip") && !t.contains("{"),
                "a pack id or an asset name is left in the sources file: " + t);
        }

        // Asset name to package id.
        check("com.aurora.store".equals(PackClient.packageOf("com.aurora.store.zip")), "package asset");
        check("org.x_y.app2".equals(PackClient.packageOf("org.x_y.app2.zip")), "underscore, digit");
        for (String other : new String[]{"config-pack-v1.zip", "notes.txt", "README.zip",
                "com.aurora.store.zip.sha256", "com..a.zip", "../com.a.b.zip", "com.1b.zip",
                "SHA256SUMS", ".zip", "com.a.b.ZIP"}) {
            check(PackClient.packageOf(other) == null, "not a package asset: " + other);
        }

        byte[] archive = {'P', 'K'};
        String digest = hex(archive);
        Map<String, byte[]> routes = new LinkedHashMap<>();
        com.sun.net.httpserver.HttpServer server =
            com.sun.net.httpserver.HttpServer.create(new java.net.InetSocketAddress("127.0.0.1", 0), 0);
        final String base = "http://127.0.0.1:" + server.getAddress().getPort();
        final String page = "/repos/owner/repo/releases?per_page=" + PackClient.PAGE + "&page=";
        server.createContext("/", exchange -> {
            String key = exchange.getRequestURI().getPath()
                + (exchange.getRequestURI().getRawQuery() == null ? ""
                    : "?" + exchange.getRequestURI().getRawQuery());
            byte[] body = routes.get(key);
            exchange.sendResponseHeaders(body == null ? 404 : 200, body == null ? -1 : body.length);
            if (body != null) {
                try (OutputStream out = exchange.getResponseBody()) { out.write(body); }
            }
            exchange.close();
        });
        server.start();
        try {
            PackSources.Source source = PackSources.parse(List.of("owner/repo")).get(0);
            routes.put("/dl/pack", archive);
            String a = base + "/dl/pack";
            // Newest first, as the API answers. v5 draft and v4 prerelease are never used.
            // v3 updates only com.b.app: com.a.app comes from v2, still offered.
            routes.put(page + "1", ("[" + String.join(",",
                rel("v5", true, false, asset("com.d.app.zip", a, digest)),
                rel("v4", false, true, asset("com.e.app.zip", a, digest)),
                rel("v3", false, false, asset("com.b.app.zip", a, digest),
                    asset("config-pack-v3.zip", a, digest), asset("notes.txt", a, digest)),
                rel("v2", false, false, asset("com.a.app.zip", a, digest),
                    asset("com.b.app.zip", a, "0".repeat(64))),
                rel("v1", false, false, asset("com.a.app.zip", a, "1".repeat(64)),
                    asset("com.c.app.zip", a, digest))) + "]")
                .getBytes(StandardCharsets.UTF_8));
            Loopback transport = new Loopback();
            PackClient client = new PackClient(base, transport);
            PackClient.Catalog catalog = client.catalog(source);
            check(catalog.packages().equals(new java.util.TreeSet<>(List.of(
                "com.a.app", "com.b.app", "com.c.app"))), "packages: " + catalog.packages());
            check("v2".equals(catalog.entry("com.a.app").tag), "(a) a pack absent from the latest release comes from the previous one");
            check("v3".equals(catalog.entry("com.b.app").tag), "(b) a pack in two releases resolves to the newer");
            check("v1".equals(catalog.entry("com.c.app").tag), "oldest release still used");
            check(catalog.entry("com.z.none") == null, "(c) a pack in no release is absent");
            check(catalog.entry("com.d.app") == null, "draft excluded");
            check(catalog.entry("com.e.app") == null, "prerelease excluded");
            check(catalog.entry("config-pack-v3") == null, "non-package asset ignored");
            List<PackClient.Entry> avail = catalog.available(p -> p.equals("com.a.app") || p.equals("com.b.app"));
            check(avail.size() == 2, "an uninstalled app is ignored");
            check(catalog.available(p -> false).isEmpty(), "nothing installed, nothing offered");

            PackClient.Release found = client.release(catalog.entry("com.b.app"));
            check("v3".equals(found.tag), "tag");
            check("com.b.app.zip".equals(found.asset), "asset");
            check("com.b.app".equals(found.pkg), "package");
            check(digest.equals(found.sha256), "published digest");
            check(java.util.Arrays.equals(archive, client.fetch(found)), "verified download");
            check(transport.lastMax == PackClient.MAX_ARCHIVE, "download is bounded");

            // An asset without a digest and without a checksum asset is refused.
            routes.put(page + "1", ("[" + rel("v1", false, false, asset("com.a.app.zip", a, null))
                + "]").getBytes(StandardCharsets.UTF_8));
            try {
                client.release(client.catalog(source).entry("com.a.app"));
                throw new AssertionError("release without SHA-256 accepted");
            } catch (PackClient.Invalid e) {
                check(e.getMessage().contains("SHA-256"), "error names the missing digest");
            }

            // The checksum asset of the release is used when the API publishes no digest.
            routes.put("/dl/sums", (digest + "  com.a.app.zip\n").getBytes(StandardCharsets.UTF_8));
            routes.put(page + "1", ("[" + rel("v1", false, false, asset("com.a.app.zip", a, null),
                asset("com.a.app.zip.sha256", base + "/dl/sums", null)) + "]")
                .getBytes(StandardCharsets.UTF_8));
            PackClient.Release fromSums = client.release(client.catalog(source).entry("com.a.app"));
            check(digest.equals(fromSums.sha256), "checksum asset");

            // A modified download fails the digest check.
            routes.put("/dl/pack", new byte[]{'P', 'K', '!'});
            try {
                client.fetch(fromSums);
                throw new AssertionError("corrupted download accepted");
            } catch (PackClient.Invalid e) {
                check(e.getMessage().contains("mismatch"), "mismatch reported");
            }

            // (d) Pagination: a full first page is followed by the second one.
            StringBuilder filler = new StringBuilder("[");
            for (int i = 0; i < PackClient.PAGE; i++) {
                if (i > 0) filler.append(',');
                filler.append(rel("f" + i, false, false, asset("notes.txt", a, digest)));
            }
            filler.append(']');
            routes.put(page + "1", filler.toString().getBytes(StandardCharsets.UTF_8));
            routes.put(page + "2", ("[" + rel("old", false, false, asset("com.c.app.zip", a, digest))
                + "]").getBytes(StandardCharsets.UTF_8));
            PackClient.Catalog paged = client.catalog(source);
            check(paged.entry("com.c.app") != null && "old".equals(paged.entry("com.c.app").tag),
                "(d) a pack on the second page is found");
            routes.remove(page + "2");
            check(catalogFails(client, source), "a missing second page was ignored");
        } finally {
            server.stop(0);
        }

        // The device transport refuses plain HTTP before opening a connection.
        try {
            new PackClient.HttpsTransport().get("http://127.0.0.1:1/x", 10);
            throw new AssertionError("plain HTTP accepted");
        } catch (Exception e) {
            check(String.valueOf(e.getMessage()).contains("https"), "HTTPS only");
        }

        // Version order: a release tag is compared numerically, not lexically.
        check(PackClient.newer("v1.10.0", "v1.9.0"), "1.10 newer than 1.9");
        check(!PackClient.newer("v1.9.0", "v1.10.0"), "older");
        check(!PackClient.newer("v1.2.3", "v1.2.3"), "same");
        check(PackClient.newer("2026.01", "2025.12"), "date tags");
        System.out.println("pack client: ok");
    }
}

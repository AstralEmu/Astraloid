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

    public static void main(String[] args) throws Exception {
        // Sources file: id, repository, asset pattern; no version, no URL.
        List<PackSources.Source> sources = PackSources.parse(List.of(
            "# mirror repositories of the config packs",
            "",
            "aurora-shizuku AstralEmu/Astraloid-config-packs config-pack-aurora-shizuku-{tag}.zip",
            "emulators AstralEmu/Astraloid-config-packs config-pack-emulators-{tag}.zip"));
        check(sources.size() == 2, "two sources");
        check("aurora-shizuku".equals(sources.get(0).id), "id");
        check("AstralEmu/Astraloid-config-packs".equals(sources.get(0).repo), "repo");
        check(sources.get(0).assetPattern.contains("{tag}"), "pattern placeholder");

        final String good = "aurora-shizuku AstralEmu/x config-pack-{tag}.zip";
        refused("duplicate id", () -> {
            try { PackSources.parse(List.of(good, good.replace("aurora-shizuku", "aurora-shizuku"))); }
            catch (PackSources.Invalid e) { throw new RuntimeException(e); }
        });
        refused("bad repo", () -> {
            try { PackSources.parse(List.of("a ../x config-pack-{tag}.zip")); }
            catch (PackSources.Invalid e) { throw new RuntimeException(e); }
        });
        refused("no tag placeholder", () -> {
            try { PackSources.parse(List.of("a owner/repo pack.zip")); }
            catch (PackSources.Invalid e) { throw new RuntimeException(e); }
        });
        refused("not a zip", () -> {
            try { PackSources.parse(List.of("a owner/repo pack-{tag}.json")); }
            catch (PackSources.Invalid e) { throw new RuntimeException(e); }
        });
        refused("extra column", () -> {
            try { PackSources.parse(List.of("a owner/repo pack-{tag}.zip extra")); }
            catch (PackSources.Invalid e) { throw new RuntimeException(e); }
        });

        // The shipped sources file parses.
        String root = System.getProperty("pack.repo", ".");
        java.io.File shipped = new java.io.File(root, "overlay/apps/config-packs.sources");
        List<PackSources.Source> real = PackSources.parse(java.nio.file.Files.readAllLines(shipped.toPath()));
        check(!real.isEmpty(), "the shipped sources file names at least one pack");

        // A local release server: latest release, asset, checksum asset.
        byte[] archive = {'P', 'K'};
        String digest = hex(archive);
        Map<String, byte[]> routes = new LinkedHashMap<>();
        routes.put("/repos/owner/repo/releases/latest", null);
        com.sun.net.httpserver.HttpServer server =
            com.sun.net.httpserver.HttpServer.create(new java.net.InetSocketAddress("127.0.0.1", 0), 0);
        final String base = "http://127.0.0.1:" + server.getAddress().getPort();
        final String[] release = new String[1];
        server.createContext("/", exchange -> {
            String path = exchange.getRequestURI().getPath();
            byte[] body = path.equals("/repos/owner/repo/releases/latest")
                ? release[0].getBytes(StandardCharsets.UTF_8) : routes.get(path);
            int code = body == null ? 404 : 200;
            exchange.sendResponseHeaders(code, body == null ? -1 : body.length);
            if (body != null) {
                try (OutputStream out = exchange.getResponseBody()) { out.write(body); }
            }
            exchange.close();
        });
        server.start();
        try {
            PackSources.Source source = PackSources.parse(List.of(
                "aurora-shizuku owner/repo config-pack-{tag}.zip")).get(0);
            routes.put("/dl/pack", archive);
            routes.put("/dl/sums", (digest + "  config-pack-v1.2.3.zip\n").getBytes(StandardCharsets.UTF_8));
            release[0] = "{\"tag_name\":\"v1.2.3\",\"assets\":["
                + "{\"name\":\"config-pack-v1.2.3.zip\",\"browser_download_url\":\"" + base
                + "/dl/pack\",\"digest\":\"sha256:" + digest + "\"}]}";
            Loopback transport = new Loopback();
            PackClient client = new PackClient(base, transport);
            PackClient.Release found = client.latest(source);
            check("v1.2.3".equals(found.tag), "tag");
            check("config-pack-v1.2.3.zip".equals(found.asset), "asset name from the pattern");
            check(digest.equals(found.sha256), "published digest");
            check(java.util.Arrays.equals(archive, client.fetch(found)), "verified download");
            check(transport.lastMax == PackClient.MAX_ARCHIVE, "download is bounded");

            // A release without a digest and without a checksum asset is refused.
            release[0] = "{\"tag_name\":\"v1.2.3\",\"assets\":["
                + "{\"name\":\"config-pack-v1.2.3.zip\",\"browser_download_url\":\"" + base
                + "/dl/pack\"}]}";
            try {
                client.latest(source);
                throw new AssertionError("release without SHA-256 accepted");
            } catch (PackClient.Invalid e) {
                check(e.getMessage().contains("SHA-256"), "error names the missing digest");
            }

            // The checksum asset of the release is used when the API publishes no digest.
            release[0] = "{\"tag_name\":\"v1.2.3\",\"assets\":["
                + "{\"name\":\"config-pack-v1.2.3.zip\",\"browser_download_url\":\"" + base
                + "/dl/pack\"},{\"name\":\"config-pack-v1.2.3.zip.sha256\","
                + "\"browser_download_url\":\"" + base + "/dl/sums\"}]}";
            PackClient.Release fromSums = client.latest(source);
            check(digest.equals(fromSums.sha256), "checksum asset");

            // A modified download fails the digest check.
            routes.put("/dl/pack", new byte[]{'P', 'K', '!'});
            try {
                client.fetch(fromSums);
                throw new AssertionError("corrupted download accepted");
            } catch (PackClient.Invalid e) {
                check(e.getMessage().contains("mismatch"), "mismatch reported");
            }

            // A release without the expected asset names the ones it has.
            release[0] = "{\"tag_name\":\"v1.2.3\",\"assets\":["
                + "{\"name\":\"other.zip\",\"browser_download_url\":\"" + base + "/dl/pack\"}]}";
            try {
                client.latest(source);
                throw new AssertionError("missing asset accepted");
            } catch (PackClient.Invalid e) {
                check(e.getMessage().contains("other.zip"), "error lists the assets");
            }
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

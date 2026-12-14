// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.List;
import java.util.Map;
import java.util.regex.Pattern;

/**
 * Last release of a config pack mirror (tk-98547f). The latest release of the
 * repository named by config-packs.sources is read from the GitHub API, the
 * asset named by the pattern is selected, and its SHA-256 is required: the
 * digest the API publishes, or a checksum asset of the same release. With
 * neither, the pack is refused instead of trusted. The download is checked
 * against that digest before the archive is opened.
 *
 * The transport is injected: HttpsTransport is the device one and accepts
 * https:// only, on every redirect hop; the host test drives the same client
 * through a loopback transport.
 */
final class PackClient {

    /** A release is at most a few hundred kilobytes of text settings. */
    static final long MAX_ARCHIVE = 32L << 20;
    static final long MAX_ANSWER = 1L << 20;
    private static final long MAX_CHECKSUM = 64L << 10;
    private static final Pattern SHA256 = Pattern.compile("[0-9a-f]{64}");
    private static final Pattern TAG = Pattern.compile("[A-Za-z0-9._+-]{1,64}");

    static final class Invalid extends Exception {
        private static final long serialVersionUID = 1L;
        Invalid(String message) { super(message); }
    }

    interface Transport {
        byte[] get(String url, long maxBytes) throws IOException, Invalid;
    }

    static final class Release {
        final PackSources.Source source;
        final String tag;
        final String asset;
        final String sha256;
        final String url;

        Release(PackSources.Source source, String tag, String asset, String sha256, String url) {
            this.source = source;
            this.tag = tag;
            this.asset = asset;
            this.sha256 = sha256;
            this.url = url;
        }
    }

    private final String apiBase;
    private final Transport transport;

    PackClient(String apiBase, Transport transport) {
        this.apiBase = apiBase;
        this.transport = transport;
    }

    /** Resolves the latest release and the digest that release publishes for the pack asset. */
    Release latest(PackSources.Source source) throws IOException, Invalid {
        String url = apiBase + "/repos/" + source.repo + "/releases/latest";
        byte[] answer = transport.get(url, MAX_ANSWER);
        Map<?, ?> root;
        try {
            Object document = Json.parse(new String(answer, StandardCharsets.UTF_8));
            if (!(document instanceof Map)) throw new Invalid("release answer is not an object");
            root = (Map<?, ?>) document;
        } catch (Json.Invalid e) {
            throw new Invalid("cannot read " + url + ": " + e.getMessage());
        }
        Object tagValue = root.get("tag_name");
        if (!(tagValue instanceof String) || !TAG.matcher((String) tagValue).matches()) {
            throw new Invalid(source.repo + ": unexpected release tag " + tagValue);
        }
        String tag = (String) tagValue;
        String name = source.assetPattern.replace("{tag}", tag).replace("{id}", source.id);
        Object assetsValue = root.get("assets");
        if (!(assetsValue instanceof List)) {
            throw new Invalid(source.repo + ": the release answer lists no assets");
        }
        List<?> assets = (List<?>) assetsValue;
        Map<?, ?> selected = null;
        StringBuilder names = new StringBuilder();
        for (Object item : assets) {
            if (!(item instanceof Map)) continue;
            Map<?, ?> asset = (Map<?, ?>) item;
            Object assetName = asset.get("name");
            if (names.length() > 0) names.append(", ");
            names.append(String.valueOf(assetName));
            if (name.equals(assetName)) selected = asset;
        }
        if (selected == null) {
            throw new Invalid(source.repo + ": release " + tag + " publishes no asset " + name
                + " (assets: " + (names.length() == 0 ? "none" : names) + ")");
        }
        Object address = selected.get("browser_download_url");
        if (!(address instanceof String) || ((String) address).isEmpty()) {
            throw new Invalid(source.repo + ": asset " + name + " has no download URL");
        }
        String digest = null;
        Object published = selected.get("digest");
        if (published != null) {
            if (!(published instanceof String) || !((String) published).startsWith("sha256:")) {
                throw new Invalid(source.repo + ": asset " + name + " has an unsupported digest "
                    + published);
            }
            digest = ((String) published).substring("sha256:".length());
            if (!SHA256.matcher(digest).matches()) {
                throw new Invalid(source.repo + ": asset " + name + " has an invalid SHA-256");
            }
        } else {
            digest = checksum(assets, name);
        }
        if (digest == null) {
            throw new Invalid(source.repo + ": release " + tag + " publishes no SHA-256 for " + name
                + ": a config pack is never trusted without one");
        }
        return new Release(source, tag, name, digest, (String) address);
    }

    /** The "<asset>.sha256" or SHA256SUMS asset of the release, when there is one. */
    private String checksum(List<?> assets, String name) throws IOException, Invalid {
        for (String candidateName : new String[]{name + ".sha256", "SHA256SUMS", name + ".sha256sum"}) {
            for (Object item : assets) {
                if (!(item instanceof Map)) continue;
                Map<?, ?> asset = (Map<?, ?>) item;
                if (!candidateName.equals(asset.get("name"))) continue;
                Object address = asset.get("browser_download_url");
                if (!(address instanceof String) || ((String) address).isEmpty()) {
                    throw new Invalid("checksum asset " + candidateName + " has no download URL");
                }
                byte[] body = transport.get((String) address, MAX_CHECKSUM);
                String[] fields = new String(body, StandardCharsets.UTF_8).trim().split("\\s+");
                if (fields.length == 0 || !SHA256.matcher(fields[0].toLowerCase()).matches()) {
                    throw new Invalid("checksum asset " + candidateName + " holds no SHA-256");
                }
                if (fields.length > 1) {
                    String named = fields[1];
                    if (named.startsWith("*")) named = named.substring(1);
                    int slash = named.lastIndexOf('/');
                    if (slash >= 0) named = named.substring(slash + 1);
                    if (!named.equals(name)) {
                        throw new Invalid("checksum asset " + candidateName + " names " + named
                            + ", not " + name);
                    }
                }
                return fields[0].toLowerCase();
            }
        }
        return null;
    }

    /** Downloads the release asset and checks its SHA-256 before returning it. */
    byte[] fetch(Release release) throws IOException, Invalid {
        byte[] archive = transport.get(release.url, MAX_ARCHIVE);
        String actual = sha256(archive);
        if (!actual.equals(release.sha256)) {
            throw new Invalid("checksum mismatch for " + release.asset + ": expected "
                + release.sha256 + ", got " + actual);
        }
        return archive;
    }

    static String sha256(byte[] data) {
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256").digest(data);
            StringBuilder sb = new StringBuilder(64);
            for (byte b : digest) sb.append(String.format("%02x", b));
            return sb.toString();
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException("SHA-256 is missing from the platform", e);
        }
    }

    /** True when release tag a is newer than b, compared part by part. */
    static boolean newer(String a, String b) {
        return compare(a, b) > 0;
    }

    private static int compare(String a, String b) {
        String[] left = parts(a);
        String[] right = parts(b);
        for (int i = 0; i < Math.max(left.length, right.length); i++) {
            String x = i < left.length ? left[i] : "0";
            String y = i < right.length ? right[i] : "0";
            boolean xn = x.matches("[0-9]+");
            boolean yn = y.matches("[0-9]+");
            int order;
            if (xn && yn) {
                String xs = x.replaceFirst("^0+(?=.)", "");
                String ys = y.replaceFirst("^0+(?=.)", "");
                order = xs.length() != ys.length() ? xs.length() - ys.length() : xs.compareTo(ys);
            } else {
                order = x.compareToIgnoreCase(y);
            }
            if (order != 0) return order;
        }
        return 0;
    }

    private static String[] parts(String tag) {
        String value = tag;
        if (!value.isEmpty() && (value.charAt(0) == 'v' || value.charAt(0) == 'V')) {
            value = value.substring(1);
        }
        return value.split("[._+-]");
    }

    /** Device transport: https:// only, at most five redirects, bounded body. */
    static final class HttpsTransport implements Transport {
        @Override
        public byte[] get(String url, long maxBytes) throws IOException, Invalid {
            String current = url;
            for (int hop = 0; hop < 5; hop++) {
                if (!current.startsWith("https://")) {
                    throw new Invalid("only https:// URLs are accepted: " + current);
                }
                HttpURLConnection connection =
                    (HttpURLConnection) URI.create(current).toURL().openConnection();
                try {
                    connection.setInstanceFollowRedirects(false);
                    connection.setConnectTimeout(15000);
                    connection.setReadTimeout(60000);
                    connection.setRequestProperty("Accept", "application/vnd.github+json");
                    int code = connection.getResponseCode();
                    if (code >= 300 && code < 400) {
                        String location = connection.getHeaderField("Location");
                        if (location == null || location.isEmpty()) {
                            throw new Invalid("redirect without a Location from " + current);
                        }
                        current = URI.create(current).resolve(location).toString();
                        continue;
                    }
                    if (code != 200) throw new Invalid("HTTP " + code + " from " + current);
                    long announced = connection.getContentLengthLong();
                    if (announced > maxBytes) {
                        throw new Invalid("answer too large from " + current);
                    }
                    try (InputStream in = connection.getInputStream();
                         ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                        byte[] buffer = new byte[8192];
                        int n;
                        while ((n = in.read(buffer)) > 0) {
                            out.write(buffer, 0, n);
                            if (out.size() > maxBytes) {
                                throw new Invalid("answer too large from " + current);
                            }
                        }
                        return out.toByteArray();
                    }
                } finally {
                    connection.disconnect();
                }
            }
            throw new Invalid("too many redirects from " + url);
        }
    }
}

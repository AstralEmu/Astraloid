// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import android.content.Context;
import android.content.pm.LauncherApps;
import android.os.Environment;
import android.os.Handler;
import android.os.Looper;
import android.os.UserHandle;
import android.util.Log;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Config packs on the device (tk-98547f): resolves the mirror releases named by
 * config-packs.sources, keeps the pack contents and the per-hunk choices in
 * memory, writes a file only when asked or when nothing conflicts, and records
 * what it applied. The network and the file logic live in PackClient and
 * PackStore, which the host tests exercise; this class only wires them to
 * Android (shared storage root, LauncherApps install callback, preferences).
 *
 * v1 writes shared storage only (/storage/emulated/0 and Android/data/<pkg>).
 * An app's private /data/data configuration is out of scope: it needs the
 * UID/MLS writer helper (docs/config-packs.md).
 */
final class ConfigPacks {

    private static final String TAG = "ThorConfigPacks";
    private static final String SOURCES = "/product/etc/astraloid/config-packs.sources";
    private static final String API = "https://api.github.com";
    private static final String PREFS = "thor";
    private static final String AUTO = "config_packs_auto";

    private final Context context;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final PackStore store;
    private final Map<String, Pack> packs = new LinkedHashMap<>();
    private String sourcesError = "";
    private boolean loading;
    private LauncherApps.Callback callback;

    static final class Pack {
        final PackSources.Source source;
        String state = "idle";
        String error = "";
        String tag = "";
        PackManifest manifest;
        final Map<String, List<PackDiff.Segment>> segments = new LinkedHashMap<>();
        final Map<String, boolean[]> choices = new LinkedHashMap<>();
        int conflicts;

        Pack(PackSources.Source source) { this.source = source; }

        String app() { return manifest == null ? "" : manifest.app; }
        String version() { return manifest == null ? "" : manifest.version; }
    }

    ConfigPacks(Context context) {
        this.context = context;
        File root = Environment.getExternalStorageDirectory();
        File state = new File(context.getFilesDir(), "config-packs");
        this.store = new PackStore(root, state);
        loadSources();
    }

    /** Reads the pack list once; a broken file fails every pack loudly instead of guessing. */
    private synchronized void loadSources() {
        try {
            List<String> lines = Files.readAllLines(new File(SOURCES).toPath(), StandardCharsets.UTF_8);
            for (PackSources.Source source : PackSources.parse(lines)) {
                packs.put(source.id, new Pack(source));
            }
        } catch (IOException | PackSources.Invalid e) {
            sourcesError = SOURCES + ": " + e.getMessage();
            Log.w(TAG, sourcesError);
        }
    }

    void start() {
        LauncherApps launcher = context.getSystemService(LauncherApps.class);
        if (launcher != null) {
            callback = new LauncherApps.Callback() {
                @Override
                public void onPackageRemoved(String pkg, UserHandle user) { }

                @Override
                public void onPackageAdded(String pkg, UserHandle user) {
                    // A pack configures the app right after Obtainium installs it.
                    if (targets(pkg)) refresh();
                }

                @Override
                public void onPackageChanged(String pkg, UserHandle user) { }

                @Override
                public void onPackagesAvailable(String[] pkgs, UserHandle user, boolean replacing) { }

                @Override
                public void onPackagesUnavailable(String[] pkgs, UserHandle user, boolean replacing) { }
            };
            launcher.registerCallback(callback);
        }
        refresh();
    }

    void stop() {
        LauncherApps launcher = context.getSystemService(LauncherApps.class);
        if (launcher != null && callback != null) launcher.unregisterCallback(callback);
        callback = null;
        worker.shutdownNow();
    }

    private synchronized boolean targets(String pkg) {
        boolean known = false;
        for (Pack pack : packs.values()) {
            if (!pack.app().isEmpty()) {
                known = true;
                if (pack.app().equals(pkg)) return true;
            }
        }
        return !known;
    }

    boolean autoApply() {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(AUTO, true);
    }

    void setAutoApply(boolean enabled) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putBoolean(AUTO, enabled).apply();
    }

    /** Starts the network pass in the background; false when one is already running. */
    synchronized boolean refresh() {
        if (loading) return false;
        if (packs.isEmpty()) return false;
        loading = true;
        for (Pack pack : packs.values()) pack.state = "checking";
        worker.execute(this::loadAll);
        return true;
    }

    private void loadAll() {
        PackClient client = new PackClient(API, new PackClient.HttpsTransport());
        synchronized (this) {
            for (Pack pack : packs.values()) {
                try {
                    PackClient.Release release = client.latest(pack.source);
                    pack.tag = release.tag;
                    String seen = store.seen(pack.source.id);
                    if (seen != null && !PackClient.newer(release.tag, seen)) {
                        pack.state = "uptodate";
                        continue;
                    }
                    byte[] archive = client.fetch(release);
                    PackArchive.Content content = PackArchive.read(archive);
                    if (!content.manifest.id.equals(pack.source.id)) {
                        throw new PackClient.Invalid("the pack calls itself " + content.manifest.id
                            + ", not " + pack.source.id);
                    }
                    adopt(pack, content);
                } catch (IOException | PackClient.Invalid | PackArchive.Invalid
                        | PackStore.Invalid e) {
                    pack.error = e.getMessage();
                    pack.state = "error";
                    Log.w(TAG, pack.source.id + ": " + e.getMessage());
                }
            }
        }
        main.post(() -> {
            synchronized (ConfigPacks.this) { loading = false; }
        });
    }

    /** Compares the pack with the current files; writes the absent ones when auto-apply is on. */
    private void adopt(Pack pack, PackArchive.Content content)
            throws IOException, PackStore.Invalid, PackArchive.Invalid {
        pack.manifest = content.manifest;
        pack.segments.clear();
        pack.choices.clear();
        pack.conflicts = 0;
        boolean auto = autoApply();
        for (PackManifest.Entry entry : content.manifest.files) {
            byte[] wanted = content.files.get(entry.source);
            File target = store.resolve(entry.dest);
            byte[] current = store.read(target);
            if (current != null && !PackDiff.isText(current)) {
                throw new PackArchive.Invalid("the current " + entry.dest + " is not a text file");
            }
            if (current != null && Arrays.equals(current, wanted)) {
                store.recordApplied(pack.source.id, content.manifest.version, entry.dest,
                    PackStore.sha256(wanted));
                continue;
            }
            List<PackDiff.Segment> segments = current == null
                ? PackDiff.diff(List.of(), PackDiff.lines(PackDiff.text(wanted)))
                : PackDiff.diff(PackDiff.lines(PackDiff.text(current)),
                    PackDiff.lines(PackDiff.text(wanted)));
            if (current == null && auto) {
                // Nothing to keep: the app has no settings yet, so the pack is silent.
                store.write(target, wanted);
                store.recordApplied(pack.source.id, content.manifest.version, entry.dest,
                    PackStore.sha256(wanted));
                continue;
            }
            pack.segments.put(entry.dest, segments);
            pack.choices.put(entry.dest, new boolean[countChanges(segments)]);
            pack.conflicts++;
        }
        if (pack.conflicts == 0) {
            store.markSeen(pack.source.id, pack.tag);
            pack.state = "applied";
        } else {
            pack.state = "pending";
        }
        pack.error = "";
    }

    private static int countChanges(List<PackDiff.Segment> segments) {
        int count = 0;
        for (PackDiff.Segment segment : segments) {
            if (segment.change) count++;
        }
        return count;
    }

    synchronized boolean setHunk(String id, String dest, int index, String side) {
        Pack pack = packs.get(id);
        if (pack == null) return false;
        boolean[] choices = pack.choices.get(dest);
        if (choices == null || index < 0 || index >= choices.length) return false;
        if (!"pack".equals(side) && !"base".equals(side)) return false;
        choices[index] = "pack".equals(side);
        return true;
    }

    synchronized boolean apply(String id) {
        Pack pack = packs.get(id);
        if (pack == null || pack.manifest == null) return false;
        try {
            for (PackManifest.Entry entry : pack.manifest.files) {
                List<PackDiff.Segment> segments = pack.segments.get(entry.dest);
                File target = store.resolve(entry.dest);
                byte[] current = store.read(target);
                byte[] result;
                if (segments == null) {
                    if (current == null) return false; // a file the load could not see
                    result = current;
                } else {
                    String merged = PackDiff.merge(segments, pack.choices.get(entry.dest));
                    result = merged.getBytes(StandardCharsets.UTF_8);
                    if (current != null && Arrays.equals(result, current)) continue;
                    store.write(target, result);
                }
                store.recordApplied(id, pack.manifest.version, entry.dest, PackStore.sha256(result));
            }
            store.markSeen(id, pack.tag);
            pack.state = "applied";
            pack.conflicts = 0;
            pack.segments.clear();
            pack.choices.clear();
            return true;
        } catch (IOException | PackStore.Invalid e) {
            pack.error = e.getMessage();
            pack.state = "error";
            Log.w(TAG, id + ": " + e.getMessage());
            return false;
        }
    }

    /** Keeps every current line: records the tag so the pack is not offered again. */
    synchronized boolean deny(String id) {
        Pack pack = packs.get(id);
        if (pack == null) return false;
        try {
            store.markSeen(id, pack.tag);
        } catch (IOException e) {
            pack.error = e.getMessage();
            pack.state = "error";
            return false;
        }
        pack.segments.clear();
        pack.choices.clear();
        pack.conflicts = 0;
        pack.state = "denied";
        return true;
    }

    synchronized String statusJson() {
        StringBuilder out = new StringBuilder("[");
        boolean first = true;
        for (Pack pack : packs.values()) {
            if (!first) out.append(',');
            first = false;
            out.append("{\"id\":").append(quote(pack.source.id))
               .append(",\"repo\":").append(quote(pack.source.repo))
               .append(",\"app\":").append(quote(pack.app()))
               .append(",\"version\":").append(quote(pack.version()))
               .append(",\"tag\":").append(quote(pack.tag))
               .append(",\"state\":").append(quote(pack.state))
               .append(",\"error\":").append(quote(pack.error))
               .append(",\"files\":").append(pack.manifest == null ? 0 : pack.manifest.files.size())
               .append(",\"conflicts\":").append(pack.conflicts)
               .append('}');
        }
        out.append(']');
        if (!sourcesError.isEmpty() && packs.isEmpty()) {
            return "[{\"id\":\"\",\"state\":\"error\",\"error\":" + quote(sourcesError) + "}]";
        }
        return out.toString();
    }

    synchronized String detailJson(String id) {
        Pack pack = packs.get(id);
        if (pack == null) return "{\"error\":" + quote("unknown pack " + id) + "}";
        StringBuilder out = new StringBuilder();
        out.append("{\"id\":").append(quote(pack.source.id))
           .append(",\"app\":").append(quote(pack.app()))
           .append(",\"version\":").append(quote(pack.version()))
           .append(",\"tag\":").append(quote(pack.tag))
           .append(",\"state\":").append(quote(pack.state))
           .append(",\"error\":").append(quote(pack.error))
           .append(",\"auto\":").append(autoApply())
           .append(",\"files\":[");
        if (pack.manifest != null) {
            boolean first = true;
            for (PackManifest.Entry entry : pack.manifest.files) {
                if (!first) out.append(',');
                first = false;
                List<PackDiff.Segment> segments = pack.segments.get(entry.dest);
                out.append("{\"dest\":").append(quote(entry.dest))
                   .append(",\"state\":").append(quote(segments == null ? "same" : "conflict"))
                   .append(",\"segments\":");
                if (segments == null) {
                    out.append("[{\"same\":true,\"lines\":[]}]");
                } else {
                    appendSegments(out, segments, pack.choices.get(entry.dest));
                }
                out.append('}');
            }
        }
        out.append("]}");
        return out.toString();
    }

    private static void appendSegments(StringBuilder out, List<PackDiff.Segment> segments,
            boolean[] choices) {
        out.append('[');
        boolean first = true;
        for (PackDiff.Segment segment : segments) {
            if (!first) out.append(',');
            first = false;
            if (!segment.change) {
                out.append("{\"same\":true,\"lines\":");
                appendLines(out, segment.base);
                out.append('}');
                continue;
            }
            out.append("{\"change\":").append(segment.index)
               .append(",\"side\":").append(quote(choices[segment.index] ? "pack" : "base"))
               .append(",\"base\":");
            appendLines(out, segment.base);
            out.append(",\"pack\":");
            appendLines(out, segment.pack);
            out.append('}');
        }
        out.append(']');
    }

    private static void appendLines(StringBuilder out, List<String> lines) {
        out.append('[');
        for (int i = 0; i < lines.size(); i++) {
            if (i > 0) out.append(',');
            out.append(quote(lines.get(i)));
        }
        out.append(']');
    }

    private static String quote(String value) {
        if (value == null) return "\"\"";
        StringBuilder out = new StringBuilder(value.length() + 2);
        out.append('"');
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            switch (c) {
                case '"': out.append("\\\""); break;
                case '\\': out.append("\\\\"); break;
                case '\n': out.append("\\n"); break;
                case '\r': out.append("\\r"); break;
                case '\t': out.append("\\t"); break;
                default:
                    if (c < 0x20) out.append(String.format("\\u%04x", (int) c));
                    else out.append(c);
            }
        }
        out.append('"');
        return out.toString();
    }
}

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
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Config packs on the device (tk-98547f): resolves the mirror releases named by
 * config-packs.sources, merges every pack file with what is on disk, keeps the
 * base snapshot of what the previous pack actually applied, and records what it did.
 * The network, the merge and the file logic live in PackClient, PackMerge,
 * PackApply and PackStore, which the host tests exercise; this class only wires
 * them to Android (shared storage root, LauncherApps install callback,
 * preferences).
 *
 * The merge never asks a question: a line the user changed is never touched and
 * every other line takes the new pack. The screen only reports the outcome, per
 * file, with a pack-level apply-all / deny-all.
 *
 * v1 writes shared storage only (/storage/emulated/0 and Android/data/&lt;pkg&gt;).
 * An app's private /data/data configuration is out of scope: it needs the
 * UID/MLS writer helper (docs/Technique-Config-Packs.md).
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
    private String forcePackage;
    private LauncherApps.Callback callback;

    static final class Pack {
        final PackSources.Source source;
        String state = "idle";
        String error = "";
        String tag = "";
        PackManifest manifest;
        /** Pack bytes of a release waiting for the user; dropped once applied or denied. */
        Map<String, byte[]> files;
        /** What the merge did or would do, per destination. */
        final Map<String, PackApply.Result> report = new LinkedHashMap<>();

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
                    refresh(pkg);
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
        refresh(null);
    }

    void stop() {
        LauncherApps launcher = context.getSystemService(LauncherApps.class);
        if (launcher != null && callback != null) launcher.unregisterCallback(callback);
        callback = null;
        worker.shutdownNow();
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
        return refresh((String) null);
    }

    /** Re-checks after an install: a pack targeting the package is adopted even at a seen tag. */
    private synchronized boolean refresh(String installed) {
        if (loading) return false;
        if (packs.isEmpty()) return false;
        loading = true;
        forcePackage = installed;
        for (Pack pack : packs.values()) pack.state = "checking";
        worker.execute(this::loadAll);
        return true;
    }

    private void loadAll() {
        String installed;
        synchronized (this) { installed = forcePackage; }
        PackClient client = new PackClient(API, new PackClient.HttpsTransport());
        synchronized (this) {
            for (Pack pack : packs.values()) {
                try {
                    PackClient.Release release = client.latest(pack.source);
                    pack.tag = release.tag;
                    String seen = store.seen(pack.source.id);
                    boolean seenTag = seen != null && !PackClient.newer(release.tag, seen);
                    // A pack the freshly installed app belongs to is adopted again
                    // so its settings land right after the install, even when the
                    // release tag did not move; apps.tsv remembers the package.
                    boolean forInstall = installed != null
                        && (installed.equals(pack.app())
                            || installed.equals(store.packApp(pack.source.id)));
                    if (seenTag && !forInstall) {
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

    /** Merges the pack with the files on disk, applying it at once when auto-apply is on. */
    private void adopt(Pack pack, PackArchive.Content content)
            throws IOException, PackStore.Invalid, PackArchive.Invalid {
        pack.manifest = content.manifest;
        pack.files = content.files;
        boolean auto = autoApply();
        applyPlan(pack, content.files, auto);
        store.recordApp(pack.source.id, content.manifest.app);
        if (auto) {
            store.markSeen(pack.source.id, pack.tag);
            pack.state = "applied";
            pack.files = null;
        } else {
            pack.state = "pending";
        }
        pack.error = "";
    }

    /**
     * Plans every destination (and every file the pack dropped), then writes the
     * plan when asked. Planning reads the base snapshot and checks its digest;
     * a base that does not match refuses the pack instead of merging blindly.
     */
    private void applyPlan(Pack pack, Map<String, byte[]> files, boolean write)
            throws IOException, PackStore.Invalid, PackArchive.Invalid {
        String id = pack.source.id;
        Map<String, PackStore.Applied> applied = store.applied(id);
        Set<String> declared = new HashSet<>();
        Map<String, PackApply.Result> planned = new LinkedHashMap<>();
        Map<String, File> targets = new LinkedHashMap<>();
        for (PackManifest.Entry entry : pack.manifest.files) {
            File target = store.resolve(entry.dest);
            byte[] ours = store.read(target);
            if (ours != null && !PackDiff.isText(ours)) {
                throw new PackStore.Invalid("the current " + entry.dest + " is not a text file");
            }
            byte[] snapshot = baseOf(applied, id, entry.dest);
            byte[] wanted = files.get(entry.source);
            declared.add(entry.dest);
            planned.put(entry.dest, PackApply.plan(snapshot, ours, wanted));
            targets.put(entry.dest, target);
        }
        List<String> dropped = new ArrayList<>();
        for (String dest : applied.keySet()) {
            if (declared.contains(dest)) continue;
            File target = store.resolve(dest);
            byte[] ours = store.read(target);
            byte[] snapshot = baseOf(applied, id, dest);
            planned.put(dest, new PackApply.Result(PackApply.removal(snapshot, ours), null, 0, 0, 0, null));
            targets.put(dest, target);
            dropped.add(dest);
        }
        pack.report.clear();
        pack.report.putAll(planned);
        if (!write) return;

        for (PackManifest.Entry entry : pack.manifest.files) {
            PackApply.Result result = planned.get(entry.dest);
            if (PackApply.SKIP.equals(result.status) || PackApply.KEEP.equals(result.status)
                    || PackApply.LARGE.equals(result.status)) continue;
            if (PackApply.CREATE.equals(result.status) || PackApply.UPDATE.equals(result.status)) {
                store.write(targets.get(entry.dest), result.bytes);
            }
            // result.base holds the previous base with only the pack changes
            // that were applied: a deferred region stays open to a later pack.
            store.writeBase(id, entry.dest, result.base);
            store.recordApplied(id, pack.manifest.version, entry.dest,
                PackStore.sha256(result.base));
        }
        for (String dest : dropped) {
            String status = planned.get(dest).status;
            if (PackApply.DELETE.equals(status)) {
                Files.deleteIfExists(targets.get(dest).toPath());
            }
            if (PackApply.DELETE.equals(status) || PackApply.GONE.equals(status)) {
                store.deleteBase(id, dest);
                store.removeApplied(id, dest);
            }
        }
    }

    /** The previous pack's bytes for a destination, verified against its recorded digest. */
    private byte[] baseOf(Map<String, PackStore.Applied> applied, String id, String dest)
            throws IOException, PackStore.Invalid {
        PackStore.Applied record = applied.get(dest);
        if (record == null) return null;
        return store.readBase(id, dest, record.sha256);
    }

    /** Applies the plan of a pack the user reviewed; false when there is nothing to apply. */
    synchronized boolean apply(String id) {
        Pack pack = packs.get(id);
        if (pack == null || pack.manifest == null || pack.files == null) return false;
        try {
            applyPlan(pack, pack.files, true);
            store.recordApp(id, pack.manifest.app);
            store.markSeen(id, pack.tag);
            pack.state = "applied";
            pack.error = "";
            pack.files = null;
            return true;
        } catch (IOException | PackStore.Invalid | PackArchive.Invalid e) {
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
        pack.files = null;
        pack.report.clear();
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
               .append(",\"files\":").append(pack.report.size())
               .append(",\"changes\":").append(changes(pack))
               .append('}');
        }
        out.append(']');
        if (!sourcesError.isEmpty() && packs.isEmpty()) {
            return "[{\"id\":\"\",\"state\":\"error\",\"error\":" + quote(sourcesError) + "}]";
        }
        return out.toString();
    }

    private static int changes(Pack pack) {
        int count = 0;
        for (PackApply.Result result : pack.report.values()) {
            if (PackApply.CREATE.equals(result.status) || PackApply.UPDATE.equals(result.status)
                    || PackApply.DELETE.equals(result.status)) {
                count++;
            }
        }
        return count;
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
        boolean first = true;
        for (Map.Entry<String, PackApply.Result> entry : pack.report.entrySet()) {
            if (!first) out.append(',');
            first = false;
            PackApply.Result result = entry.getValue();
            out.append("{\"dest\":").append(quote(entry.getKey()))
               .append(",\"status\":").append(quote(result.status))
               .append(",\"kept\":").append(result.kept)
               .append(",\"updated\":").append(result.updated)
               .append(",\"added\":").append(result.added)
               .append('}');
        }
        out.append("]}");
        return out.toString();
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

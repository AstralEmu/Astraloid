// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.LauncherApps;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.net.ConnectivityManager;
import android.net.NetworkCapabilities;
import android.net.Network;
import android.os.Handler;
import android.os.Looper;
import android.os.UserHandle;
import android.util.Base64;
import android.util.Log;

import java.io.ByteArrayOutputStream;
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
 * Config packs on the device (tk-98547f, tk-99f2e6): reads the releases of the
 * mirrors named by config-packs.sources, detects a pack for every installed app
 * (an asset named <package id>.zip, taken from the newest release holding it),
 * merges every pack file with what is on disk, keeps the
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
    /** The bounded backoff of a failed pass: 30 s, then doubled, never past 10 min. */
    private static final long RETRY_FIRST_MS = 30_000;
    private static final long RETRY_MAX_MS = 600_000;
    /** Packs the user downloaded: only these are ever updated, never a new one. */
    private static final String LINKED = "config_packs_linked";
    private static final int ICON_PX = 64;
    private static final String[] PALETTES = {"system_accent1", "system_neutral1", "system_neutral2"};
    private static final int[] TONES = {0, 10, 50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 1000};
    // The framework only exposes 13 tones per palette, while Material 3 roles use
    // tones such as 98, 94, 12, 6, 30, 80; those tone resources do not exist.
    // The role resources (system_<role>_light / _dark) do, and they already carry
    // the right tone, so the UI reads the roles and falls back to the tones.
    private static final String[] ROLES = {
        "surface", "surface_bright", "surface_dim", "surface_container_lowest",
        "surface_container_low", "surface_container", "surface_container_high",
        "surface_container_highest", "surface_variant", "on_surface", "on_surface_variant",
        "outline", "outline_variant", "primary", "on_primary", "primary_container",
        "on_primary_container", "secondary", "on_secondary", "secondary_container",
        "on_secondary_container", "tertiary", "on_tertiary", "tertiary_container",
        "on_tertiary_container", "error", "on_error", "error_container",
        "on_error_container", "inverse_surface", "inverse_on_surface", "inverse_primary",
        "scrim", "surface_tint"
    };

    private final Context context;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final PackClient client;
    private final PackStore store;
    private final PackFiles files;
    private final Map<String, Pack> packs = new LinkedHashMap<>();
    private final List<PackSources.Source> sources = new ArrayList<>();
    private final Map<String, String> mirrorErrors = new LinkedHashMap<>();
    private String sourcesError = "";
    private final PackRefresh pass = new PackRefresh();
    /** The scheduled retry of a failed pass; at most one waits. */
    private final Runnable retry = this::retried;
    private boolean retryPending;
    private long retryMs;
    /** The VALIDATED state the callback last saw: only its transition is a trigger. */
    private boolean validatedLink;
    private ConnectivityManager.NetworkCallback network;
    private String forcePackage;
    private LauncherApps.Callback callback;

    static final class Pack {
        /** The Android package id: the asset name, pack.json "pack" and "app". */
        final String id;
        final PackSources.Source source;
        /** The release this pack was detected in; downloaded only when the user asks. */
        PackClient.Entry entry;
        /** App name and icon (PNG, base64), read once from the PackageManager. */
        String label;
        String icon;
        String state = "idle";
        String error = "";
        String tag = "";
        PackManifest manifest;
        /** Pack bytes of a release waiting for the user; dropped once applied or denied. */
        Map<String, byte[]> files;
        /** What the merge did or would do, per destination. */
        final Map<String, PackApply.Result> report = new LinkedHashMap<>();

        Pack(String id, PackSources.Source source) {
            this.id = id;
            this.source = source;
        }

        String version() { return manifest == null ? "" : manifest.version; }
    }

    ConfigPacks(Context context) {
        this(context, new File(SOURCES), new PackClient(API, new PackClient.HttpsTransport()));
    }

    /** Host tests point the mirror list and the network at their own. */
    ConfigPacks(Context context, File sourceList, PackClient client) {
        this.context = context;
        this.client = client;
        File state = new File(context.getFilesDir(), "config-packs");
        // Destinations go through the pack writer: this store only holds the state.
        this.store = new PackStore(state, state);
        this.files = new PackFiles(context);
        loadSources(sourceList);
    }

    /** Reads the mirror list once; a broken file fails loudly instead of guessing. */
    private synchronized void loadSources(File list) {
        try {
            List<String> lines = Files.readAllLines(list.toPath(), StandardCharsets.UTF_8);
            sources.addAll(PackSources.parse(lines));
        } catch (IOException | PackSources.Invalid e) {
            sourcesError = list + ": " + e.getMessage();
            Log.w(TAG, sourcesError);
        }
    }

    void start() {
        LauncherApps launcher = context.getSystemService(LauncherApps.class);
        if (launcher != null) {
            callback = new LauncherApps.Callback() {
                @Override
                public void onPackageRemoved(String pkg, UserHandle user) {
                    // An app that is gone has no pack to offer.
                    synchronized (ConfigPacks.this) { packs.remove(pkg); }
                }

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
        // The first pass may run before the console is online.
        ConnectivityManager connectivity = context.getSystemService(ConnectivityManager.class);
        if (connectivity != null) {
            network = new ConnectivityManager.NetworkCallback() {
                @Override
                public void onCapabilitiesChanged(Network changed, NetworkCapabilities caps) {
                    boolean validated = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED);
                    if (!validated) {
                        validatedLink = false;
                        return;
                    }
                    // Only the transition counts: a bare onAvailable answers before
                    // the DNS of the new network resolves (console measure, tk-211b50).
                    if (validatedLink) return;
                    validatedLink = true;
                    synchronized (ConfigPacks.this) {
                        if (pass.running()) pass.validated();
                        else if (pass.failed()) refresh();
                    }
                }
            };
            connectivity.registerDefaultNetworkCallback(network);
        }
    }

    void stop() {
        LauncherApps launcher = context.getSystemService(LauncherApps.class);
        if (launcher != null && callback != null) launcher.unregisterCallback(callback);
        callback = null;
        ConnectivityManager connectivity = context.getSystemService(ConnectivityManager.class);
        if (connectivity != null && network != null) {
            connectivity.unregisterNetworkCallback(network);
        }
        network = null;
        synchronized (this) {
            cancelRetry();
            retryMs = 0;
            validatedLink = false;
        }
        worker.shutdownNow();
    }

    private boolean isLinked(String id) {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getStringSet(LINKED, new HashSet<>()).contains(id);
    }

    private void setLinked(String id, boolean linked) {
        // getStringSet hands back the stored set: edit a copy.
        Set<String> next = new HashSet<>(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getStringSet(LINKED, new HashSet<>()));
        if (linked) next.add(id); else next.remove(id);
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putStringSet(LINKED, next).apply();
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
        // A check that ends after stop() must not queue its retry on the stopped loader.
        if (sources.isEmpty() || worker.isShutdown()) return false;
        if (!pass.start()) return false;
        forcePackage = installed;
        for (Pack pack : packs.values()) if (isLinked(pack.id)) pack.state = "checking";
        worker.execute(this::runLoad);
        return true;
    }

    private boolean installed(String pkg) {
        try {
            context.getPackageManager().getPackageInfo(pkg, 0);
            return true;
        } catch (PackageManager.NameNotFoundException e) {
            return false;
        }
    }

    /** The loader thread never dies: whatever goes wrong is logged and the check ends. */
    private void runLoad() {
        Log.i(TAG, "packs: check start");
        boolean failed = true;
        try {
            failed = !loadAll();
        } catch (RuntimeException e) {
            Log.e(TAG, "pack check failed", e);
        } finally {
            final boolean failure = failed;
            main.post(() -> ended(failure));
        }
    }

    /** One pass ended: the summary line and the retry policy. The immediate retry
     *  is only the VALIDATED transition the pass saw; other failures wait for a
     *  bounded backoff, starting 30 s, doubled, capped at 10 min; a success cancels it. */
    private synchronized void ended(boolean failure) {
        Log.i(TAG, failure ? "packs: check failed" : "packs: check ok");
        pass.end(failure);
        if (failure) {
            scheduleRetry();
            if (pass.validatedDue()) refresh();
        } else {
            cancelRetry();
            retryMs = 0;
        }
    }

    /** Schedules the next attempt of a failed pass: doubled from the last one, capped,
     *  and never queued on a stopped loader. */
    private synchronized void scheduleRetry() {
        if (worker.isShutdown()) return;
        long delay = retryMs == 0 ? RETRY_FIRST_MS : Math.min(retryMs * 2, RETRY_MAX_MS);
        retryMs = delay;
        main.removeCallbacks(retry);
        main.postDelayed(retry, delay);
        retryPending = true;
    }

    private synchronized void cancelRetry() {
        retryPending = false;
        main.removeCallbacks(retry);
    }

    /** The backoff timer: a failed pass runs again, unless a fresh check holds the slot. */
    private synchronized void retried() {
        retryPending = false;
        if (pass.failed()) refresh();
    }

    /** One pass; false when a mirror or a pack could not be fetched. The network
     *  is never used under the monitor: the page reads statusJson() meanwhile. */
    private boolean loadAll() {
        String installed;
        synchronized (this) { installed = forcePackage; }
        Map<String, PackClient.Entry> offers = new LinkedHashMap<>();
        Map<String, PackSources.Source> from = new LinkedHashMap<>();
        Map<String, String> errors = new LinkedHashMap<>();
        for (PackSources.Source source : sources) {
            try {
                for (PackClient.Entry entry : client.catalog(source).available(this::installed)) {
                    // The first mirror listed that holds a package provides it.
                    if (offers.putIfAbsent(entry.pkg, entry) == null) from.put(entry.pkg, source);
                }
            } catch (IOException | PackClient.Invalid | RuntimeException e) {
                errors.put(source.repo, String.valueOf(e.getMessage()));
                Log.w(TAG, source.repo + ": " + e.getMessage());
            }
        }
        boolean ok = errors.isEmpty();
        for (Pack pack : publish(offers, from, errors, installed)) {
            ok &= load(pack);
        }
        return ok;
    }

    /** Lists the offered packs before any of them is downloaded, with their name
     *  and icon already read; returns the linked ones that have to be fetched. */
    private synchronized List<Pack> publish(Map<String, PackClient.Entry> offers,
            Map<String, PackSources.Source> from, Map<String, String> errors, String installed) {
        Map<String, Pack> next = new LinkedHashMap<>();
        List<Pack> stale = new ArrayList<>();
        for (PackClient.Entry entry : offers.values()) {
            Pack pack = packs.get(entry.pkg);
            if (pack == null) pack = new Pack(entry.pkg, from.get(entry.pkg));
            pack.entry = entry;
            pack.tag = entry.tag;
            next.put(entry.pkg, pack);
            label(pack);
            icon(pack);
            // A pack the user did not download is only listed: nothing is fetched.
            // "checking" here is a download queued behind this pass.
            if (!isLinked(pack.id)) {
                if (!"checking".equals(pack.state)) {
                    pack.state = "available";
                    pack.error = "";
                }
                continue;
            }
            String seen;
            try {
                seen = store.seen(pack.id);
            } catch (IOException e) {
                pack.state = "error";
                pack.error = String.valueOf(e.getMessage());
                Log.w(TAG, pack.id + ": " + e.getMessage());
                continue;
            }
            // The pack of a freshly installed app is adopted again so its
            // settings land right after the install, even at a seen tag.
            if (seen != null && !PackClient.newer(entry.tag, seen) && !pack.id.equals(installed)) {
                pack.state = "uptodate";
                pack.error = "";
            } else {
                pack.state = "checking";
                stale.add(pack);
            }
        }
        packs.clear();
        packs.putAll(next);
        mirrorErrors.clear();
        mirrorErrors.putAll(errors);
        return stale;
    }

    private boolean load(Pack pack) {
        try {
            PackClient.Release release = client.release(pack.entry);
            PackArchive.Content content = PackArchive.read(client.fetch(release));
            content.manifest.requirePackage(pack.id);
            synchronized (this) {
                // Unlinked or uninstalled while it was downloading: nothing to apply.
                if (packs.get(pack.id) == pack && isLinked(pack.id)) adopt(pack, content, false);
            }
            return true;
        } catch (IOException | PackClient.Invalid | PackArchive.Invalid | PackStore.Invalid
                | PackManifest.Invalid | RuntimeException e) {
            synchronized (this) {
                pack.error = String.valueOf(e.getMessage());
                pack.state = "error";
            }
            Log.w(TAG, pack.id + ": " + e.getMessage());
            return false;
        }
    }

    /**
     * Merges the pack with the files on disk, applying it at once when auto
     * update is on or when the user asked for this very download.
     */
    private void adopt(Pack pack, PackArchive.Content content, boolean requested)
            throws IOException, PackStore.Invalid, PackArchive.Invalid {
        pack.manifest = content.manifest;
        pack.files = content.files;
        boolean auto = requested || autoApply();
        applyPlan(pack, content.files, auto);
        if (auto) {
            store.markSeen(pack.id, pack.tag);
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
        String id = pack.id;
        Map<String, PackStore.Applied> applied = store.applied(id);
        Set<String> declared = new HashSet<>();
        Map<String, PackApply.Result> planned = new LinkedHashMap<>();
        for (PackManifest.Entry entry : pack.manifest.files) {
            byte[] ours = this.files.read(pack.id, entry.dest);
            if (ours != null && !PackDiff.isText(ours)) {
                throw new PackStore.Invalid("the current " + entry.dest + " is not a text file");
            }
            byte[] snapshot = baseOf(applied, id, entry.dest);
            byte[] wanted = files.get(entry.source);
            declared.add(entry.dest);
            planned.put(entry.dest, PackApply.plan(snapshot, ours, wanted));
        }
        List<String> dropped = new ArrayList<>();
        for (String dest : applied.keySet()) {
            if (declared.contains(dest)) continue;
            byte[] ours = this.files.read(pack.id, dest);
            byte[] snapshot = baseOf(applied, id, dest);
            planned.put(dest, new PackApply.Result(PackApply.removal(snapshot, ours), null, 0, 0, 0, null));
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
                this.files.write(id, entry.dest, result.bytes);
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
                this.files.delete(id, dest);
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

    /** Downloads one pack the user picked, merges it and links it to auto update. */
    synchronized boolean download(String id) {
        Pack pack = packs.get(id);
        if (pack == null || pack.entry == null || isLinked(id) || "checking".equals(pack.state)) {
            return false;
        }
        pack.state = "checking";
        pack.error = "";
        final PackClient.Entry entry = pack.entry;
        worker.execute(() -> runDownload(pack, entry));
        return true;
    }

    private void runDownload(Pack pack, PackClient.Entry entry) {
        try {
            PackClient.Release release = client.release(entry);
            PackArchive.Content content = PackArchive.read(client.fetch(release));
            content.manifest.requirePackage(pack.id);
            synchronized (this) {
                pack.tag = entry.tag;
                adopt(pack, content, true);
                setLinked(pack.id, true);
            }
        } catch (IOException | PackClient.Invalid | PackArchive.Invalid | PackStore.Invalid
                | PackManifest.Invalid | RuntimeException e) {
            synchronized (this) {
                pack.error = String.valueOf(e.getMessage());
                pack.state = "error";
            }
            Log.w(TAG, pack.id + ": " + e.getMessage());
        }
    }

    /** Stops auto update of a pack: it stays on disk as applied and is listed as not downloaded. */
    synchronized boolean unlink(String id) {
        Pack pack = packs.get(id);
        if (pack == null || !isLinked(id)) return false;
        setLinked(id, false);
        pack.files = null;
        pack.report.clear();
        pack.error = "";
        pack.state = "available";
        return true;
    }

    /** Applies the plan of a pack the user reviewed; false when there is nothing to apply. */
    synchronized boolean apply(String id) {
        Pack pack = packs.get(id);
        if (pack == null || pack.manifest == null || pack.files == null) return false;
        try {
            applyPlan(pack, pack.files, true);
            store.markSeen(id, pack.tag);
            pack.state = "applied";
            pack.error = "";
            pack.files = null;
            return true;
        } catch (IOException | PackStore.Invalid | PackArchive.Invalid | RuntimeException e) {
            pack.error = String.valueOf(e.getMessage());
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
        } catch (IOException | RuntimeException e) {
            pack.error = String.valueOf(e.getMessage());
            pack.state = "error";
            return false;
        }
        pack.files = null;
        pack.report.clear();
        pack.state = "denied";
        return true;
    }

    /** True while a pass runs: an empty list is not an answer yet. */
    boolean isLoading() {
        return pass.running();
    }

    /** True when the last pass failed and none runs: the page may retry it on open. */
    boolean lastFailed() {
        return pass.failed();
    }

    /** The scheduled backoff timer, for the host test; null when none waits. */
    synchronized Runnable pendingRetry() {
        return retryPending ? retry : null;
    }

    /** The delay the scheduled backoff timer waits for, for the host test. */
    synchronized long retryDelay() {
        return retryMs;
    }

    synchronized String statusJson() {
        StringBuilder out = new StringBuilder("[");
        boolean first = true;
        for (Pack pack : packs.values()) {
            if (!first) out.append(',');
            first = false;
            out.append("{\"id\":").append(quote(pack.id))
               .append(",\"repo\":").append(quote(pack.source.repo))
               .append(",\"version\":").append(quote(pack.version()))
               .append(",\"tag\":").append(quote(pack.tag))
               .append(",\"state\":").append(quote(pack.state))
               .append(",\"linked\":").append(isLinked(pack.id))
               .append(",\"label\":").append(quote(label(pack)))
               .append(",\"icon\":").append(quote(icon(pack)))
               .append(",\"error\":").append(quote(pack.error))
               .append(",\"files\":").append(pack.report.size())
               .append(",\"changes\":").append(changes(pack))
               .append('}');
        }
        for (Map.Entry<String, String> failed : mirrorErrors.entrySet()) {
            if (!first) out.append(',');
            first = false;
            out.append("{\"id\":\"\",\"repo\":").append(quote(failed.getKey()))
               .append(",\"state\":\"error\",\"error\":").append(quote(failed.getValue()))
               .append('}');
        }
        if (!sourcesError.isEmpty()) {
            if (!first) out.append(',');
            out.append("{\"id\":\"\",\"state\":\"error\",\"error\":")
               .append(quote(sourcesError)).append('}');
        }
        out.append(']');
        return out.toString();
    }

    /** The app name as the launcher shows it; the package id when it cannot be read. */
    private String label(Pack pack) {
        if (pack.label == null) {
            PackageManager pm = context.getPackageManager();
            try {
                ApplicationInfo info = pm.getApplicationInfo(pack.id, 0);
                pack.label = String.valueOf(info.loadLabel(pm));
            } catch (PackageManager.NameNotFoundException e) {
                return pack.id;
            }
        }
        return pack.label;
    }

    /** The app icon as a small base64 PNG; empty when it cannot be read (the UI draws a letter). */
    private String icon(Pack pack) {
        if (pack.icon == null) {
            try {
                Drawable drawable = context.getPackageManager().getApplicationIcon(pack.id);
                Bitmap bitmap = Bitmap.createBitmap(ICON_PX, ICON_PX, Bitmap.Config.ARGB_8888);
                Canvas canvas = new Canvas(bitmap);
                drawable.setBounds(0, 0, ICON_PX, ICON_PX);
                drawable.draw(canvas);
                ByteArrayOutputStream png = new ByteArrayOutputStream();
                bitmap.compress(Bitmap.CompressFormat.PNG, 100, png);
                bitmap.recycle();
                pack.icon = Base64.encodeToString(png.toByteArray(), Base64.NO_WRAP);
            } catch (PackageManager.NameNotFoundException | RuntimeException e) {
                return "";
            }
        }
        return pack.icon;
    }

    /** The system (Material You) palette as
     *  {"system_accent1":{"200":"#rrggbb",...},...,"roles":{"surface":{"light":"#rrggbb","dark":"#rrggbb"},...}}. */
    String paletteJson() {
        StringBuilder out = new StringBuilder("{");
        boolean firstPalette = true;
        for (String palette : PALETTES) {
            if (!firstPalette) out.append(',');
            firstPalette = false;
            out.append(quote(palette)).append(":{");
            boolean first = true;
            for (int tone : TONES) {
                int res = context.getResources().getIdentifier(palette + "_" + tone, "color", "android");
                if (res == 0) continue;
                if (!first) out.append(',');
                first = false;
                out.append(quote(String.valueOf(tone))).append(':')
                   .append(quote(String.format("#%06x", context.getColor(res) & 0xFFFFFF)));
            }
            out.append('}');
        }
        out.append(",\"roles\":{");
        boolean firstRole = true;
        for (String role : ROLES) {
            int light = context.getResources().getIdentifier("system_" + role + "_light", "color", "android");
            int dark = context.getResources().getIdentifier("system_" + role + "_dark", "color", "android");
            if (light == 0 || dark == 0) continue;
            if (!firstRole) out.append(',');
            firstRole = false;
            out.append(quote(role)).append(":{\"light\":").append(quote(colorHex(light)))
               .append(",\"dark\":").append(quote(colorHex(dark))).append('}');
        }
        out.append('}');
        return out.append('}').toString();
    }

    private String colorHex(int res) {
        return String.format("#%06x", context.getColor(res) & 0xFFFFFF);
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
        out.append("{\"id\":").append(quote(pack.id))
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

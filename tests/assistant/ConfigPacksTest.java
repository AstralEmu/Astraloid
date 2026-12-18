package com.thor.assistant;

import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.LauncherApps;
import android.content.pm.PackageManager;
import android.net.ConnectivityManager;
import android.net.Network;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;

/** The pack list of the running service (tk-211b50): loaded at start, readable while it loads. */
public final class ConfigPacksTest {

    private static final String PKG = "com.example.app";

    private static final class Prefs implements SharedPreferences, SharedPreferences.Editor {
        final Set<String> linked = new HashSet<>();
        @Override public Set<String> getStringSet(String key, Set<String> fallback) { return linked; }
        @Override public boolean getBoolean(String key, boolean fallback) { return fallback; }
        @Override public Editor edit() { return this; }
        @Override public Editor putStringSet(String key, Set<String> value) { return this; }
        @Override public Editor putBoolean(String key, boolean value) { return this; }
        @Override public void apply() { }
    }

    private static final class Device extends Context {
        final Prefs prefs = new Prefs();
        final ConnectivityManager network = new ConnectivityManager();
        final File files;
        Device(File files) { this.files = files; }
        @Override public File getFilesDir() { return files; }
        @Override public SharedPreferences getSharedPreferences(String name, int mode) { return prefs; }
        @Override public PackageManager getPackageManager() { return new PackageManager(); }
        @Override public <T> T getSystemService(Class<T> type) {
            if (type == ConnectivityManager.class) return type.cast(network);
            if (type == LauncherApps.class) return type.cast(new LauncherApps());
            return null;
        }
    }

    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
    }

    private static void await(ConfigPacks packs) throws InterruptedException {
        for (int i = 0; packs.isLoading(); i++) {
            check(i < 500, "the pack check never ends");
            Thread.sleep(10);
        }
    }

    private static byte[] releases() {
        return ("[{\"tag_name\":\"v1\",\"assets\":[{\"name\":\"" + PKG + ".zip\","
            + "\"digest\":\"sha256:" + "0".repeat(64) + "\","
            + "\"browser_download_url\":\"https://example.invalid/a.zip\"}]}]")
            .getBytes(StandardCharsets.UTF_8);
    }

    private static String status(ConfigPacks packs) throws Exception {
        // The bridge thread: it must get an answer while the network is slow.
        FutureTask<String> read = new FutureTask<>(packs::statusJson);
        Thread thread = new Thread(read);
        thread.setDaemon(true);
        thread.start();
        return read.get(2, TimeUnit.SECONDS);
    }

    public static void main(String[] args) throws Exception {
        File dir = Files.createTempDirectory("config-packs").toFile();
        dir.deleteOnExit();
        File sources = new File(dir, "config-packs.sources");
        Files.writeString(sources.toPath(), "owner/mirror\n");

        // Loaded at start, and readable while the mirror has not answered yet.
        CountDownLatch answer = new CountDownLatch(1);
        ConfigPacks slow = new ConfigPacks(new Device(dir), sources,
            new PackClient("https://api.invalid", (url, max) -> {
                try {
                    answer.await();
                } catch (InterruptedException e) {
                    throw new IOException(e);
                }
                return releases();
            }));
        slow.start();
        check(slow.isLoading(), "the service start does not load the list");
        check("[]".equals(status(slow)), "nothing is known before the mirror answers");
        answer.countDown();
        await(slow);
        check(status(slow).contains(PKG), "the list is not there after the start check");
        slow.stop();

        // A linked pack is downloading: the list is already published and readable.
        Device linked = new Device(dir);
        linked.prefs.linked.add(PKG);
        CountDownLatch download = new CountDownLatch(1);
        CountDownLatch downloading = new CountDownLatch(1);
        ConfigPacks busy = new ConfigPacks(linked, sources,
            new PackClient("https://api.invalid", (url, max) -> {
                if (url.startsWith("https://api.invalid/")) return releases();
                downloading.countDown();
                try {
                    download.await();
                } catch (InterruptedException e) {
                    throw new IOException(e);
                }
                throw new IOException("download refused");
            }));
        busy.start();
        check(downloading.await(2, TimeUnit.SECONDS), "the linked pack is not downloaded");
        check(status(busy).contains(PKG), "the list waits for the pack downloads");
        download.countDown();
        await(busy);
        busy.stop();

        // No network at boot: the check runs again once the network is there.
        Device offline = new Device(dir);
        boolean[] up = {false};
        ConfigPacks late = new ConfigPacks(offline, sources,
            new PackClient("https://api.invalid", (url, max) -> {
                if (!up[0]) throw new IOException("no network");
                return releases();
            }));
        late.start();
        await(late);
        check(status(late).contains("no network"), "the failed check is not reported");
        check(offline.network.callback != null, "nothing watches the network");
        up[0] = true;
        offline.network.callback.onAvailable(new Network());
        await(late);
        check(status(late).contains(PKG), "the list stays empty once the network is up");
        check(!status(late).contains("no network"), "the old error stays");
        late.stop();
        // The service is destroyed during a check that a network event marked for
        // a retry: nothing may be queued on the stopped loader.
        Throwable[] crash = {null};
        Thread.setDefaultUncaughtExceptionHandler((thread, error) -> crash[0] = error);
        Device dying = new Device(dir);
        CountDownLatch fetching = new CountDownLatch(1);
        ConfigPacks stopped = new ConfigPacks(dying, sources,
            new PackClient("https://api.invalid", (url, max) -> {
                fetching.countDown();
                try {
                    new CountDownLatch(1).await();
                } catch (InterruptedException e) {
                    throw new IOException(e);
                }
                return releases();
            }));
        stopped.start();
        check(fetching.await(2, TimeUnit.SECONDS), "the check does not reach the mirror");
        dying.network.callback.onAvailable(new Network());
        stopped.stop();
        for (int i = 0; crash[0] == null && stopped.isLoading() && i < 500; i++) Thread.sleep(10);
        Thread.sleep(200);
        // The handler would swallow this thread's own assertion.
        Thread.setDefaultUncaughtExceptionHandler(null);
        check(crash[0] == null, "a stopped service queued a new check: " + crash[0]);
        check(!stopped.isLoading(), "the stopped service is still marked as loading");
        System.out.println("config packs: ok");
    }
}

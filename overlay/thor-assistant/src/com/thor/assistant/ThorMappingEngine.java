package com.thor.assistant;

import android.content.Context;
import android.util.Log;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileReader;
import java.io.IOException;
import java.io.PrintWriter;
import java.util.ArrayList;
import java.util.List;

public class ThorMappingEngine {

    private static final String TAG       = "ThorMapping";
    private static final String BINARY    = "/data/adb/thor-setup/bin/thor-input";
    private static final String PAD_PATH  = "/dev/input/event9";
    private static final int    RAW_W     = 1080;
    private static final int    RAW_H     = 1920;

    private final Context context;
    private Process        process;
    private PrintWriter    stdin;
    private String         currentPkg = "";
    private boolean        grabActive = false;
    private long           lastStartTime = 0;
    private List<MappingEntry> ctrlStyleEntries = null;

    public ThorMappingEngine(Context ctx) {
        this.context = ctx;
        startProcess();
    }

    private synchronized void startProcess() {
        lastStartTime = System.currentTimeMillis();
        try {
            ProcessBuilder pb = new ProcessBuilder(
                "su", "-c",
                BINARY + " map " + PAD_PATH + " " + RAW_W + " " + RAW_H);
            pb.redirectErrorStream(true);
            process = pb.start();
            stdin = new PrintWriter(process.getOutputStream(), true);

            /* Wait for "ready" line (max 3 s) before accepting commands. */
            BufferedReader out = new BufferedReader(
                new java.io.InputStreamReader(process.getInputStream()));
            long deadline = System.currentTimeMillis() + 3000;
            String line;
            while (System.currentTimeMillis() < deadline) {
                if (out.ready()) {
                    line = out.readLine();
                    if ("ready".equals(line)) break;
                    if (line != null && line.startsWith("err")) {
                        Log.e(TAG, "thor-input: " + line);
                        return;
                    }
                }
                Thread.sleep(50);
            }

            /* Virtual device is declared portrait (1080×1920) matching fts_ts — no swap needed. */
            send("t 0 0 0 1080 1920");

            /* Drain stdout in background to avoid blocking the child's writes.
               On unexpected exit, wait 2 s and restart (unless it died too fast,
               which indicates a binary or device error — don't loop-crash). */
            final BufferedReader drain = out;
            final long startedAt = lastStartTime;
            new Thread(() -> {
                try {
                    String l;
                    while ((l = drain.readLine()) != null) {
                        if (!l.isEmpty()) Log.d(TAG, "engine: " + l);
                    }
                } catch (IOException ignored) {}
                Log.i(TAG, "engine exited");
                synchronized (ThorMappingEngine.this) {
                    stdin = null;
                    process = null;
                }
                long uptime = System.currentTimeMillis() - startedAt;
                if (uptime < 5000) {
                    Log.w(TAG, "engine died after " + uptime + "ms — not restarting");
                    return;
                }
                try { Thread.sleep(2000); } catch (InterruptedException ignored2) {}
                Log.i(TAG, "engine restarting");
                synchronized (ThorMappingEngine.this) {
                    startProcess();
                    if (currentPkg != null && !currentPkg.isEmpty()) reloadCurrentPkg();
                }
            }, "thor-mapping-drain").start();

        } catch (Exception e) {
            Log.e(TAG, "startProcess failed", e);
        }
    }

    private synchronized void send(String cmd) {
        if (stdin != null) stdin.println(cmd);
    }

    private synchronized void sendBatch(String batch) {
        if (stdin == null) return;
        stdin.print(batch);
        stdin.flush();
    }

    /** Called on every foreground package change. Loads or unloads a layout. */
    public synchronized void onForegroundChanged(String pkg) {
        if (pkg == null || pkg.equals(currentPkg)) return;
        if ("com.thor.assistant".equals(pkg)) return;  // overlay is self — never unload for it
        currentPkg = pkg;
        reloadCurrentPkg();
    }

    /** Load layout for a specific pkg regardless of currentPkg.
     *  Used by hideTopOverlay to reload the game's layout directly, bypassing
     *  the foreground-monitor race where currentPkg may have been set to
     *  com.thor.assistant while the overlay was on screen. */
    public synchronized void loadForPkg(String pkg) {
        currentPkg = pkg;
        reloadCurrentPkg();
    }

    /** Reload the layout for currentPkg without checking equality (used after save). */
    public synchronized void reloadCurrentPkg() {
        if (ctrlStyleEntries != null && !ctrlStyleEntries.isEmpty()) {
            loadLayout(ctrlStyleEntries, true);
            return;
        }
        String json = readLayoutFile(currentPkg);
        List<MappingEntry> perApp = json != null ? parseLayoutJson(json) : null;
        boolean normDpad = json != null ? parseNormDpad(json) : true;
        if (perApp != null && !perApp.isEmpty()) {
            loadLayout(perApp, normDpad);
        } else {
            unloadLayout();
        }
    }

    public synchronized void setCtrlStyleLayout(List<MappingEntry> entries) {
        ctrlStyleEntries = entries;
        reloadCurrentPkg();
    }

    public synchronized void clearCtrlStyleLayout() {
        ctrlStyleEntries = null;
        reloadCurrentPkg();
    }

    public synchronized void loadLayout(List<MappingEntry> entries) {
        loadLayout(entries, true);
    }

    public synchronized void loadLayout(List<MappingEntry> entries, boolean normDpad) {
        if (entries == null || entries.isEmpty()) { unloadLayout(); return; }
        /* Build the full batch in one string to avoid N pipe flushes. */
        StringBuilder sb = new StringBuilder();
        sb.append("l\n");
        if (!normDpad) sb.append("opt norm 0\n");
        for (MappingEntry e : entries) sb.append(e.toProtocolLine()).append('\n');
        if (!grabActive) sb.append("g 1\n");
        sendBatch(sb.toString());
        grabActive = true;
        Log.d(TAG, "layout loaded: " + entries.size() + " entries, normDpad=" + normDpad);
    }

    public synchronized void unloadLayout() {
        if (grabActive) {
            sendBatch("g 0\nc\nl\n");
            grabActive = false;
        } else {
            sendBatch("c\nl\n");
        }
        Log.d(TAG, "layout unloaded");
    }

    public synchronized void setGrab(boolean on) {
        if (on == grabActive) return;
        send(on ? "g 1" : "g 0");
        grabActive = on;
    }

    /** Called when the edit overlay opens. Releases grab AND clears entries in one
     *  atomic batch so the physical gamepad events reach Android for the Gamepad API,
     *  without any stale entry firing a spurious touch injection in thor-input. */
    public synchronized void suspendForEdit() {
        sendBatch("g 0\nl\n");
        grabActive = false;
    }

    public synchronized void shutdown() {
        send("q");
        stdin = null;
        if (process != null) {
            try { process.waitFor(); } catch (InterruptedException ignored) {}
            process = null;
        }
    }

    public synchronized boolean isRunning() {
        return process != null && stdin != null;
    }

    /* ---- Layout persistence ---- */

    private File layoutDir() {
        File dir = new File(context.getFilesDir(), "layouts");
        dir.mkdirs();
        return dir;
    }

    private String readLayoutFile(String pkg) {
        File f = new File(layoutDir(), pkg + ".json");
        if (!f.exists()) return null;
        try {
            StringBuilder sb = new StringBuilder();
            BufferedReader r = new BufferedReader(new FileReader(f));
            String line;
            while ((line = r.readLine()) != null) sb.append(line);
            r.close();
            return sb.toString();
        } catch (Exception e) {
            Log.w(TAG, "readLayoutFile " + pkg, e);
            return null;
        }
    }

    private boolean parseNormDpad(String json) {
        int idx = json.indexOf("\"normDpad\"");
        if (idx < 0) return true;  /* omitted = default true */
        idx = json.indexOf(':', idx) + 1;
        while (idx < json.length() && json.charAt(idx) == ' ') idx++;
        return !json.startsWith("false", idx);
    }

    public boolean saveLayoutFile(String pkg, String json) {
        try {
            File f = new File(layoutDir(), pkg + ".json");
            java.io.FileWriter w = new java.io.FileWriter(f);
            w.write(json);
            w.close();
            return true;
        } catch (Exception e) {
            Log.w(TAG, "saveLayoutFile " + pkg, e);
            return false;
        }
    }

    public boolean deleteLayoutFile(String pkg) {
        return new File(layoutDir(), pkg + ".json").delete();
    }

    /** Returns JSON object mapping pkg → layout JSON, for the JS getLayouts() call. */
    public String getAllLayoutsJson() {
        File dir = layoutDir();
        File[] files = dir.listFiles();
        if (files == null || files.length == 0) return "{}";
        StringBuilder sb = new StringBuilder("{");
        boolean first = true;
        for (File f : files) {
            String name = f.getName();
            if (!name.endsWith(".json")) continue;
            String pkg = name.substring(0, name.length() - 5);
            try {
                StringBuilder content = new StringBuilder();
                BufferedReader r = new BufferedReader(new FileReader(f));
                String line;
                while ((line = r.readLine()) != null) content.append(line);
                r.close();
                if (!first) sb.append(",");
                sb.append("\"").append(pkg).append("\":").append(content);
                first = false;
            } catch (Exception ignored) {}
        }
        sb.append("}");
        return sb.toString();
    }

    /** Minimal JSON array parser for entries. */
    private List<MappingEntry> parseLayoutJson(String json) {
        List<MappingEntry> list = new ArrayList<>();
        int arrStart = json.indexOf('[');
        int arrEnd   = json.lastIndexOf(']');
        if (arrStart < 0 || arrEnd < 0) return list;
        String arr = json.substring(arrStart + 1, arrEnd);
        int depth = 0, objStart = -1;
        for (int i = 0; i < arr.length(); i++) {
            char c = arr.charAt(i);
            if (c == '{') { if (depth++ == 0) objStart = i; }
            else if (c == '}') { if (--depth == 0 && objStart >= 0) {
                list.add(MappingEntry.fromJson(arr.substring(objStart, i + 1)));
                objStart = -1;
            }}
        }
        return list;
    }
}

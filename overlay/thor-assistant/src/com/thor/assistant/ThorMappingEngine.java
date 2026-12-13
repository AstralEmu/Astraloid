package com.thor.assistant;

import android.content.Context;
import android.graphics.Point;
import android.os.Binder;
import android.os.IBinder;
import android.os.RemoteException;
import android.os.ServiceManager;
import android.util.Log;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileReader;
import java.util.ArrayList;
import java.util.List;

import thor.input.IThorInput;

public class ThorMappingEngine {

    private static final String TAG = "ThorMapping";

    private final Context context;
    private final ImeOverride imeOverride;
    /** Dies with this process, which makes the daemon end the session. */
    private final IBinder  clientToken = new Binder();
    private IThorInput     input;
    private String         currentPkg = "";
    private boolean        grabActive = false;
    private List<MappingEntry> ctrlStyleEntries = null;

    public ThorMappingEngine(Context ctx) {
        this.context = ctx;
        this.imeOverride = new ImeOverride(new SecureImeStore(ctx));
        imeOverride.update(false);  // restore what a dead process left overridden
        startService();
    }

    private synchronized void startService() {
        IBinder binder = null;
        for (int i = 0; i < 30 && binder == null; i++) {
            binder = ServiceManager.getService("thor.input");
            if (binder == null) {
                try { Thread.sleep(100); }
                catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                    break;
                }
            }
        }
        if (binder == null) {
            Log.e(TAG, "thor.input is not published");
            return;
        }
        input = IThorInput.Stub.asInterface(binder);
        Point size = ThorDisplays.size(ThorDisplays.primary(context));
        if (size == null) {
            Log.e(TAG, "cannot measure the primary display");
            input = null;
            return;
        }
        try {
            input.start(clientToken, "", size.x, size.y);  // empty path: discovery
            input.sendLine("t 0 0 0 " + size.x + " " + size.y);
        } catch (RemoteException | IllegalStateException first) {
            // A session left by a previous app process: replace it once.
            try {
                input.stop();
                input.start(clientToken, "", size.x, size.y);
                input.sendLine("t 0 0 0 " + size.x + " " + size.y);
            } catch (RemoteException | RuntimeException second) {
                Log.e(TAG, "cannot start the input session", second);
                try { input.stop(); } catch (RemoteException ignored) {}
                input = null;
            }
        }
    }

    private synchronized void send(String cmd) {
        if (input == null) return;
        try { input.sendLine(cmd); }
        catch (RemoteException e) { Log.w(TAG, "sendLine failed", e); }
    }

    private synchronized void sendBatch(String batch) {
        if (input == null) return;
        for (String line : batch.split("\n")) {
            if (!line.isEmpty()) send(line);
        }
    }

    public synchronized void shutdown() {
        if (input != null) {
            try { input.stop(); }
            catch (RemoteException e) { Log.w(TAG, "stop failed", e); }
            input = null;
        }
        grabActive = false;
        imeOverride.update(false);
    }

    public synchronized boolean isRunning() {
        if (input == null) return false;
        try { return input.isRunning(); }
        catch (RemoteException e) { return false; }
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
        String json = readProfileFile(currentPkg);
        List<MappingEntry> perApp = json != null ? parseLayoutJson(json) : null;
        boolean normDpad = json != null ? parseNormDpad(json) : true;
        /* The per-game profile and the controller style are both real layouts:
         * apply the profile over the style instead of letting one hide the
         * other. The style used to return early and ignore the saved remap. */
        List<MappingEntry> entries = LayoutMerge.merge(perApp, ctrlStyleEntries);
        if (!entries.isEmpty()) {
            loadLayout(entries, normDpad);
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
        imeOverride.update(input != null && entries.stream().anyMatch(e -> e.mode == 'k'));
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
        imeOverride.update(false);
        Log.d(TAG, "layout unloaded");
    }

    public synchronized void setGrab(boolean on) {
        if (on == grabActive) return;
        send(on ? "g 1" : "g 0");
        grabActive = on;
    }

    /** Called when the edit overlay opens. Entries are cleared before the grab is
     *  released: each line is a separate transaction, and an event read in
     *  between must not fire a stale mapping. */
    public synchronized void suspendForEdit() {
        sendBatch("l\ng 0\n");
        grabActive = false;
        imeOverride.update(false);
    }

    /* ---- Layout persistence ---- */

    private File layoutDir() {
        File dir = new File(context.getFilesDir(), "layouts");
        dir.mkdirs();
        return dir;
    }

    /* ---- Layout profiles (tk-c1fb85) ---- */

    /** File holding the profile a game applies; "default" is <pkg>.json itself. */
    private File slotFile(String pkg) {
        return new File(layoutDir(), pkg + ".slot");
    }

    private String readSlot(String pkg) {
        File f = slotFile(pkg);
        if (!f.exists()) return "default";
        try {
            StringBuilder sb = new StringBuilder();
            BufferedReader r = new BufferedReader(new FileReader(f));
            String line;
            while ((line = r.readLine()) != null) sb.append(line.trim());
            r.close();
            return sb.length() == 0 ? "default" : sb.toString();
        } catch (Exception e) {
            Log.w(TAG, "readSlot " + pkg, e);
            return "default";
        }
    }

    /** Record the profile a game applies; "default" removes the pointer file. */
    public synchronized boolean saveActiveSlot(String pkg, String slot) {
        try {
            File f = slotFile(pkg);
            if (slot == null || slot.isEmpty() || "default".equals(slot)) {
                f.delete();
            } else {
                java.io.FileWriter w = new java.io.FileWriter(f);
                w.write(slot);
                w.close();
            }
        } catch (Exception e) {
            Log.w(TAG, "saveActiveSlot " + pkg, e);
            return false;
        }
        if (pkg != null && pkg.equals(currentPkg)) reloadCurrentPkg();
        return true;
    }

    /** The active profile's layout: <pkg>--<slot>.json, else <pkg>.json. */
    private String readProfileFile(String pkg) {
        String slot = readSlot(pkg);
        if (!"default".equals(slot)) {
            String json = readLayoutFile(pkg + "--" + slot);
            if (json != null) return json;
        }
        return readLayoutFile(pkg);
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

package com.thor.assistant;

import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Point;
import android.media.AudioManager;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.provider.Settings;
import android.webkit.JavascriptInterface;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileReader;
import java.util.LinkedHashMap;
import java.util.concurrent.TimeUnit;

public class ThorJsBridge {

    // trigger_input_mode values (from GameAssistant reverse)
    public static final int TRIGGER_ARROW  = 0;
    public static final int TRIGGER_NORMAL = 2;  // default

    // global_gamepad_to_mouse_mode values
    public static final int GAMEPAD_STANDARD = 0;
    public static final int GAMEPAD_MOUSE    = 1;

    // peak_refresh_rate / min_refresh_rate (float Hz)
    public static final float FPS_60  = 60.0f;
    public static final float FPS_120 = 120.0f;

    // tcc_theme_mode values (DSA: System=0, Dark=1, Light=2)
    public static final int THEME_SYSTEM = 0;
    public static final int THEME_DARK   = 1;
    public static final int THEME_LIGHT  = 2;

    private final Context context;
    private final Runnable onDismiss;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private Runnable poweroffRunnable = null;

    // CPU usage delta tracking
    private long[] prevCpuTimes = null;

    // Last known foreground package (updated by ThorOverlay.notifyForeground)
    private volatile String currentPackage = "";

    private ThorMappingEngine mappingEngine;
    private ThorTopOverlay    topOverlay;
    private ThorOverlay       thorOverlay;
    private volatile String   overlayTargetPkg = null;

    public ThorJsBridge(Context context, Runnable onDismiss) {
        this.context = context;
        this.onDismiss = onDismiss;
    }

    public void setMappingEngine(ThorMappingEngine engine) { this.mappingEngine = engine; }
    public void setTopOverlay(ThorTopOverlay overlay)      { this.topOverlay    = overlay; }
    public void setThorOverlay(ThorOverlay overlay)        { this.thorOverlay   = overlay; }

    // ── Hardware ─────────────────────────────────────────────────────────────

    @JavascriptInterface
    public int getCpuTempC() {
        return readThermalZone("cpuss-0");
    }

    @JavascriptInterface
    public long getCpuFreqHz() {
        String s = readFile("/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq");
        try { return Long.parseLong(s.trim()) * 1000L; } catch (Exception e) { return 0; }
    }

    /** Returns 0-100 CPU usage %; 0 on the first call (needs two readings for delta). */
    @JavascriptInterface
    public int getCpuUsagePct() {
        String line = readFile("/proc/stat");
        if (line == null || !line.startsWith("cpu ")) return 0;
        String[] parts = line.trim().split("\\s+");
        if (parts.length < 5) return 0;
        try {
            long user   = Long.parseLong(parts[1]);
            long nice   = Long.parseLong(parts[2]);
            long system = Long.parseLong(parts[3]);
            long idle   = Long.parseLong(parts[4]);
            long iowait = parts.length > 5 ? Long.parseLong(parts[5]) : 0;
            long total  = user + nice + system + idle + iowait;
            long busy   = total - idle - iowait;
            if (prevCpuTimes == null) {
                prevCpuTimes = new long[]{ total, busy };
                return 0;
            }
            long dtotal = total - prevCpuTimes[0];
            long dbusy  = busy  - prevCpuTimes[1];
            prevCpuTimes = new long[]{ total, busy };
            if (dtotal == 0) return 0;
            return (int) Math.min(100, Math.max(0, dbusy * 100 / dtotal));
        } catch (Exception e) { return 0; }
    }

    @JavascriptInterface
    public int getGpuBusyPct() {
        String s = readFile(
            "/sys/devices/platform/soc/3d00000.qcom,kgsl-3d0/kgsl/kgsl-3d0/gpu_busy_percentage");
        try { return Integer.parseInt(s.replaceAll("[^0-9]", "").trim()); }
        catch (Exception e) { return 0; }
    }

    @JavascriptInterface
    public long getGpuClockHz() {
        String s = readFile(
            "/sys/devices/platform/soc/3d00000.qcom,kgsl-3d0/kgsl/kgsl-3d0/gpuclk");
        try { return Long.parseLong(s.trim()); } catch (Exception e) { return 0; }
    }

    @JavascriptInterface
    public long getRamUsedBytes() {
        return getRamTotalBytes() - getRamAvailBytes();
    }

    @JavascriptInterface
    public long getRamTotalBytes() {
        return parseMeminfo("MemTotal");
    }

    @JavascriptInterface
    public long getRamAvailBytes() {
        return parseMeminfo("MemAvailable");
    }

    @JavascriptInterface
    public int getBatteryLevelPct() {
        String s = readFile("/sys/class/power_supply/battery/capacity");
        try { return Integer.parseInt(s.trim()); } catch (Exception e) { return 0; }
    }

    /** Negative = discharging, positive = charging (microamps). */
    @JavascriptInterface
    public long getBatteryCurrentUa() {
        String s = readFile("/sys/class/power_supply/battery/current_now");
        try { return Long.parseLong(s.trim()); } catch (Exception e) { return 0; }
    }

    @JavascriptInterface
    public long getBatteryVoltageUv() {
        String s = readFile("/sys/class/power_supply/battery/voltage_now");
        try { return Long.parseLong(s.trim()); } catch (Exception e) { return 0; }
    }

    // ── Display / FPS ─────────────────────────────────────────────────────────

    @JavascriptInterface
    public int getDisplayMode() {
        return Settings.System.getInt(context.getContentResolver(), "dual_screen_display_mode", 0);
    }

    /** Raw pixel width of the top panel, or 0 when it cannot be measured. */
    @JavascriptInterface
    public int getDisplayWidth() {
        Point size = ThorDisplays.size(ThorDisplays.primary(context));
        return size == null ? 0 : size.x;
    }

    /** Raw pixel height of the top panel, or 0 when it cannot be measured. */
    @JavascriptInterface
    public int getDisplayHeight() {
        Point size = ThorDisplays.size(ThorDisplays.primary(context));
        return size == null ? 0 : size.y;
    }

    /**
     * Called once at service start (after every boot) to re-apply volatile state
     * (sysfs backlight, sys.temp.disabled.touch) from persisted Settings.System values.
     */
    public void restorePersistedState() {
        String cs = context.getSharedPreferences("thor", android.content.Context.MODE_PRIVATE)
            .getString("ctrl_style", "nintendo");
        if (!"nintendo".equals(cs)) {
            mainHandler.postDelayed(() -> applyCtrlStyle(cs), 500);
        }
        int mode = Settings.System.getInt(context.getContentResolver(),
            "dual_screen_display_mode", 0);
        String touch;
        String backlight;
        switch (mode) {
            case 1:  touch = "0,1"; backlight = panel1Zero(); break;
            case 2:  touch = "1,0"; backlight = panel0Zero(); break;
            default: touch = "0,0"; backlight = panelBothOn(); break;
        }
        setProp("sys.temp.disabled.touch", touch);
        enqueueCommand("sysfs:backlight", backlight);
    }

    /** Re-enables the bottom panel (image + touch) without touching the top screen. */
    public void restoreBottomScreen() {
        putSystemInt("dual_screen_display_mode", 0);
        setProp("sys.temp.disabled.touch", "0,0");
        enqueueCommand("sysfs:backlight", panelBothOn());
    }

    @JavascriptInterface
    public void setDisplayMode(int mode) {
        // Two independent mechanisms, both required (verified on hardware):
        //  1. dual_screen_display_mode — watched by com.odin.dualscreen.assistant, which
        //     routes the panel through the display stack.
        //  2. sys.temp.disabled.touch "<primary>,<secondary>" — kills touch input, and
        //     backlight 0 blanks the pixels. Without these the panel stays lit and
        //     touchable (an OLED left showing a static image can burn in).
        putSystemInt("dual_screen_display_mode", mode);

        String touch;
        String backlight;
        switch (mode) {
            case 1:  touch = "0,1"; backlight = panel1Zero(); break; // top only
            case 2:  touch = "1,0"; backlight = panel0Zero(); break; // bottom only
            default: touch = "0,0"; backlight = panelBothOn(); break;
        }
        setProp("sys.temp.disabled.touch", touch);
        enqueueCommand("sysfs:backlight", backlight);
    }

    /** Returns current peak refresh rate in Hz (60.0 or 120.0). */
    @JavascriptInterface
    public float getPeakRefreshRate() {
        return Settings.System.getFloat(context.getContentResolver(), "peak_refresh_rate", 60.0f);
    }

    /** Sets both peak and min refresh rate — mirrors DSA's FrameRateModeView.h() method. */
    @JavascriptInterface
    public void setPeakRefreshRate(float hz) {
        putSystemFloat("peak_refresh_rate", hz);
        putSystemFloat("min_refresh_rate", hz);
    }

    // ── Focus / Input ─────────────────────────────────────────────────────────

    @JavascriptInterface
    public int getScreenFocusLock() {
        return Settings.System.getInt(context.getContentResolver(), "screen_focus_lock", 0);
    }

    @JavascriptInterface
    public void setScreenFocusLock(int mode) {
        putSystemInt("screen_focus_lock", mode);
    }

    /** trigger_input_mode: TRIGGER_ARROW=0, TRIGGER_NORMAL=2 (default). */
    @JavascriptInterface
    public int getTriggerMode() {
        return Settings.System.getInt(context.getContentResolver(), "trigger_input_mode", TRIGGER_NORMAL);
    }

    @JavascriptInterface
    public void setTriggerMode(int mode) {
        putSystemInt("trigger_input_mode", mode);
    }

    /** global_gamepad_to_mouse_mode: 0=gamepad, 1=mouse. */
    @JavascriptInterface
    public int getGamepadMouseMode() {
        return Settings.System.getInt(context.getContentResolver(), "global_gamepad_to_mouse_mode", GAMEPAD_STANDARD);
    }

    @JavascriptInterface
    public void setGamepadMouseMode(int mode) {
        putSystemInt("global_gamepad_to_mouse_mode", mode);
    }

    @JavascriptInterface
    public String getControllerStyle() {
        return context.getSharedPreferences("thor", android.content.Context.MODE_PRIVATE)
            .getString("ctrl_style", "nintendo");
    }

    @JavascriptInterface
    public void setControllerStyle(String style) {
        if (style == null) style = "nintendo";
        context.getSharedPreferences("thor", android.content.Context.MODE_PRIVATE)
            .edit().putString("ctrl_style", style).apply();
        applyCtrlStyle(style);
    }

    /** Build and push the ctrl-style global layout to the mapping engine. */
    public void applyCtrlStyle(String style) {
        if (mappingEngine == null) return;
        switch (style) {
            case "mouse":
                mappingEngine.setCtrlStyleLayout(buildMouseCtrlLayout());
                break;
            case "xbox":
                mappingEngine.setCtrlStyleLayout(buildXboxCtrlLayout());
                break;
            default: // "nintendo" — no global layout, per-app layouts apply normally
                mappingEngine.clearCtrlStyleLayout();
                break;
        }
    }

    private java.util.List<MappingEntry> buildMouseCtrlLayout() {
        java.util.List<MappingEntry> e = new java.util.ArrayList<>();
        // Left stick → cursor: mode 'd', y0=±15 = overlay mouseSpeed=15 (Math.round(10*15/10)=15)
        e.add(new MappingEntry(3, 0, 'd', 0,  15));  // LS X+ → REL_X+
        e.add(new MappingEntry(3, 0, 'd', 0, -15));  // LS X- → REL_X-
        e.add(new MappingEntry(3, 1, 'd', 1,  15));  // LS Y+ → REL_Y+
        e.add(new MappingEntry(3, 1, 'd', 1, -15));  // LS Y- → REL_Y-
        // Right stick Y → scroll wheel
        e.add(new MappingEntry(3, 5, 'd', 8, -3));
        e.add(new MappingEntry(3, 5, 'd', 8,  3));
        // Right stick X → horizontal scroll
        e.add(new MappingEntry(3, 2, 'd', 6,  3));
        e.add(new MappingEntry(3, 2, 'd', 6, -3));
        // A → left click, B → right click
        e.add(new MappingEntry(1, 304, 'c', 272, 0));
        e.add(new MappingEntry(1, 305, 'c', 273, 0));
        return e;
    }

    private java.util.List<MappingEntry> buildXboxCtrlLayout() {
        // Xbox layout: A↔B and X↔Y face button swap relative to Nintendo default.
        // Physical AYN Thor: 304=bottom, 305=right, 306=left, 307=top
        java.util.List<MappingEntry> e = new java.util.ArrayList<>();
        e.add(new MappingEntry(1, 304, 'b', 305, 0)); // bottom → B
        e.add(new MappingEntry(1, 305, 'b', 304, 0)); // right  → A
        e.add(new MappingEntry(1, 306, 'b', 307, 0)); // left   → Y
        e.add(new MappingEntry(1, 307, 'b', 306, 0)); // top    → X
        return e;
    }

    // ── Fan (read-only — fan speed written by dc-ctl service) ─────────────────

    /** Returns current fan duty-cycle percentage (0-100) from the max31760 PWM node. */
    @JavascriptInterface
    public int getFanMode() {
        String duty   = readFile("/sys/class/gpio5_pwm2/duty");
        String period = readFile("/sys/class/gpio5_pwm2/period");
        try {
            int d = Integer.parseInt(duty.trim());
            int p = Integer.parseInt(period.trim());
            return p > 0 ? Math.min(100, d * 100 / p) : 0;
        } catch (Exception e) { return 0; }
    }

    /** Returns measured display FPS from Qualcomm SDE CRTC (primary screen). */
    @JavascriptInterface
    public String getMeasuredFps() {
        String s = readFile(
            "/sys/devices/platform/soc/ae00000.qcom,mdss_mdp/drm/card0/sde-crtc-0/measured_fps");
        try {
            int idx = s.indexOf("fps: ");
            if (idx >= 0) {
                String rest = s.substring(idx + 5).trim();
                int sp = rest.indexOf(' ');
                float fps = Float.parseFloat(sp > 0 ? rest.substring(0, sp) : rest);
                return String.valueOf(Math.round(fps));
            }
        } catch (Exception ignored) {}
        return "0";
    }

    // ── Volume ────────────────────────────────────────────────────────────────

    /** Top screen (primary) volume, 0-15 (AudioManager.STREAM_MUSIC max). */
    @JavascriptInterface
    public int getTopVolume() {
        AudioManager am = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        return am.getStreamVolume(AudioManager.STREAM_MUSIC);
    }

    @JavascriptInterface
    public int getTopVolumeMax() {
        AudioManager am = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        return am.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
    }

    @JavascriptInterface
    public void setTopVolume(int level) {
        AudioManager am = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        am.setStreamVolume(AudioManager.STREAM_MUSIC, level, 0);
    }

    /** Bottom screen volume stored as 0-15 in Settings.System (secondary_screen_volume_level). */
    @JavascriptInterface
    public int getBottomVolume() {
        return Settings.System.getInt(context.getContentResolver(), "secondary_screen_volume_level", 0);
    }

    @JavascriptInterface
    public void setBottomVolume(int level) {
        putSystemInt("secondary_screen_volume_level", level);
    }

    // ── Brightness ────────────────────────────────────────────────────────────

    /** Top screen brightness: Settings.System.SCREEN_BRIGHTNESS, range 0-255. */
    @JavascriptInterface
    public int getTopBrightness() {
        return Settings.System.getInt(context.getContentResolver(),
            Settings.System.SCREEN_BRIGHTNESS, 128);
    }

    @JavascriptInterface
    public void setTopBrightness(int level) {
        int clamped = Math.max(level, 1);
        putSystemInt(Settings.System.SCREEN_BRIGHTNESS, clamped);
        writeSysfs("/sys/class/backlight/panel0-backlight/brightness",
            String.valueOf(clamped * 4095 / 255));
    }

    /** Bottom screen brightness: dual_screen_brightness_level, range 0-100. */
    @JavascriptInterface
    public int getBottomBrightness() {
        return Settings.System.getInt(context.getContentResolver(), "dual_screen_brightness_level", 50);
    }

    @JavascriptInterface
    public void setBottomBrightness(int level) {
        int clamped = Math.max(level, 1);
        putSystemInt("dual_screen_brightness_level", clamped);
        writeSysfs("/sys/class/backlight/panel1-backlight/brightness",
            String.valueOf(bottomSysfs(clamped)));
    }

    // ── Theme ─────────────────────────────────────────────────────────────────

    /** tcc_theme_mode: THEME_SYSTEM=0, THEME_DARK=1, THEME_LIGHT=2. */
    @JavascriptInterface
    public int getThemeMode() {
        return Settings.System.getInt(context.getContentResolver(), "tcc_theme_mode", THEME_DARK);
    }

    @JavascriptInterface
    public void setThemeMode(int mode) {
        putSystemInt("tcc_theme_mode", mode);
    }

    // ── Joystick LED ─────────────────────────────────────────────────────────
    // GameAssistant daemon reads these as CSV strings, not integers.
    // joystick_handle_light_enabled = "0,0,0,0" / "1,1,1,1"  (4 zones)
    // joystick_light_enabled        = "0,0" / "1,1"           (2 sticks)
    // joystick_handle_light_picker_color = "#RRGGBB,#RRGGBB,#RRGGBB,#RRGGBB"
    // joystick_led_light_picker_color    = "#RRGGBB,#RRGGBB"
    // The # must be single-quoted in the shell command to avoid comment interpretation.

    @JavascriptInterface
    public int getJoystickLightEnabled() {
        String val = Settings.System.getString(context.getContentResolver(),
            "joystick_handle_light_enabled");
        if (val == null) return 0;
        try { return Integer.parseInt(val.split(",")[0].trim()); }
        catch (Exception e) { return 0; }
    }

    @JavascriptInterface
    public void setJoystickLightEnabled(int enabled) {
        String v4 = enabled + "," + enabled + "," + enabled + "," + enabled;
        String v2 = enabled + "," + enabled;
        putViaShell("system", "joystick_handle_light_enabled", v4);
        putViaShell("system", "joystick_light_enabled", v2);
    }

    /** Returns the first joystick LED color as a signed ARGB int. */
    @JavascriptInterface
    public int getJoystickLightColor() {
        String val = Settings.System.getString(context.getContentResolver(),
            "joystick_handle_light_picker_color");
        if (val == null) return 0xFFFFFFFF;
        try {
            String first = val.split(",")[0].trim();
            return Color.parseColor(first.startsWith("#") ? first : "#" + first);
        } catch (Exception e) { return 0xFFFFFFFF; }
    }

    /** @param argb signed ARGB int (e.g. 0xFFFF0000 = -65536 for full red). */
    @JavascriptInterface
    public void setJoystickLightColor(int argb) {
        String hex = String.format("#%06X", argb & 0xFFFFFF);
        // Single-quote the value so # is not treated as shell comment
        String v4 = "'" + hex + "," + hex + "," + hex + "," + hex + "'";
        String v2 = "'" + hex + "," + hex + "'";
        putViaShell("system", "joystick_handle_light_picker_color", v4);
        putViaShell("system", "joystick_led_light_picker_color", v2);
    }

    // ── Actions ───────────────────────────────────────────────────────────────

    // openLedSettings is no longer used from JS (LED panel is handled in-WebView).
    // Kept for backward compatibility.
    @JavascriptInterface
    public void openLedSettings() {}

    @JavascriptInterface
    public void dismiss() {
        mainHandler.post(onDismiss);
    }

    /** Returns the package name of the last foreground app reported by the system. */
    @JavascriptInterface
    public String getCurrentPackage() {
        return currentPackage;
    }

    /** Called by ThorOverlay (not JS) when FOREGROUND_PACKAGE_CHANGED fires. */
    public void updateCurrentPackage(String pkg) {
        currentPackage = pkg;
    }

    // ── Mapping ───────────────────────────────────────────────────────────────

    /** Returns JSON object {pkg → layout} for all saved layouts. */
    @JavascriptInterface
    public String getLayouts() {
        if (mappingEngine == null) return "{}";
        return mappingEngine.getAllLayoutsJson();
    }

    /** Persist a layout JSON for pkg; returns true on success. */
    @JavascriptInterface
    public boolean saveLayout(String pkg, String json) {
        if (mappingEngine == null || pkg == null || json == null) return false;
        return mappingEngine.saveLayoutFile(pkg, json);
    }

    /** Remove the layout for pkg; returns true if it existed. */
    @JavascriptInterface
    public boolean deleteLayout(String pkg) {
        if (mappingEngine == null || pkg == null) return false;
        return mappingEngine.deleteLayoutFile(pkg);
    }

    /**
     * Grab or release the gamepad.
     * When enabled the mapping engine intercepts pad events; when disabled the
     * game receives them directly.
     */
    @JavascriptInterface
    public void setMappingEnabled(boolean enabled) {
        if (mappingEngine == null) return;
        mappingEngine.setGrab(enabled);
    }

    /** Open the top-screen edit overlay for the given package.
     *  Suspends the mapping engine (releases grab + clears entries) so the physical
     *  gamepad events reach Android directly for the WebView Gamepad API, with zero
     *  spurious touch injections.  Layout is reloaded by hideTopOverlay on close. */
    @JavascriptInterface
    public void showTopOverlay(String pkg) {
        if (topOverlay == null || pkg == null) return;
        overlayTargetPkg = pkg;
        final ThorMappingEngine eng = mappingEngine;
        mainHandler.post(() -> {
            if (eng != null) eng.suspendForEdit();
            topOverlay.showEditMode(pkg);
        });
    }

    /** Close the top-screen edit overlay and reload mappings for the game package.
     *  Uses overlayTargetPkg rather than currentPkg to avoid the race where the
     *  foreground monitor has set currentPkg = "com.thor.assistant" while the overlay
     *  was on screen, which would unload the game's layout instead of loading it. */
    @JavascriptInterface
    public void hideTopOverlay() {
        if (topOverlay == null) return;
        final ThorMappingEngine eng = mappingEngine;
        final String targetPkg = overlayTargetPkg;
        mainHandler.post(() -> {
            topOverlay.hideEditMode();
            if (eng != null && targetPkg != null) eng.loadForPkg(targetPkg);
        });
    }

    /** Launch full-white OLED repair on both screens at max brightness, then poweroff.
     *  minutes: 30 or 45 (any positive value accepted). */
    @JavascriptInterface
    public void startOledRepair(int minutes) {
        // Max brightness on both panels
        enqueueCommand("repair-bri",
            "echo 4095 > /sys/class/backlight/panel0-backlight/brightness"
            + "; echo 4095 > /sys/class/backlight/panel1-backlight/brightness");
        // Bottom screen → white
        final ThorOverlay bot = thorOverlay;
        if (bot != null) mainHandler.post(() -> {
            bot.setWhiteActive(true);
            bot.navigateTo("file:///android_asset/white.html");
        });
        // Top screen → white
        final ThorTopOverlay top = topOverlay;
        if (top != null) mainHandler.post(() -> {
            if (!top.isEditing()) top.showWhiteMode();
        });
        // Poweroff after delay — cancellable if the user exits white mode with the AYN button.
        long delayMs = (long) minutes * 60L * 1000L;
        poweroffRunnable = () -> {
            try {
                PowerManager pm = (PowerManager) context.getSystemService(Context.POWER_SERVICE);
                // shutdown() asks init to power off; reboot("shutdown") would still
                // reboot the device with "shutdown" as the boot reason.
                pm.shutdown(false);
            } catch (Exception e) {
                android.util.Log.e("ThorAssistant", "OLED repair poweroff failed", e);
            }
        };
        mainHandler.postDelayed(poweroffRunnable, delayMs);
    }

    /** Cancels a pending OLED-repair poweroff (user left white mode early) and
     *  restores each panel's brightness from its persisted user setting. */
    public void cancelOledPoweroff() {
        if (poweroffRunnable != null) {
            mainHandler.removeCallbacks(poweroffRunnable);
            poweroffRunnable = null;
        }
        setTopBrightness(getTopBrightness());
        setBottomBrightness(getBottomBrightness());
    }

    // ── Internal helpers ──────────────────────────────────────────────────────

    /** Evaluate a JS expression in the top overlay's page and log the result as
     *  ThorDebug.  Used over ADB to read page state (e.g. the live pad state)
     *  without a UI. */
    public void evalInTopOverlay(String js) {
        if (topOverlay == null) return;
        topOverlay.evalJs("(function(){try{return String(" + js
            + ")}catch(e){return 'ERR '+e}})()", v ->
                android.util.Log.d("ThorDebug", "eval: " + v));
    }

    // Zone numbering is not stable across kernels, so the zone is found by type.
    // That scan costs ~57 ms (95 zones), too much to repeat every 2 s poll, so the
    // resolved path is cached and only re-resolved if a read fails.
    private String thermalPath = null;

    private int readThermalZone(String type) {
        try {
            if (thermalPath != null) {
                String temp = readFile(thermalPath);
                if (temp != null && !temp.equals("0")) return Integer.parseInt(temp.trim()) / 1000;
                thermalPath = null;
            }
            File[] zones = new File("/sys/class/thermal/").listFiles();
            if (zones == null) return 0;
            for (File zone : zones) {
                String t = readFile(new File(zone, "type").getAbsolutePath());
                if (t != null && t.trim().equals(type)) {
                    String path = new File(zone, "temp").getAbsolutePath();
                    String temp = readFile(path);
                    if (temp != null) {
                        thermalPath = path;
                        return Integer.parseInt(temp.trim()) / 1000;
                    }
                }
            }
        } catch (Exception ignored) {}
        return 0;
    }

    private long parseMeminfo(String key) {
        try (BufferedReader br = new BufferedReader(new FileReader("/proc/meminfo"))) {
            String line;
            while ((line = br.readLine()) != null) {
                if (line.startsWith(key + ":")) {
                    String[] parts = line.trim().split("\\s+");
                    return Long.parseLong(parts[1]) * 1024L;
                }
            }
        } catch (Exception ignored) {}
        return 0;
    }

    private String readFile(String path) {
        try (BufferedReader br = new BufferedReader(new FileReader(path))) {
            return br.readLine();
        } catch (Exception e) { return "0"; }
    }

    // ── Settings write helpers ────────────────────────────────────────────────
    // AYN Thor custom keys are protected in the Settings provider and reject
    // writes from non-system UIDs even with WRITE_SETTINGS, so every write goes
    // through the root shell.
    //
    // Spawning su costs ~30 ms and blocks the caller. A slider drag emits ~50
    // change events, so writing inline froze the JS thread for ~1.9 s (measured).
    // Writes are therefore queued and coalesced per key: a burst collapses into a
    // single su process carrying the final value (~30 ms total, also measured).

    private final Object cmdLock = new Object();
    private final LinkedHashMap<String, String> pendingCmds = new LinkedHashMap<>();
    private Thread cmdWorker;

    private void putSystemInt(String key, int value) {
        putViaShell("system", key, String.valueOf(value));
    }

    private void putSystemFloat(String key, float value) {
        putViaShell("system", key, String.valueOf(value));
    }

    private void putViaShell(String ns, String key, String value) {
        enqueueCommand("settings:" + ns + ":" + key,
            "/system/bin/settings put " + ns + " " + key + " " + value);
    }

    private void setProp(String key, String value) {
        enqueueCommand("prop:" + key, "setprop " + key + " " + value);
    }

    private void writeSysfs(String path, String value) {
        enqueueCommand("sysfs:" + path, "echo " + value + " > " + path);
    }

    // Backlight scale is 0-4095 (see max_brightness). Both panels are restored
    // together by one sysfs:backlight slot so a mode change never leaves a panel off.
    private int topBacklightValue() {
        int level = Settings.System.getInt(context.getContentResolver(),
            Settings.System.SCREEN_BRIGHTNESS, 128);
        return Math.max(level * 4095 / 255, 20);
    }

    // panel1 (bottom OLED) answers a logarithm with a black offset - the same family as
    // photographic log curves. A pure log (offset 0) fit the two endpoints but left the
    // bottom uniformly ~4% dark across the whole 20-80% span, so the offset is real and
    // has to be part of the law, not folded into the endpoints.
    //
    //   perceived  P(b) = A * ln(b + d) + C
    //   emit       b(P) = exp((P - C) / A) - d
    //
    // Three points measured on the device pin all three constants: the bottom code that
    // looked equal to the top panel at 10% and at 90%, and the code at 50% that still read
    // ~4% dark. solveLogLaw() recovers the offset from the middle anchor; A and C follow.
    private static final int BOTTOM_SYSFS_MIN = 40;   // below this code the panel is dark

    private static final int    BOTTOM_CAL_LEVEL_LOW   = 10;   // slider % that matched the top
    private static final int    BOTTOM_CAL_CODE_LOW    = 41;   // bottom code there
    private static final int    BOTTOM_CAL_LEVEL_MID   = 50;   // slider % that stayed dark
    private static final int    BOTTOM_CAL_CODE_MID    = 273;  // bottom code there, still ~4% dark
    private static final double BOTTOM_CAL_PERCEIVED_MID = 0.46;
    private static final int    BOTTOM_CAL_LEVEL_HIGH  = 90;   // slider % that matched the top
    private static final int    BOTTOM_CAL_CODE_HIGH   = 1818; // bottom code there

    // {d, A, C} of the law above, filled once at class load.
    private static final double[] BOTTOM_LOG_LAW = solveLogLaw();

    private static double[] solveLogLaw() {
        double b1 = BOTTOM_CAL_CODE_LOW,  p1 = BOTTOM_CAL_LEVEL_LOW / 100.0;
        double b2 = BOTTOM_CAL_CODE_MID,  p2 = BOTTOM_CAL_PERCEIVED_MID;
        double b3 = BOTTOM_CAL_CODE_HIGH, p3 = BOTTOM_CAL_LEVEL_HIGH / 100.0;

        // A single (A, C) pair can only satisfy three anchors if d is right, and d is the
        // one constant the anchors do not give directly. It is recovered by bisection: the
        // span ratio below is independent of A and C, so it pins d alone.
        double target = (p3 - p1) / (p2 - p1);
        double lo = 0.0, hi = 1e4;
        for (int i = 0; i < 400; i++) {
            double mid = (lo + hi) / 2.0;
            double r = Math.log((b3 + mid) / (b1 + mid)) / Math.log((b2 + mid) / (b1 + mid));
            if (r < target) lo = mid; else hi = mid;
        }
        double d = (lo + hi) / 2.0;

        double a = (p3 - p1) / Math.log((b3 + d) / (b1 + d));
        return new double[]{ d, a, p1 - a * Math.log(b1 + d) };
    }

    private int bottomSysfs(int level) {
        int l = Math.max(1, Math.min(100, level));
        double p = l / 100.0;
        double d = BOTTOM_LOG_LAW[0], a = BOTTOM_LOG_LAW[1], c = BOTTOM_LOG_LAW[2];
        long code = Math.round(Math.exp((p - c) / a) - d);
        return (int) Math.max(BOTTOM_SYSFS_MIN, code);
    }

    private int bottomBacklightValue() {
        int level = Settings.System.getInt(context.getContentResolver(),
            "dual_screen_brightness_level", 50);
        return bottomSysfs(level);
    }

    private String panel0Zero() {
        return "echo 0 > /sys/class/backlight/panel0-backlight/brightness"
             + "; echo " + bottomBacklightValue()
             + " > /sys/class/backlight/panel1-backlight/brightness";
    }

    private String panel1Zero() {
        return "echo " + topBacklightValue()
             + " > /sys/class/backlight/panel0-backlight/brightness"
             + "; echo 0 > /sys/class/backlight/panel1-backlight/brightness";
    }

    private String panelBothOn() {
        return "echo " + topBacklightValue()
             + " > /sys/class/backlight/panel0-backlight/brightness"
             + "; echo " + bottomBacklightValue()
             + " > /sys/class/backlight/panel1-backlight/brightness";
    }

    /** Queues a shell command, replacing any queued command with the same key. */
    private void enqueueCommand(String coalesceKey, String command) {
        synchronized (cmdLock) {
            pendingCmds.remove(coalesceKey);   // re-insert so it drains in queue order
            pendingCmds.put(coalesceKey, command);
            cmdLock.notifyAll();
            if (cmdWorker == null) {
                cmdWorker = new Thread(this::drainCommands, "thor-cmd");
                cmdWorker.setDaemon(true);
                cmdWorker.start();
            }
        }
    }

    private void drainCommands() {
        while (true) {
            try {
                synchronized (cmdLock) {
                    while (pendingCmds.isEmpty()) cmdLock.wait();
                }
                // Collect the rest of a drag burst before spending a su process.
                // Deliberately outside the lock: holding it across the sleep would
                // block the JS thread inside enqueueCommand for the same duration.
                Thread.sleep(60);
                java.util.List<String> batch;
                synchronized (cmdLock) {
                    batch = new java.util.ArrayList<>(pendingCmds.values());
                    pendingCmds.clear();
                }
                runBatch(batch);
            } catch (InterruptedException e) {
                return;
            } catch (Exception ignored) {}
        }
    }

    // su without -c reads commands from stdin, so one process handles the whole
    // batch; closing the stream sends EOF and lets it exit.
    private void runBatch(java.util.List<String> commands) {
        try {
            Process p = Runtime.getRuntime().exec(new String[]{"/product/bin/su"});
            StringBuilder sb = new StringBuilder();
            for (String c : commands) sb.append(c).append('\n');
            p.getOutputStream().write(sb.toString().getBytes());
            p.getOutputStream().flush();
            p.getOutputStream().close();
            p.waitFor(3, TimeUnit.SECONDS);
        } catch (Exception ignored) {}
    }
}

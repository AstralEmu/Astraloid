package com.thor.assistant;

import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.Point;
import android.media.AudioManager;
import android.hardware.display.DisplayManager;
import android.os.BatteryManager;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.system.Os;
import android.util.Log;
import android.view.Display;
import android.webkit.JavascriptInterface;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileOutputStream;
import java.io.FileReader;
import java.nio.charset.StandardCharsets;

public class ThorJsBridge {

    private static final String TAG = "ThorJsBridge";

    // Sysfs interfaces proved by the synced kernel and device sources
    // (docs/hardware.md). The hwmon index is allocated at runtime, so the fan
    // device is identified by the driver its parent is bound to.
    private static final String LED_ROOT = "/sys/class/leds";
    private static final String[] LED_NODES = {
        "left:stick:0",  "left:stick:1",  "left:stick:2",  "left:stick:3",
        "right:stick:0", "right:stick:1", "right:stick:2", "right:stick:3",
    };
    private static final String HWMON_ROOT = "/sys/class/hwmon";
    private static final String GPU_CLASS = "/sys/class/kgsl";
    private static final String MEASURED_FPS = "/sys/class/drm/sde-crtc-0/measured_fps";
    private static final String JOYSTICK_TRIGGERS =
        "/sys/class/moorechip-joystick/joystick/triggers";

    // peak_refresh_rate / min_refresh_rate (float Hz)
    public static final float FPS_60  = 60.0f;
    public static final float FPS_120 = 120.0f;

    private final Context context;
    private final Runnable onDismiss;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    // CPU usage delta tracking
    private long[] prevCpuTimes = null;

    // Last known foreground package (updated by ThorOverlay.notifyForeground)
    private volatile String currentPackage = "";
    private volatile int statusBarInset = 0;

    private ThorMappingEngine mappingEngine;
    private ThorTopOverlay    topOverlay;
    private ConfigPacks       configPacks;
    private final ThorScreenControls screens;
    private final ThorBottomVolume  bottomVolume;
    private volatile String   overlayTargetPkg = null;

    public ThorJsBridge(Context context, Runnable onDismiss) {
        this.context = context;
        this.onDismiss = onDismiss;
        this.screens = new ThorScreenControls(context);
        this.bottomVolume = new ThorBottomVolume(context);
    }

    public void setMappingEngine(ThorMappingEngine engine) { this.mappingEngine = engine; }
    public void setTopOverlay(ThorTopOverlay overlay)      { this.topOverlay    = overlay; }
    public void setConfigPacks(ConfigPacks packs)          { this.configPacks   = packs; }

    // ── Config packs (tk-98547f) ─────────────────────────────────────────────
    // The React side reads the per-file report of the three-way merge and
    // applies or denies the whole pack; no line is chosen by hand.

    @JavascriptInterface
    public String getConfigPacks() {
        return configPacks == null ? "[]" : configPacks.statusJson();
    }

    @JavascriptInterface
    public String getConfigPack(String id) {
        return configPacks == null ? "{}" : configPacks.detailJson(id);
    }

    @JavascriptInterface
    public boolean isConfigPacksLoading() {
        return configPacks != null && configPacks.isLoading();
    }

    @JavascriptInterface
    public boolean isConfigPacksFailed() {
        return configPacks != null && configPacks.lastFailed();
    }

    @JavascriptInterface
    public boolean refreshConfigPacks() {
        return configPacks != null && configPacks.refresh();
    }

    @JavascriptInterface
    public boolean downloadConfigPack(String id) {
        return configPacks != null && configPacks.download(id);
    }

    @JavascriptInterface
    public boolean unlinkConfigPack(String id) {
        return configPacks != null && configPacks.unlink(id);
    }

    /** System (Material You) colour tones, so the packs tab follows the wallpaper palette. */
    @JavascriptInterface
    public String getSystemPalette() {
        return configPacks == null ? "{}" : configPacks.paletteJson();
    }

    @JavascriptInterface
    public boolean applyConfigPack(String id) {
        return configPacks != null && configPacks.apply(id);
    }

    @JavascriptInterface
    public boolean denyConfigPack(String id) {
        return configPacks != null && configPacks.deny(id);
    }

    @JavascriptInterface
    public boolean getConfigPackAuto() {
        return configPacks == null || configPacks.autoApply();
    }

    @JavascriptInterface
    public void setConfigPackAuto(boolean enabled) {
        if (configPacks != null) configPacks.setAutoApply(enabled);
    }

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

    private BatteryManager batteryManager() {
        return (BatteryManager) context.getSystemService(Context.BATTERY_SERVICE);
    }

    @JavascriptInterface
    public int getBatteryLevelPct() {
        return batteryManager().getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY);
    }

    /** Negative = discharging, positive = charging (microamps). */
    @JavascriptInterface
    public long getBatteryCurrentUa() {
        return batteryManager().getIntProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW);
    }

    /** Live voltage in microvolts, from the sticky battery broadcast (millivolts). */
    @JavascriptInterface
    public long getBatteryVoltageUv() {
        Intent battery = context.registerReceiver(null,
            new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
        return battery == null ? 0
            : battery.getIntExtra(BatteryManager.EXTRA_VOLTAGE, 0) * 1000L;
    }

    // ── Display / FPS ─────────────────────────────────────────────────────────

    /**
     * Called once at service start (after every boot) to re-apply volatile
     * state. The top backlight has a framework owner (SCREEN_BRIGHTNESS); the
     * bottom panel and the stick LEDs have none, so the persisted values are
     * re-applied. Bottom brightness and LED state live in app preferences.
     */
    public void restorePersistedState() {
        String cs = context.getSharedPreferences("thor", android.content.Context.MODE_PRIVATE)
            .getString("ctrl_style", "nintendo");
        if (!"nintendo".equals(cs)) {
            mainHandler.postDelayed(() -> applyCtrlStyle(cs), 500);
        }
        setTopBrightness(getTopBrightness());
        setBottomBrightness(getBottomBrightness());
        setJoystickLightColor(getJoystickLightColor());
        setJoystickLightEnabled(getJoystickLightEnabled());
        screens.restore();
        bottomVolume.start();
        restoreTriggerMode();
        // After the brightness restore: a blanked panel stays dark.
        setDisplayMode(getDisplayMode());
    }

    /** Called when a task may have changed panel. */
    void onTasksChanged() {
        bottomVolume.refresh();
    }

    // ── Display mode ──────────────────────────────────────────────────────────

    @JavascriptInterface
    public int getDisplayMode() {
        return screens.displayMode();
    }

    @JavascriptInterface
    public void setDisplayMode(int mode) {
        int previous = screens.displayMode();
        screens.storeDisplayMode(mode);
        screens.applyBlanking(mode);
        if (ControlValues.blanksTop(mode)) setPanelBrightness(ThorDisplays.primary(context), 0f);
        else if (ControlValues.blanksTop(previous)) setTopBrightness(getTopBrightness());
        if (ControlValues.blanksBottom(mode)) setPanelBrightness(ThorDisplays.secondary(context), 0f);
        else if (ControlValues.blanksBottom(previous)) setBottomBrightness(getBottomBrightness());
    }

    /** True when the display mode left the panel that hosts the assistant dark. */
    boolean isBottomScreenOff() {
        return ControlValues.blanksBottom(getDisplayMode());
    }

    // ── Focus lock, theme ─────────────────────────────────────────────────────

    @JavascriptInterface
    public int getScreenFocusLock() {
        return screens.focusLock();
    }

    @JavascriptInterface
    public void setScreenFocusLock(int mode) {
        screens.setFocusLock(mode);
    }

    @JavascriptInterface
    public int getThemeMode() {
        return screens.themeMode();
    }

    @JavascriptInterface
    public void setThemeMode(int mode) {
        screens.setThemeMode(mode);
    }

    /** Resolved night bit of the platform configuration.
     *
     *  <p>The page cannot ask the WebView: this window is created from the
     *  assistant service, whose theme is not the system DayNight one, so
     *  prefers-color-scheme answers "light" while Android is dark (console
     *  156ea02, owner report 2026-12-16: the panel went white on a black OS).
     *  The Configuration of the app carries the bit the platform really
     *  resolved, MODE_NIGHT_AUTO included. */
    @JavascriptInterface
    public boolean isNightMode() {
        return (context.getResources().getConfiguration().uiMode
                & android.content.res.Configuration.UI_MODE_NIGHT_MASK)
            == android.content.res.Configuration.UI_MODE_NIGHT_YES;
    }

    // ── Button mode ───────────────────────────────────────────────────────────
    // ThorKeyService reads the preference at each press.

    @JavascriptInterface
    public boolean getButtonMode() {
        return context.getSharedPreferences("thor", Context.MODE_PRIVATE)
            .getBoolean(ButtonMode.PREF, false);
    }

    @JavascriptInterface
    public void setButtonMode(boolean enabled) {
        context.getSharedPreferences("thor", Context.MODE_PRIVATE)
            .edit().putBoolean(ButtonMode.PREF, enabled).apply();
    }

    // ── Trigger mode ──────────────────────────────────────────────────────────
    // The moorechip joystick driver owns the trigger behaviour; LineageOS
    // AynParts writes the same attribute.

    @JavascriptInterface
    public int getTriggerMode() {
        return ControlValues.triggerFromNode(readFile(JOYSTICK_TRIGGERS));
    }

    @JavascriptInterface
    public void setTriggerMode(int mode) {
        if (writeFile(JOYSTICK_TRIGGERS, ControlValues.triggerNode(mode))) {
            context.getSharedPreferences("thor", Context.MODE_PRIVATE)
                .edit().putInt("trigger_mode", mode).apply();
        }
    }

    /** The driver forgets the mode at reboot; an unset choice is left alone. */
    private void restoreTriggerMode() {
        int mode = context.getSharedPreferences("thor", Context.MODE_PRIVATE)
            .getInt("trigger_mode", -1);
        if (mode >= 0) setTriggerMode(mode);
    }

    // ── Bottom volume ─────────────────────────────────────────────────────────

    @JavascriptInterface
    public int getBottomVolume() {
        return bottomVolume.level();
    }

    @JavascriptInterface
    public void setBottomVolume(int level) {
        bottomVolume.setLevel(level);
    }

    // ── GPU readouts ──────────────────────────────────────────────────────────

    @JavascriptInterface
    public int getGpuBusyPct() {
        String s = readGpu("gpu_busy_percentage");
        try { return Integer.parseInt(s.replaceAll("[^0-9]", "")); }
        catch (NumberFormatException e) { return 0; }
    }

    @JavascriptInterface
    public long getGpuClockHz() {
        try { return Long.parseLong(readGpu("gpuclk").trim()); }
        catch (NumberFormatException e) { return 0; }
    }

    /** The kgsl device that exposes the attribute, whatever its name. */
    private String readGpu(String attribute) {
        File[] devices = new File(GPU_CLASS).listFiles();
        if (devices != null) {
            for (File device : devices) {
                File node = new File(device, attribute);
                if (node.exists()) return String.valueOf(readFile(node.getPath()));
            }
        }
        return "";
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

    // ── Display ───────────────────────────────────────────────────────────────

    /** Raw pixel width of the primary panel, or 0 when it cannot be measured. */
    @JavascriptInterface
    public int getDisplayWidth() {
        Point size = ThorDisplays.size(ThorDisplays.primary(context));
        return size == null ? 0 : size.x;
    }

    /** Raw pixel height of the primary panel, or 0 when it cannot be measured. */
    @JavascriptInterface
    public int getDisplayHeight() {
        Point size = ThorDisplays.size(ThorDisplays.primary(context));
        return size == null ? 0 : size.y;
    }

    /** Frames per second the top panel really presents, as the module reads it:
     *  "fps: 59.8 duration:..." from the display driver. */
    @JavascriptInterface
    public String getMeasuredFps() {
        String s = readFile(MEASURED_FPS);
        int start = s.indexOf("fps: ");
        if (start < 0) return "0";
        String rest = s.substring(start + 5).trim();
        int space = rest.indexOf(' ');
        try {
            return String.valueOf(Math.round(
                Float.parseFloat(space > 0 ? rest.substring(0, space) : rest)));
        } catch (NumberFormatException e) {
            return "0";
        }
    }

    // ── Controller style ──────────────────────────────────────────────────────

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

    // ── Fan ──────────────────────────────────────────────────────────────────
    // The pwm-fan driver registers a hwmon device named "pwmfan" with "pwm1"
    // (0-255). The thermal governor also drives this PWM through its cooling
    // device mapping, so a manual value lasts until the next thermal update.

    /** Returns the fan duty cycle as a percentage (0-100). */
    @JavascriptInterface
    public int getFanMode() {
        String path = fanPwmPath();
        if (path == null) return 0;
        try { return Integer.parseInt(readFile(path).trim()) * 100 / 255; }
        catch (Exception e) { return 0; }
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
        setPanelBrightness(ThorDisplays.primary(context), Math.min(255, clamped) / 255f);
    }

    /** Bottom screen brightness: app preference, range 0-100. */
    @JavascriptInterface
    public int getBottomBrightness() {
        return bottomLevel();
    }

    @JavascriptInterface
    public void setBottomBrightness(int level) {
        int clamped = Math.max(1, Math.min(100, level));
        context.getSharedPreferences("thor", Context.MODE_PRIVATE)
            .edit().putInt("bottom_brightness", clamped).apply();
        setPanelBrightness(ThorDisplays.secondary(context), bottomSysfs(clamped) / 4095f);
    }

    // ── Joystick LED ─────────────────────────────────────────────────────────
    // The htr3212 driver exposes four addressable zones per stick as
    // /sys/class/leds/{left,right}:stick:{0..3}, with the multicolor class
    // attributes "multi_intensity" ("r g b", 0-255) and "brightness".

    @JavascriptInterface
    public int getJoystickLightEnabled() {
        try {
            return Integer.parseInt(readFile(ledPath(0, "brightness")).trim()) > 0 ? 1 : 0;
        } catch (Exception e) { return 0; }
    }

    @JavascriptInterface
    public void setJoystickLightEnabled(int enabled) {
        String value = enabled != 0 ? "255" : "0";
        for (String node : LED_NODES) {
            writeFile(LED_ROOT + "/" + node + "/brightness", value);
        }
    }

    /** Returns the first stick LED color as a signed ARGB int. */
    @JavascriptInterface
    public int getJoystickLightColor() {
        String[] rgb = readFile(ledPath(0, "multi_intensity")).trim().split("\\s+");
        try {
            int r = Integer.parseInt(rgb[0]);
            int g = Integer.parseInt(rgb[1]);
            int b = Integer.parseInt(rgb[2]);
            return 0xFF000000 | (r << 16) | (g << 8) | b;
        } catch (Exception e) { return 0xFFFFFFFF; }
    }

    /** @param argb signed ARGB int (e.g. 0xFFFF0000 = -65536 for full red). */
    @JavascriptInterface
    public void setJoystickLightColor(int argb) {
        int r = (argb >> 16) & 0xFF;
        int g = (argb >> 8) & 0xFF;
        int b = argb & 0xFF;
        String value = r + " " + g + " " + b;
        for (String node : LED_NODES) {
            writeFile(LED_ROOT + "/" + node + "/multi_intensity", value);
        }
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

    /** Height of the visible status bar over the bottom panel, in CSS pixels. */
    @JavascriptInterface
    public int getStatusBarInset() {
        return statusBarInset;
    }

    /** Called by ThorOverlay (not JS) when the window insets change. */
    public void setStatusBarInset(int height) {
        statusBarInset = height;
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

    /** Record the mapping profile a game applies (tk-c1fb85). */
    @JavascriptInterface
    public boolean setActiveLayout(String pkg, String slot) {
        if (mappingEngine == null || pkg == null || slot == null) return false;
        return mappingEngine.saveActiveSlot(pkg, slot);
    }

    /** The validated mapping profile of pkg (tk-bdf9b4). */
    @JavascriptInterface
    public String getActiveLayout(String pkg) {
        if (mappingEngine == null || pkg == null) return "default";
        return mappingEngine.getActiveSlot(pkg);
    }

    @JavascriptInterface
    public boolean renameProfile(String pkg, String from, String to) {
        if (mappingEngine == null || pkg == null || from == null || to == null) return false;
        return mappingEngine.renameProfile(pkg, from, to);
    }

    /** Delete a named profile, or clear the default one. */
    @JavascriptInterface
    public boolean deleteProfile(String pkg, String slot) {
        if (mappingEngine == null || pkg == null || slot == null) return false;
        return mappingEngine.deleteProfile(pkg, slot);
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

    // ── Settings and sysfs helpers ────────────────────────────────────────────
    // The app runs at a normal app UID with the hardware supplementary GID and
    // has no su: the framework settings go through the provider, and the sysfs
    // nodes are writable through the app domain in overlay/sepolicy.

    private void putSystemInt(String key, int value) {
        Settings.System.putInt(context.getContentResolver(), key, value);
    }

    private void putSystemFloat(String key, float value) {
        Settings.System.putFloat(context.getContentResolver(), key, value);
    }

    private boolean writeFile(String path, String value) {
        try (FileOutputStream out = new FileOutputStream(path)) {
            out.write(value.getBytes(StandardCharsets.UTF_8));
            return true;
        } catch (Exception e) {
            Log.w(TAG, "cannot write " + path, e);
            return false;
        }
    }

    private static String ledPath(int index, String attribute) {
        return LED_ROOT + "/" + LED_NODES[index] + "/" + attribute;
    }

    /**
     * Finds the pwm-fan hwmon node; the hwmon index is allocated dynamically.
     * The parent device is bound to the "pwm-fan" driver, and the driver core
     * creates the device/driver symlink pair, so reading that link identifies
     * the fan without opening any unlabelled sysfs attribute file.
     */
    private String fanPwmPath() {
        File[] dirs = new File(HWMON_ROOT).listFiles();
        if (dirs == null) return null;
        for (File dir : dirs) {
            try {
                String driver = Os.readlink(new File(dir, "device/driver").getPath());
                int slash = driver.lastIndexOf('/');
                if ("pwm-fan".equals(slash < 0 ? driver : driver.substring(slash + 1))) {
                    return new File(dir, "pwm1").getAbsolutePath();
                }
            } catch (Exception ignored) {
                // A hwmon device with no parent, no driver or no permission is not the fan.
            }
        }
        return null;
    }

    private int bottomLevel() {
        return context.getSharedPreferences("thor", Context.MODE_PRIVATE)
            .getInt("bottom_brightness", 50);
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

    /** Backlight of one panel, 0 to 1, through the display service: the sysfs
     *  nodes belong to the vendor graphics policy. */
    private void setPanelBrightness(Display panel, float value) {
        if (panel == null) {
            Log.w(TAG, "no panel to set the brightness of");
            return;
        }
        context.getSystemService(DisplayManager.class)
            .setBrightness(panel.getDisplayId(), value);
    }

    private int bottomSysfs(int level) {
        int l = Math.max(1, Math.min(100, level));
        double p = l / 100.0;
        double d = BOTTOM_LOG_LAW[0], a = BOTTOM_LOG_LAW[1], c = BOTTOM_LOG_LAW[2];
        long code = Math.round(Math.exp((p - c) / a) - d);
        return (int) Math.max(BOTTOM_SYSFS_MIN, code);
    }

}

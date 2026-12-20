package com.thor.assistant;

import android.app.ActivityManager.RunningTaskInfo;
import android.app.ActivityTaskManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.app.TaskStackListener;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.content.pm.ServiceInfo;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.net.wifi.WifiManager;
import android.os.PowerManager;
import android.os.SystemClock;
import android.os.UserManager;
import android.provider.Settings;
import android.util.Log;
import android.view.Display;

public class ThorAssistantService extends Service {

    private static final String CHANNEL_ID        = "thor_assistant";
    private static final int    NOTIF_ID          = 1;
    /** Sent by ThorKeyService when the AYN button is pressed. */
    public static final String ACTION_AYN_BUTTON = "com.thor.assistant.AYN_BUTTON";

    private static final String PREFS_NAME            = "thor_assistant";
    /** Set once this app has added the key service to the accessibility list. */
    private static final String PREF_KEY_ENABLED      = "key_service_enabled_by_app";
    /** The once-record of the module parity: the Wi-Fi scan throttle default is
     *  applied (settings global, written with WRITE_SECURE_SETTINGS). */
    private static final String PREF_KEY_SCAN_THROTTLE =
        "astraloid_default_wifi_scan_throttle";

    private static final String ACTION_DEBUG =
        "com.thor.assistant.DEBUG_CMD";

    private ThorOverlay        overlay;
    private ThorMappingEngine  mappingEngine;
    private ThorTopOverlay     topOverlay;
    private ThorDeviceServices deviceServices;
    private ConfigPacks        configPacks;
    private TaskStackListener  taskListener;
    private final Handler      mainHandler = new Handler(Looper.getMainLooper());
    private BroadcastReceiver  dbgReceiver;
    private DreamReceiver      dreamReceiver;

    @Override
    public void onCreate() {
        super.onCreate();
        // Must run before any WebView is instantiated in this process, whichever
        // overlay (top edit or bottom stats) is created first.
        android.webkit.WebView.setDataDirectorySuffix("thor_assistant");
        createNotificationChannel();
        startForeground(NOTIF_ID, buildNotification(),
            ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE);

        overlay = new ThorOverlay(this);
        overlay.restorePersistedState();

        mappingEngine = new ThorMappingEngine(this);
        topOverlay    = new ThorTopOverlay(this, overlay.getBridge());
        overlay.getBridge().setMappingEngine(mappingEngine);
        overlay.getBridge().setTopOverlay(topOverlay);
        deviceServices = new ThorDeviceServices(this);
        deviceServices.start();

        // Config packs: the latest mirror release is checked at start (a newer pack
        // applies itself when nothing conflicts) and after an app is installed.
        configPacks = new ConfigPacks(this);
        overlay.getBridge().setConfigPacks(configPacks);
        configPacks.start();

        // The foreground package comes from the system task stack and the AYN
        // button from the accessibility key filter; no broadcast is involved.
        taskListener = new ForegroundTaskListener(overlay, mappingEngine, mainHandler);
        try {
            ActivityTaskManager.getInstance().registerTaskStackListener(taskListener);
        } catch (Exception e) {
            Log.w("ThorAssistantService", "cannot observe the task stack", e);
        }

        // The debug receiver evaluates JavaScript and drives the overlays, a
        // second path into the bridge, so it is a development hook registered
        // only when DebugMode is on (never in a release build).
        if (DebugMode.enabled(this)) {
            dbgReceiver = new DebugReceiver(mappingEngine, overlay.getBridge());
            // Restrict it to ADB shell (DUMP) so no third-party app can reach
            // it. The app targets the current SDK, so the export state is
            // mandatory for a non-system action
            // (BroadcastController.registerReceiverWithFeatureTraced); EXPORTED
            // keeps the shell reachable, the DUMP permission is the access
            // control.
            registerReceiver(dbgReceiver, new IntentFilter(ACTION_DEBUG),
                android.Manifest.permission.DUMP, null, Context.RECEIVER_EXPORTED);
        }

        // Hide overlays while the screensaver is active so they don't occlude it.
        dreamReceiver = new DreamReceiver(overlay, topOverlay);
        IntentFilter dreamFilter = new IntentFilter();
        dreamFilter.addAction(Intent.ACTION_DREAMING_STARTED);
        dreamFilter.addAction(Intent.ACTION_DREAMING_STOPPED);
        registerReceiver(dreamReceiver, dreamFilter);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        // Secure settings are not readable before the user unlocks, so this runs
        // on every start: the BOOT_COMPLETED start after the direct-boot one
        // performs the real write.
        enableKeyService();
        applyWifiScanThrottleDefault();
        prepareOverlay();
        if (intent != null && ACTION_AYN_BUTTON.equals(intent.getAction())) {
            handleAynButton();
        }
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        if (taskListener != null) {
            try { ActivityTaskManager.getInstance().unregisterTaskStackListener(taskListener); }
            catch (Exception ignored) {}
            taskListener = null;
        }
        if (dbgReceiver != null) {
            try { unregisterReceiver(dbgReceiver); } catch (Exception ignored) {}
        }
        if (dreamReceiver != null) {
            try { unregisterReceiver(dreamReceiver); } catch (Exception ignored) {}
        }
        if (configPacks != null) configPacks.stop();
        if (deviceServices != null) deviceServices.stop();
        if (mappingEngine != null) mappingEngine.shutdown();
        if (overlay != null) overlay.release();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) { return null; }

    /** Receives the top task of the primary display from ActivityTaskManager. */
    static class ForegroundTaskListener extends TaskStackListener {
        private final ThorOverlay       overlay;
        private final ThorMappingEngine engine;
        private final Handler           mainHandler;
        ForegroundTaskListener(ThorOverlay o, ThorMappingEngine e, Handler h) {
            overlay = o; engine = e; mainHandler = h;
        }

        @Override
        public void onTaskStackChanged() {
            // A task may have changed panel: the bottom volume follows it.
            mainHandler.post(() -> overlay.getBridge().onTasksChanged());
        }

        @Override
        public void onTaskMovedToFront(RunningTaskInfo taskInfo) {
            if (taskInfo == null || taskInfo.topActivity == null) return;
            // The overlay covers the primary display; a task moved to the front
            // on the secondary display must not change its mapping.
            if (taskInfo.displayId != Display.DEFAULT_DISPLAY) return;
            final String pkg = taskInfo.topActivity.getPackageName();
            mainHandler.post(() -> {
                overlay.notifyForeground(pkg);
                engine.onForegroundChanged(pkg);
            });
        }
    }

    /** Posted so the start command returns first. A WebView needs the unlocked
     *  storage, so a start before the unlock leaves it to a later one. */
    private void prepareOverlay() {
        if (getSystemService(UserManager.class).isUserUnlocked()) {
            mainHandler.post(overlay::prepare);
        }
    }

    /** AYN button action: bottom-screen restore, or toggle. */
    private void handleAynButton() {
        // As the module: during the screensaver the button only wakes the device.
        if (dreamReceiver.dreaming) {
            getSystemService(PowerManager.class).wakeUp(
                SystemClock.uptimeMillis(), PowerManager.WAKE_REASON_APPLICATION,
                "thor:ayn-button");
            return;
        }
        if (overlay.getBridge().isBottomScreenOff()) {
            // As the module: the button first brings the dark panel back.
            overlay.getBridge().setDisplayMode(ControlValues.DISPLAY_DUAL);
            overlay.show();
        } else {
            overlay.toggle();
        }
    }

    /** Adds the accessibility service that owns the AYN key when the user has no
     *  say in it yet. The button is a regular key event (gpio-keys KEY_F24 mapped
     *  by Generic.kl); the accessibility key filter is the only framework path
     *  that delivers it to an app while another app holds the focused window.
     *  The service is added on the first start that can write secure settings,
     *  then a marker records it: the user removed it on purpose if it is absent
     *  afterwards, and a boot-time repair would undo that choice. A list that
     *  was already on before that start (an install upgraded from the old
     *  module) records the same marker, so a later removal stays removed. */
    private void enableKeyService() {
        try {
            // Secure settings live in credential-encrypted storage. Before the
            // user unlocks the read comes back empty, so a write would replace
            // the whole list with this one service and the marker would record
            // an enable that never reached the store. The BOOT_COMPLETED start
            // after the direct-boot one comes back here once it is readable.
            if (!getSystemService(UserManager.class).isUserUnlocked()) return;
            SharedPreferences prefs = getSharedPreferences(PREFS_NAME, MODE_PRIVATE);
            if (prefs.getBoolean(PREF_KEY_ENABLED, false)) return;
            String flat = new ComponentName(this, ThorKeyService.class).flattenToString();
            String enabled = Settings.Secure.getString(
                getContentResolver(), Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES);
            if (enabled == null) enabled = "";
            boolean present = false;
            for (String item : enabled.split(":")) {
                if (flat.equals(item)) {
                    present = true;
                    break;
                }
            }
            if (!present) {
                String next = enabled.isEmpty() ? flat : enabled + ":" + flat;
                Settings.Secure.putString(getContentResolver(),
                    Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES, next);
            }
            // On now, by this write or already before this start: an absent
            // entry from here on is the user's choice, never a boot repair.
            prefs.edit().putBoolean(PREF_KEY_ENABLED, true).apply();
        } catch (Exception e) {
            Log.w("ThorAssistantService", "cannot enable the AYN key service", e);
        }
    }

    /** Applies the first-boot default of the Wi-Fi scan throttling, which the
     *  old module set with a root-only shell command: the shell user cannot
     *  call it, and a separate root service existed only for this settings
     *  write. The platform-signed app holds NETWORK_SETTINGS and applies the
     *  default itself on the first start with unlocked storage; the module
     *  parity once-key records it, so a later user change stays. */
    private void applyWifiScanThrottleDefault() {
        try {
            // Global settings live in credential-encrypted storage: the
            // direct-boot start reads nothing yet and skips, like
            // enableKeyService().
            if (!getSystemService(UserManager.class).isUserUnlocked()) return;
            ContentResolver cr = getContentResolver();
            if (Settings.Global.getInt(cr, PREF_KEY_SCAN_THROTTLE, 0) == 1) return;
            getSystemService(WifiManager.class).setScanThrottleEnabled(false);
            // Recorded only after the call succeeded: a failed step is retried
            // at the next start, as in the module parity script.
            Settings.Global.putInt(cr, PREF_KEY_SCAN_THROTTLE, 1);
        } catch (Exception e) {
            Log.w("ThorAssistantService", "cannot disable the Wi-Fi scan throttling", e);
        }
    }

    /** ADB debug receiver — allows driving the overlay cycle without any UI.
     *  Usage:
     *    am broadcast -a com.thor.assistant.DEBUG_CMD --es cmd show --es pkg <pkg>
     *    am broadcast -a com.thor.assistant.DEBUG_CMD --es cmd hide
     *    am broadcast -a com.thor.assistant.DEBUG_CMD --es cmd eval --es js <expr>
     *  The eval result is logged under ThorDebug. */
    static class DebugReceiver extends BroadcastReceiver {
        private final ThorMappingEngine engine;
        private final ThorJsBridge      bridge;
        DebugReceiver(ThorMappingEngine e, ThorJsBridge b) {
            engine = e; bridge = b;
        }
        @Override
        public void onReceive(Context ctx, Intent intent) {
            String cmd = intent.getStringExtra("cmd");
            String pkg = intent.getStringExtra("pkg");
            if (cmd == null) return;
            android.util.Log.d("ThorDebug", "dbg cmd=" + cmd + " pkg=" + pkg);
            switch (cmd) {
                case "suspend": engine.suspendForEdit(); break;
                case "resume":  if (pkg != null) engine.loadForPkg(pkg); break;
                case "show":    if (pkg != null) bridge.showTopOverlay(pkg); break;
                case "hide":    bridge.hideTopOverlay(); break;
                case "eval":    { String js = intent.getStringExtra("js");
                                  if (js != null) bridge.evalInTopOverlay(js); } break;
            }
        }
    }

    static class DreamReceiver extends BroadcastReceiver {
        private final ThorOverlay    overlay;
        private final ThorTopOverlay topOverlay;
        private final DreamRestore   restore = new DreamRestore();
        boolean dreaming;
        DreamReceiver(ThorOverlay o, ThorTopOverlay t) { overlay = o; topOverlay = t; }

        @Override
        public void onReceive(Context ctx, Intent intent) {
            String action = intent.getAction();
            if (Intent.ACTION_DREAMING_STARTED.equals(action)) {
                // Screensaver starting — pull both overlays off the display.
                dreaming = true;
                if (topOverlay.isEditing()) topOverlay.hideEditMode();
                restore.started(overlay.isAttached());
                overlay.hide();
            } else if (Intent.ACTION_DREAMING_STOPPED.equals(action)) {
                // Screensaver ending — restore the panel only if it was open.
                dreaming = false;
                if (restore.stopped()) overlay.show();
            }
        }
    }

    private void createNotificationChannel() {
        NotificationChannel ch = new NotificationChannel(
            CHANNEL_ID, "Thor Assistant", NotificationManager.IMPORTANCE_MIN);
        ch.setShowBadge(false);
        getSystemService(NotificationManager.class).createNotificationChannel(ch);
    }

    private Notification buildNotification() {
        return new Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Thor Assistant")
            .setContentText(getString(R.string.waiting_ayn_button))
            .setSmallIcon(android.R.drawable.ic_menu_manage)
            .build();
    }
}

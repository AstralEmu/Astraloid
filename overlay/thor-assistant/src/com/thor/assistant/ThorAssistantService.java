package com.thor.assistant;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ServiceInfo;
import android.os.IBinder;

public class ThorAssistantService extends Service {

    private static final String CHANNEL_ID        = "thor_assistant";
    private static final int    NOTIF_ID          = 1;
    private static final String ACTION_BUTTON     = "action.tcc.button.key.event";
    private static final String ACTION_FOREGROUND =
        "com.retrostation.action.FOREGROUND_PACKAGE_CHANGED";

    private static final String ACTION_DEBUG =
        "com.thor.assistant.DEBUG_CMD";

    /** Signature permission declared by this app: only platform-signed components
     *  (the system and the Thor input service) may drive the AYN button path. */
    private static final String CONTROL_INPUT =
        "com.thor.assistant.permission.CONTROL_INPUT";

    private ThorOverlay        overlay;
    private ThorMappingEngine  mappingEngine;
    private ThorTopOverlay     topOverlay;
    private BroadcastReceiver  tccReceiver;
    private BroadcastReceiver  fgReceiver;
    private BroadcastReceiver  dbgReceiver;
    private BroadcastReceiver  dreamReceiver;

    @Override
    public void onCreate() {
        super.onCreate();
        // Must run before any WebView is instantiated in this process, whichever
        // overlay (top white/edit or bottom stats) is created first.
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
        overlay.getBridge().setThorOverlay(overlay);

        tccReceiver = new TccReceiver(overlay, topOverlay);
        registerReceiver(tccReceiver, new IntentFilter(ACTION_BUTTON), CONTROL_INPUT, null);

        fgReceiver = new ForegroundReceiver(overlay, mappingEngine);
        registerReceiver(fgReceiver, new IntentFilter(ACTION_FOREGROUND), Context.RECEIVER_EXPORTED);

        dbgReceiver = new DebugReceiver(mappingEngine, topOverlay, overlay.getBridge(), overlay);
        // The debug receiver evaluates JavaScript and drives the overlays: restrict it
        // to ADB shell (DUMP) so no third-party app can reach it.
        registerReceiver(dbgReceiver, new IntentFilter(ACTION_DEBUG),
            android.Manifest.permission.DUMP, null);

        // Hide overlays while the screensaver is active so they don't occlude it.
        dreamReceiver = new DreamReceiver(overlay, topOverlay);
        IntentFilter dreamFilter = new IntentFilter();
        dreamFilter.addAction(Intent.ACTION_DREAMING_STARTED);
        dreamFilter.addAction(Intent.ACTION_DREAMING_STOPPED);
        registerReceiver(dreamReceiver, dreamFilter);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        if (tccReceiver != null) {
            try { unregisterReceiver(tccReceiver); } catch (Exception ignored) {}
        }
        if (fgReceiver != null) {
            try { unregisterReceiver(fgReceiver); } catch (Exception ignored) {}
        }
        if (dbgReceiver != null) {
            try { unregisterReceiver(dbgReceiver); } catch (Exception ignored) {}
        }
        if (dreamReceiver != null) {
            try { unregisterReceiver(dreamReceiver); } catch (Exception ignored) {}
        }
        if (mappingEngine != null) mappingEngine.shutdown();
        if (overlay != null) overlay.hide();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) { return null; }

    static class ForegroundReceiver extends BroadcastReceiver {
        private final ThorOverlay       overlay;
        private final ThorMappingEngine engine;
        ForegroundReceiver(ThorOverlay o, ThorMappingEngine e) { overlay = o; engine = e; }

        @Override
        public void onReceive(Context ctx, Intent intent) {
            String pkg = intent.getStringExtra("current_package");
            if (pkg == null) return;
            overlay.notifyForeground(pkg);
            engine.onForegroundChanged(pkg);
        }
    }

    static class TccReceiver extends BroadcastReceiver {
        private final ThorOverlay    overlay;
        private final ThorTopOverlay topOverlay;
        TccReceiver(ThorOverlay o, ThorTopOverlay t) { overlay = o; topOverlay = t; }

        @Override
        public void onReceive(Context ctx, Intent intent) {
            boolean down      = intent.getBooleanExtra("key_action_down", false);
            boolean longPress = intent.getBooleanExtra("key_isLongPress", false);
            if (!down || longPress) return;
            // OLED white repair active → cancel it, same priority as bottom-screen restore.
            if (topOverlay.isWhiteMode() || overlay.isWhiteActive()) {
                topOverlay.hideWhiteMode();
                overlay.stopWhiteMode();
                ThorJsBridge b = overlay.getBridge();
                if (b != null) b.cancelOledPoweroff();
            } else if (overlay.isBottomScreenOff()) {
                overlay.restoreBottom();
            } else {
                overlay.toggle();
            }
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
        private final ThorTopOverlay    topOverlay;
        private final ThorJsBridge      bridge;
        private final ThorOverlay       overlay;
        DebugReceiver(ThorMappingEngine e, ThorTopOverlay t, ThorJsBridge b, ThorOverlay o) {
            engine = e; topOverlay = t; bridge = b; overlay = o;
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
                case "white":
                    // Debug: enter white mode on both screens, no poweroff.
                    if (!topOverlay.isEditing()) topOverlay.showWhiteMode();
                    overlay.setWhiteActive(true);
                    overlay.navigateTo("file:///android_asset/white.html");
                    break;
                case "restore":
                    topOverlay.hideWhiteMode();
                    overlay.stopWhiteMode();
                    bridge.cancelOledPoweroff();
                    break;
                case "repair":
                    // Debug: real OLED repair flow including scheduled poweroff.
                    bridge.startOledRepair(intent.getIntExtra("mins", 1));
                    break;
            }
        }
    }

    static class DreamReceiver extends BroadcastReceiver {
        private final ThorOverlay    overlay;
        private final ThorTopOverlay topOverlay;
        DreamReceiver(ThorOverlay o, ThorTopOverlay t) { overlay = o; topOverlay = t; }

        @Override
        public void onReceive(Context ctx, Intent intent) {
            String action = intent.getAction();
            if (Intent.ACTION_DREAMING_STARTED.equals(action)) {
                // Screensaver starting — pull both overlays off the display.
                if (topOverlay.isEditing()) topOverlay.hideEditMode();
                overlay.hide();
            } else if (Intent.ACTION_DREAMING_STOPPED.equals(action)) {
                // Screensaver ending — restore the stats overlay.
                overlay.show();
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
            .setContentText("Waiting for AYN button…")
            .setSmallIcon(android.R.drawable.ic_menu_manage)
            .build();
    }
}

package com.thor.assistant;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.database.ContentObserver;
import android.os.BatteryManager;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.provider.Settings;
import android.util.Log;
import android.view.Display;

/**
 * Background duties of the module's service.sh: the bottom panel follows the
 * refresh rate of the top one, and a nearly empty battery powers the device off.
 * The low battery warning is the system's own.
 */
final class ThorDeviceServices {

    private static final String TAG = "ThorDeviceServices";
    private static final String PEAK_REFRESH_RATE = "peak_refresh_rate";

    private final Context context;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private boolean shuttingDown;

    private final ContentObserver refreshRate = new ContentObserver(handler) {
        @Override
        public void onChange(boolean selfChange) {
            syncRefreshRate();
        }
    };

    private final BroadcastReceiver battery = new BroadcastReceiver() {
        @Override
        public void onReceive(Context ignored, Intent intent) {
            if (shuttingDown || !ControlValues.mustShutDown(
                    intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1),
                    intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1))) {
                return;
            }
            shuttingDown = true;
            context.getSystemService(PowerManager.class).shutdown(false, null, false);
        }
    };

    ThorDeviceServices(Context context) {
        this.context = context;
    }

    void start() {
        context.getContentResolver().registerContentObserver(
            Settings.System.getUriFor(PEAK_REFRESH_RATE), false, refreshRate);
        syncRefreshRate();
        context.registerReceiver(battery, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
    }

    void stop() {
        context.getContentResolver().unregisterContentObserver(refreshRate);
        context.unregisterReceiver(battery);
    }

    private void syncRefreshRate() {
        float hz = Settings.System.getFloat(context.getContentResolver(), PEAK_REFRESH_RATE, 0f);
        Display bottom = ThorDisplays.secondary(context);
        if (hz <= 0f || bottom == null) return;
        Display.Mode current = bottom.getMode();
        for (Display.Mode mode : bottom.getSupportedModes()) {
            if (mode.getPhysicalWidth() == current.getPhysicalWidth()
                    && mode.getPhysicalHeight() == current.getPhysicalHeight()
                    && Math.round(mode.getRefreshRate()) == Math.round(hz)) {
                bottom.setUserPreferredDisplayMode(mode, false);
                return;
            }
        }
        Log.w(TAG, "the bottom panel has no " + hz + " Hz mode");
    }
}

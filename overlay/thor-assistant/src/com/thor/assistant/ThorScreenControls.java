package com.thor.assistant;

import android.app.UiModeManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.hardware.input.InputManager;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.util.Log;
import android.view.Display;
import android.view.InputDevice;
import android.view.View;
import android.view.WindowManager;

/**
 * Display mode, focus lock and theme. The stock firmware services that consumed
 * these module settings do not exist on LineageOS, so the app does the work.
 */
final class ThorScreenControls implements InputManager.InputDeviceListener {

    private static final String TAG = "ThorScreenControls";
    private static final String KEY_DISPLAY = "display_mode";
    private static final String KEY_FOCUS = "focus_lock";
    private static final String KEY_FOCUS_BOOT = "focus_lock_boot";

    private final Context context;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Blank topBlank = new Blank();
    private final Blank bottomBlank = new Blank();

    ThorScreenControls(Context context) {
        this.context = context;
    }

    private SharedPreferences prefs() {
        return context.getSharedPreferences("thor", Context.MODE_PRIVATE);
    }

    /** Re-applies the persisted state at service start. */
    void restore() {
        // As the module's boot script: every boot locks the input to the top panel.
        int boot = Settings.Global.getInt(context.getContentResolver(),
            Settings.Global.BOOT_COUNT, 0);
        if (prefs().getInt(KEY_FOCUS_BOOT, -1) != boot) {
            prefs().edit().putInt(KEY_FOCUS_BOOT, boot)
                .putInt(KEY_FOCUS, ControlValues.FOCUS_TOP).apply();
        }
        context.getSystemService(InputManager.class).registerInputDeviceListener(this, handler);
        applyFocusLock();
    }

    /* ---- Display mode ---- */

    int displayMode() {
        return prefs().getInt(KEY_DISPLAY, ControlValues.DISPLAY_DUAL);
    }

    void storeDisplayMode(int mode) {
        prefs().edit().putInt(KEY_DISPLAY, mode).apply();
    }

    /** Covers the disabled panel with a black window that swallows its touches. */
    void applyBlanking(int mode) {
        handler.post(() -> {
            topBlank.set(ThorDisplays.primary(context), ControlValues.blanksTop(mode));
            bottomBlank.set(ThorDisplays.secondary(context), ControlValues.blanksBottom(mode));
        });
    }

    private final class Blank {
        private View view;
        private WindowManager windowManager;

        void set(Display display, boolean on) {
            if (!on) {
                if (view != null) windowManager.removeView(view);
                view = null;
                return;
            }
            if (view != null || display == null) return;
            int type = WindowManager.LayoutParams.TYPE_SECURE_SYSTEM_OVERLAY;
            Context window = context.createWindowContext(display, type, null);
            windowManager = window.getSystemService(WindowManager.class);
            WindowManager.LayoutParams params = new WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.MATCH_PARENT,
                type,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                    | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                android.graphics.PixelFormat.OPAQUE);
            params.setFitInsetsTypes(0);
            params.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS;
            view = new View(window);
            view.setBackgroundColor(Color.BLACK);
            windowManager.addView(view, params);
        }
    }

    /* ---- Focus lock ---- */

    int focusLock() {
        return prefs().getInt(KEY_FOCUS, ControlValues.FOCUS_TOP);
    }

    void setFocusLock(int mode) {
        prefs().edit().putInt(KEY_FOCUS, mode).apply();
        applyFocusLock();
    }

    /* Binds every gamepad to the locked panel, as LineageOS AynParts does.
     * Virtual gamepads are included: with a mapping layout loaded the game
     * only ever sees "Thor Virtual Gamepad" (overlay/input, uinput), so a lock
     * that skipped it changed nothing for the player (tk-617240). Auto (no
     * target) drops the association, which hands routing back to the focused
     * display. */
    private void applyFocusLock() {
        InputManager input = context.getSystemService(InputManager.class);
        int mode = focusLock();
        Display target = null;
        if (mode == ControlValues.FOCUS_TOP) target = ThorDisplays.primary(context);
        if (mode == ControlValues.FOCUS_BOTTOM) target = ThorDisplays.secondary(context);
        for (int id : input.getInputDeviceIds()) {
            InputDevice device = input.getInputDevice(id);
            if (device == null || !device.supportsSource(InputDevice.SOURCE_GAMEPAD)) {
                continue;
            }
            try {
                if (target == null) {
                    input.removeUniqueIdAssociationByDescriptor(device.getDescriptor());
                } else {
                    input.addUniqueIdAssociationByDescriptor(
                        device.getDescriptor(), target.getUniqueId());
                }
            } catch (RuntimeException e) {
                Log.e(TAG, "cannot set the focus lock of " + device.getName(), e);
            }
        }
    }

    @Override
    public void onInputDeviceAdded(int deviceId) {
        applyFocusLock();
    }

    @Override
    public void onInputDeviceRemoved(int deviceId) {}

    @Override
    public void onInputDeviceChanged(int deviceId) {}

    /* ---- Theme ---- */

    int themeMode() {
        return ControlValues.themeFromNight(
            context.getSystemService(UiModeManager.class).getNightMode());
    }

    void setThemeMode(int theme) {
        context.getSystemService(UiModeManager.class)
            .setNightMode(ControlValues.nightMode(theme));
    }
}

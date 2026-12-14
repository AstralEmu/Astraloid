package com.thor.assistant;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.AccessibilityServiceInfo;
import android.content.Context;
import android.content.Intent;
import android.hardware.input.InputManager;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.Display;
import android.view.InputDevice;
import android.view.KeyCharacterMap;
import android.view.KeyEvent;
import android.view.ViewConfiguration;
import android.view.accessibility.AccessibilityEvent;

/**
 * Receives the AYN button, and the gamepad HOME and BACK keys when the button
 * mode is on, as regular key events.
 *
 * <p>The button is a kernel gpio-keys key (custom_key on GPIO 41) that the
 * generic key layout maps to KEYCODE_F24. An app cannot register a global key
 * listener through InputManager, so the accessibility key filter is the only
 * framework path that delivers the key while another app owns the focused
 * window. This service requests that filter and nothing else, forwards a short
 * press to the assistant service, and opens the recents screen on a long press
 * (the console has no hardware recents key).
 *
 * <p>With the button mode on, HOME and BACK of a gamepad are taken over (see
 * {@link ButtonMode}). The filter runs before the window manager handles HOME,
 * and injected events never come back through it, so the software back of the
 * navigation bar is not affected. Every other key is left to the focused app.
 */
public class ThorKeyService extends AccessibilityService {

    /** A press held at least this long opens the recents screen. */
    private static final long LONG_PRESS_MS = 600;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Runnable longPress = this::showRecents;
    private boolean longPressFired;
    private ButtonMode buttonMode;

    @Override
    protected void onServiceConnected() {
        super.onServiceConnected();
        buttonMode = new ButtonMode(new ButtonMode.Sink() {
            @Override
            public void back(ButtonMode.Panel panel) {
                tap(KeyEvent.KEYCODE_BACK, displayId(panel));
            }

            @Override
            public void home(ButtonMode.Panel panel) {
                // The window manager handles HOME per display: it starts the
                // primary home on the default one, SECONDARY_HOME on the other.
                tap(KeyEvent.KEYCODE_HOME, displayId(panel));
            }
        }, new ButtonMode.Timer() {
            @Override
            public void schedule(Runnable task, long delayMs) {
                handler.postDelayed(task, delayMs);
            }

            @Override
            public void cancel(Runnable task) {
                handler.removeCallbacks(task);
            }
        }, ViewConfiguration.getLongPressTimeout());
        AccessibilityServiceInfo info = getServiceInfo();
        if (info != null) {
            info.flags |= AccessibilityServiceInfo.FLAG_REQUEST_FILTER_KEY_EVENTS;
            setServiceInfo(info);
        }
    }

    @Override
    public boolean onKeyEvent(KeyEvent event) {
        if (event.getKeyCode() != KeyEvent.KEYCODE_F24) return onButtonModeKey(event);
        switch (event.getAction()) {
            case KeyEvent.ACTION_DOWN:
                // The first event of a hold schedules the recents screen; the
                // repeats that follow are consumed without rescheduling.
                if (event.getRepeatCount() == 0) {
                    longPressFired = false;
                    handler.postDelayed(longPress, LONG_PRESS_MS);
                }
                break;
            case KeyEvent.ACTION_UP:
                handler.removeCallbacks(longPress);
                if (!longPressFired) openAssistant();
                break;
            default:
                break;
        }
        // Consume the AYN key so the focused app does not also act on it.
        return true;
    }

    private boolean onButtonModeKey(KeyEvent event) {
        ButtonMode.Button button;
        switch (event.getKeyCode()) {
            case KeyEvent.KEYCODE_HOME:
                button = ButtonMode.Button.HOME;
                break;
            case KeyEvent.KEYCODE_BACK:
                button = ButtonMode.Button.BACK;
                break;
            default:
                return false;
        }
        InputDevice device = event.getDevice();
        if (buttonMode == null || device == null
                || !device.supportsSource(InputDevice.SOURCE_GAMEPAD)) {
            return false;
        }
        switch (event.getAction()) {
            case KeyEvent.ACTION_DOWN:
                // Without a second panel the keys stay stock.
                boolean enabled = getSharedPreferences("thor", Context.MODE_PRIVATE)
                        .getBoolean(ButtonMode.PREF, false)
                        && ThorDisplays.secondary(this) != null;
                return buttonMode.down(button, enabled, event.getRepeatCount());
            case KeyEvent.ACTION_UP:
                return buttonMode.up(button, event.isCanceled());
            default:
                return false;
        }
    }

    /** Display id of a panel, or INVALID_DISPLAY when the panel is gone. */
    private int displayId(ButtonMode.Panel panel) {
        if (panel == ButtonMode.Panel.TOP) return Display.DEFAULT_DISPLAY;
        Display bottom = ThorDisplays.secondary(this);
        return bottom == null ? Display.INVALID_DISPLAY : bottom.getDisplayId();
    }

    private void openAssistant() {
        Intent intent = new Intent(this, ThorAssistantService.class);
        intent.setAction(ThorAssistantService.ACTION_AYN_BUTTON);
        startForegroundService(intent);
    }

    /**
     * Injects APP_SWITCH, which the window manager routes to the recents
     * screen. The app holds INJECT_EVENTS as a privileged system app; without
     * the grant the injection is refused and the event is dropped, leaving a
     * long press with no effect rather than a crash.
     */
    private void showRecents() {
        longPressFired = true;
        tap(KeyEvent.KEYCODE_APP_SWITCH, Display.INVALID_DISPLAY);
    }

    /**
     * Injects a key press. INVALID_DISPLAY leaves the choice of the display to
     * the input dispatcher, which takes the focused one.
     */
    private void tap(int keyCode, int displayId) {
        InputManager im = getSystemService(InputManager.class);
        if (im == null) return;
        long now = SystemClock.uptimeMillis();
        for (int action : new int[] {KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP}) {
            KeyEvent key = new KeyEvent(now, now, action, keyCode, 0, 0,
                    KeyCharacterMap.VIRTUAL_KEYBOARD, 0, KeyEvent.FLAG_FROM_SYSTEM,
                    InputDevice.SOURCE_KEYBOARD);
            key.setDisplayId(displayId);
            im.injectInputEvent(key, InputManager.INJECT_INPUT_EVENT_MODE_ASYNC);
        }
    }

    @Override
    public boolean onUnbind(Intent intent) {
        if (buttonMode != null) buttonMode.reset();
        return super.onUnbind(intent);
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {}

    @Override
    public void onInterrupt() {}
}

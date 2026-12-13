package com.thor.assistant;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.AccessibilityServiceInfo;
import android.content.Intent;
import android.hardware.input.InputManager;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.KeyEvent;
import android.view.accessibility.AccessibilityEvent;

/**
 * Receives the AYN button as a regular key event.
 *
 * <p>The button is a kernel gpio-keys key (custom_key on GPIO 41) that the
 * generic key layout maps to KEYCODE_F24. An app cannot register a global key
 * listener through InputManager, so the accessibility key filter is the only
 * framework path that delivers the key while another app owns the focused
 * window. This service requests that filter and nothing else, forwards a short
 * press to the assistant service, and opens the recents screen on a long press
 * (the console has no hardware recents key). Every other key is left to the
 * focused app.
 */
public class ThorKeyService extends AccessibilityService {

    /** A press held at least this long opens the recents screen. */
    private static final long LONG_PRESS_MS = 600;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Runnable longPress = this::showRecents;
    private boolean longPressFired;

    @Override
    protected void onServiceConnected() {
        super.onServiceConnected();
        AccessibilityServiceInfo info = getServiceInfo();
        if (info != null) {
            info.flags |= AccessibilityServiceInfo.FLAG_REQUEST_FILTER_KEY_EVENTS;
            setServiceInfo(info);
        }
    }

    @Override
    public boolean onKeyEvent(KeyEvent event) {
        if (event.getKeyCode() != KeyEvent.KEYCODE_F24) return false;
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
        InputManager im = getSystemService(InputManager.class);
        if (im == null) return;
        long now = SystemClock.uptimeMillis();
        im.injectInputEvent(new KeyEvent(now, now, KeyEvent.ACTION_DOWN,
                KeyEvent.KEYCODE_APP_SWITCH, 0), InputManager.INJECT_INPUT_EVENT_MODE_ASYNC);
        im.injectInputEvent(new KeyEvent(now, now, KeyEvent.ACTION_UP,
                KeyEvent.KEYCODE_APP_SWITCH, 0), InputManager.INJECT_INPUT_EVENT_MODE_ASYNC);
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {}

    @Override
    public void onInterrupt() {}
}

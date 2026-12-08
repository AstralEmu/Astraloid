package com.thor.assistant;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.AccessibilityServiceInfo;
import android.content.Intent;
import android.view.KeyEvent;
import android.view.accessibility.AccessibilityEvent;

/**
 * Receives the AYN button as a regular key event.
 *
 * <p>The button is a kernel gpio-keys key (custom_key on GPIO 41) that the
 * generic key layout maps to KEYCODE_F24. An app cannot register a global key
 * listener through InputManager, so the accessibility key filter is the only
 * framework path that delivers the key while another app owns the focused
 * window. This service requests that filter and nothing else, forwards F24 to
 * the assistant service, and leaves every other key to the focused app.
 */
public class ThorKeyService extends AccessibilityService {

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
        if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
            Intent intent = new Intent(this, ThorAssistantService.class);
            intent.setAction(ThorAssistantService.ACTION_AYN_BUTTON);
            startForegroundService(intent);
        }
        // Consume the AYN key so the focused app does not also act on it.
        return true;
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {}

    @Override
    public void onInterrupt() {}
}

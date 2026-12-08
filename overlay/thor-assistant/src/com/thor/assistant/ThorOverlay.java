package com.thor.assistant;

import android.content.Context;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.hardware.display.DisplayManager;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.view.Display;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.webkit.WebSettings;
import android.webkit.WebView;

import java.util.Locale;

import static android.view.WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED;
import static android.view.WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN;
import static android.view.WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE;
import static android.view.WindowManager.LayoutParams.MATCH_PARENT;
import static android.view.WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY;

public class ThorOverlay {

    private static final int DISPLAY_ID = 4;

    private final Context context;
    private WebView webView;
    private WindowManager windowManager;
    private Context windowContext;
    private ThorJsBridge bridge;
    private boolean initialized = false;
    private boolean attached = false;
    private boolean pageLoaded = false;
    private boolean whiteActive = false;

    public ThorOverlay(Context context) {
        this.context = context;
        // Bridge is created here (not in init) so restorePersistedState() can be called
        // immediately at service start without waiting for the first button press.
        bridge = new ThorJsBridge(context, new ThorOverlayHider(this));
    }

    public ThorJsBridge getBridge() { return bridge; }

    public boolean isAttached() {
        return attached;
    }

    /** Re-applies persisted settings (display mode, brightness) to volatile sysfs/props after reboot. */
    public void restorePersistedState() {
        bridge.restorePersistedState();
    }

    private void init() {
        if (initialized) return;
        Display display4 = getDisplay4();
        if (display4 == null) return;

        windowContext = context.createWindowContext(display4, TYPE_APPLICATION_OVERLAY, null);
        windowManager = windowContext.getSystemService(WindowManager.class);

        webView = new WebView(windowContext);
        webView.setLayerType(View.LAYER_TYPE_HARDWARE, null);
        webView.setBackgroundColor(Color.TRANSPARENT);
        webView.setVerticalScrollBarEnabled(false);
        webView.setHorizontalScrollBarEnabled(false);
        webView.setOverScrollMode(WebView.OVER_SCROLL_NEVER);

        WebSettings settings = webView.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setAllowFileAccess(true);
        // useWideViewPort/loadWithOverviewMode omitted: viewport meta already declares
        // width=device-width; these flags cause the renderer to scale down the layout.

        webView.addJavascriptInterface(bridge, "ThorBridge");
        // loadUrl is deferred to show() — the WebView must be attached to the display-4
        // window before loading so the Chromium sandbox allocates its surface on display 4.

        initialized = true;
    }

    /** True when a display-mode selection left the bottom panel dark or touch-disabled. */
    public boolean isBottomScreenOff() {
        int mode = Settings.System.getInt(context.getContentResolver(),
            "dual_screen_display_mode", 0);
        return mode == 1;
    }

    public void show() {
        if (attached) return;
        init();
        if (!initialized) return;

        WindowManager.LayoutParams params = new WindowManager.LayoutParams(
            MATCH_PARENT, MATCH_PARENT,
            TYPE_APPLICATION_OVERLAY,
            // FLAG_NOT_FOCUSABLE: overlay must not steal gamepad/key input from the game.
            // Touch events are dispatched by position and still reach the WebView.
            FLAG_LAYOUT_IN_SCREEN | FLAG_HARDWARE_ACCELERATED | FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT);
        params.gravity = Gravity.TOP | Gravity.START;

        windowManager.addView(webView, params);
        attached = true;

        // Load only after addView so the Chromium sandbox sees the display-4 surface.
        if (!pageLoaded) {
            webView.loadUrl("file:///android_asset/assistant.html");
            pageLoaded = true;
        }

        // Re-push the current foreground package so React state is fresh even when
        // the panel was hidden while the foreground changed (notifyForeground skips
        // detached WebViews, so the JS side can be stale on re-open).
        if (bridge != null) {
            String cur = bridge.getCurrentPackage();
            if (cur != null && !cur.isEmpty()) {
                // small delay so the WebView JS has finished (re-)executing
                new Handler(Looper.getMainLooper()).postDelayed(
                    () -> notifyForeground(cur), 300);
            }
        }
    }

    public void hide() {
        if (!attached) return;
        try { windowManager.removeView(webView); } catch (Exception ignored) {}
        attached = false;
    }

    public void toggle() {
        if (attached) hide();
        else show();
    }

    public void navigateTo(String url) {
        show();
        final WebView w = webView;
        if (w != null) w.post(() -> w.loadUrl(url));
    }

    public void notifyForeground(String pkg) {
        if (bridge != null) bridge.updateCurrentPackage(pkg);
        if (!attached || webView == null) return;
        String escaped = pkg.replace("'", "\\'");
        String js = String.format(Locale.ROOT,
            "window.dispatchEvent(new CustomEvent('foregroundApp',{detail:'%s'}))", escaped);
        new Handler(Looper.getMainLooper()).post(() -> webView.evaluateJavascript(js, null));
    }

    static class ThorOverlayHider implements Runnable {
        private final ThorOverlay overlay;
        ThorOverlayHider(ThorOverlay o) { overlay = o; }
        @Override public void run() { overlay.hide(); }
    }

    private Display getDisplay4() {
        DisplayManager dm = (DisplayManager) context.getSystemService(Context.DISPLAY_SERVICE);
        for (Display d : dm.getDisplays()) {
            if (d.getDisplayId() == DISPLAY_ID) return d;
        }
        return null;
    }

    /** Restores the bottom panel (image + touch) without touching the top screen. */
    public void restoreBottom() {
        if (bridge != null) bridge.restoreBottomScreen();
    }

    public void setWhiteActive(boolean active) { whiteActive = active; }
    public boolean isWhiteActive() { return whiteActive; }

    /** Cancels OLED white mode on the bottom screen and returns to the normal overlay. */
    public void stopWhiteMode() {
        if (!whiteActive) return;
        whiteActive = false;
        navigateTo("file:///android_asset/assistant.html");
    }
}

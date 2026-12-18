package com.thor.assistant;

import android.content.Context;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.util.Log;
import android.view.Display;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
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

    private static final String TAG = "ThorOverlay";

    private final Context context;
    private WebView webView;
    private WindowManager windowManager;
    private Context windowContext;
    private ThorJsBridge bridge;
    private boolean initialized = false;
    private boolean attached = false;
    private boolean pageLoaded = false;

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

    /** Re-applies the persisted brightness and stick LED state after reboot. */
    public void restorePersistedState() {
        bridge.restorePersistedState();
    }

    private void init() {
        if (initialized) return;
        Display bottom = ThorDisplays.secondary(context);
        if (bottom == null) {
            Log.w(TAG, "no secondary display: bottom overlay unavailable");
            return;
        }

        windowContext = context.createWindowContext(bottom, TYPE_APPLICATION_OVERLAY, null);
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
        /* The status bar is drawn above this window, which covers the whole
           panel. The page leaves that room free and drops its own clock while
           the bar is there (tk-12f60a); CSS pixels are density independent. */
        webView.setOnApplyWindowInsetsListener((view, insets) -> {
            int top = insets.getInsets(WindowInsets.Type.statusBars()).top;
            float density = view.getResources().getDisplayMetrics().density;
            bridge.setStatusBarInset((int) Math.ceil(top / density));
            ((WebView) view).evaluateJavascript(
                "window.dispatchEvent(new Event('statusBarInset'))", null);
            return view.onApplyWindowInsets(insets);
        });
        // loadUrl is deferred to show() — the WebView must be attached to the bottom
        // panel window before loading so the Chromium sandbox allocates its surface there.

        initialized = true;
    }

    /** Builds the WebView ahead of the first button press, so that press does not
     *  pay for loading the WebView provider. The page still loads in show(). */
    public void prepare() {
        init();
    }

    /** Drops a view that was prepared and never shown, and the shown one. */
    public void release() {
        hide();
        if (webView != null) webView.destroy();
        webView       = null;
        windowManager = null;
        windowContext = null;
        initialized   = false;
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
        /* Cover the whole panel: a window that fits the system bars stops at
           the transparent gesture navigation bar and the app behind shows
           through (tk-f30e33). */
        params.setFitInsetsTypes(0);
        params.setFitInsetsSides(0);

        windowManager.addView(webView, params);
        attached = true;

        // Load only after addView so the Chromium sandbox sees the bottom-panel surface.
        if (!pageLoaded) {
            webView.loadUrl("file:///android_asset/assistant.html");
            pageLoaded = true;
        }

        /* The panel stays open across an OS theme change: re-resolve the night
           bit and the palette instead of waiting for the next show(). */
        context.registerComponentCallbacks(new android.content.ComponentCallbacks() {
            @Override public void onConfigurationChanged(android.content.res.Configuration c) {
                final WebView w = webView;
                if (w != null) w.evaluateJavascript("window.__thorTheme && window.__thorTheme()", null);
            }
            @Override public void onLowMemory() {}
        });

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
        /* A WebView re-added after removeView paints nothing: its Chromium
           renderer dies with the detached view and never comes back, so the
           panel shows the app behind it after a dream cycle (console 156ea02,
           tk-bfe1ef). Destroy it and let show() build a fresh view, the way
           ThorTopOverlay does for its edit window. */
        if (webView != null) webView.destroy();
        webView       = null;
        windowManager = null;
        windowContext = null;
        attached      = false;
        initialized   = false;
        pageLoaded    = false;
        Log.i(TAG, "overlay hidden");
    }

    public void toggle() {
        if (attached) hide();
        else show();
    }

    public void notifyForeground(String pkg) {
        if (bridge != null) bridge.updateCurrentPackage(pkg);
        if (!attached || webView == null) return;
        String escaped = pkg.replace("'", "\\'");
        String js = String.format(Locale.ROOT,
            "window.dispatchEvent(new CustomEvent('foregroundApp',{detail:'%s'}))", escaped);
        // hide() destroys the view; a queued event must not touch it.
        final WebView w = webView;
        new Handler(Looper.getMainLooper()).post(() -> {
            if (w != null && w == webView) w.evaluateJavascript(js, null);
        });
    }

    static class ThorOverlayHider implements Runnable {
        private final ThorOverlay overlay;
        ThorOverlayHider(ThorOverlay o) { overlay = o; }
        @Override public void run() { overlay.hide(); }
    }

}

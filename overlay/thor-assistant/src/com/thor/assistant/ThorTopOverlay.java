package com.thor.assistant;

import android.content.Context;
import android.graphics.Color;
import android.net.Uri;
import android.graphics.PixelFormat;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.view.Display;
import android.view.Gravity;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.WindowManager;
import android.webkit.WebSettings;
import android.webkit.WebView;

import java.util.Locale;

import static android.view.WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED;
import static android.view.WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN;
import static android.view.WindowManager.LayoutParams.MATCH_PARENT;
import static android.view.WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY;

/**
 * Placement overlay on the primary (top) display.
 * Shown in edit mode only — game runs underneath, WebView receives touches to
 * drag and drop button markers.  Disappears completely when done.
 *
 * A fresh WebView + window context is created on every open and destroyed on
 * every close to avoid stale input/focus state between sessions.
 */
public class ThorTopOverlay {

    private static final String TAG = "ThorTopOverlay";

    private final Context      context;
    private final ThorJsBridge bridge;
    private MappingWebView     webView;
    private WindowManager      windowManager;
    private Context            windowContext;
    private boolean            attached    = false;
    private boolean            whiteMode   = false;
    private String             editingPkg  = null;

    public ThorTopOverlay(Context context, ThorJsBridge bridge) {
        this.context = context;
        this.bridge  = bridge;
    }

    public boolean isEditing()   { return attached && !whiteMode; }
    public boolean isWhiteMode() { return whiteMode; }
    public String  editingPkg()  { return editingPkg; }

    /** Show a full-white overlay on the primary (top) display for OLED pixel repair. */
    public void showWhiteMode() {
        if (attached) return;
        Display top = ThorDisplays.primary(context);
        if (top == null) return;
        windowContext = context.createWindowContext(top, TYPE_APPLICATION_OVERLAY, null);
        windowManager = windowContext.getSystemService(WindowManager.class);
        webView = new MappingWebView(windowContext, new PadSink(this));
        webView.setLayerType(View.LAYER_TYPE_HARDWARE, null);
        webView.setBackgroundColor(Color.WHITE);
        webView.setVerticalScrollBarEnabled(false);
        webView.setHorizontalScrollBarEnabled(false);
        webView.setOverScrollMode(WebView.OVER_SCROLL_NEVER);
        WebSettings ws = webView.getSettings();
        ws.setJavaScriptEnabled(false);
        ws.setAllowFileAccess(true);
        ws.setCacheMode(WebSettings.LOAD_NO_CACHE);
        WindowManager.LayoutParams params = new WindowManager.LayoutParams(
            MATCH_PARENT, MATCH_PARENT,
            TYPE_APPLICATION_OVERLAY,
            FLAG_LAYOUT_IN_SCREEN | FLAG_HARDWARE_ACCELERATED,
            PixelFormat.OPAQUE);
        params.gravity = Gravity.TOP | Gravity.START;
        /* Cover the whole panel instead of stopping above the transparent
           gesture navigation bar (tk-f30e33). */
        params.setFitInsetsTypes(0);
        params.setFitInsetsSides(0);
        windowManager.addView(webView, params);
        attached  = true;
        whiteMode = true;
        webView.loadUrl("file:///android_asset/white.html");
        Log.i(TAG, "white mode shown");
    }

    public void hideWhiteMode() {
        if (!whiteMode) return;
        try { windowManager.removeView(webView); } catch (Exception ignored) {}
        webView.destroy();
        webView       = null;
        windowManager = null;
        windowContext = null;
        attached      = false;
        whiteMode     = false;
        Log.i(TAG, "white mode hidden");
    }

    public void showEditMode(String pkg) {
        if (attached) return;

        Display top = ThorDisplays.primary(context);
        if (top == null) return;

        windowContext = context.createWindowContext(top, TYPE_APPLICATION_OVERLAY, null);
        windowManager = windowContext.getSystemService(WindowManager.class);

        webView = new MappingWebView(windowContext, new PadSink(this));
        webView.setLayerType(View.LAYER_TYPE_HARDWARE, null);
        webView.setBackgroundColor(Color.TRANSPARENT);
        webView.setVerticalScrollBarEnabled(false);
        webView.setHorizontalScrollBarEnabled(false);
        webView.setOverScrollMode(WebView.OVER_SCROLL_NEVER);
        webView.setFocusable(true);
        webView.setFocusableInTouchMode(true);

        WebSettings ws = webView.getSettings();
        ws.setJavaScriptEnabled(true);
        ws.setDomStorageEnabled(true);
        /* The overlay page is an app asset that changes with every install;
           an HTTP cache would serve the previous revision after an update. */
        ws.setCacheMode(WebSettings.LOAD_NO_CACHE);
        webView.clearCache(true);

        webView.addJavascriptInterface(bridge, "ThorBridge");

        editingPkg = pkg;

        WindowManager.LayoutParams params = new WindowManager.LayoutParams(
            MATCH_PARENT, MATCH_PARENT,
            TYPE_APPLICATION_OVERLAY,
            /* Focusable so the WebView receives gamepad key events. */
            FLAG_LAYOUT_IN_SCREEN | FLAG_HARDWARE_ACCELERATED,
            PixelFormat.TRANSLUCENT);
        params.gravity = Gravity.TOP | Gravity.START;
        /* Cover the whole panel instead of stopping above the transparent
           gesture navigation bar (tk-f30e33). */
        params.setFitInsetsTypes(0);
        params.setFitInsetsSides(0);

        /* Remote debugging so the page can be inspected from a host over the
           DevTools protocol. Harmless in production (localhost only). */
        WebView.setWebContentsDebuggingEnabled(true);

        windowManager.addView(webView, params);
        webView.requestFocus();
        attached = true;
        Log.i(TAG, "overlay shown for " + pkg);

        String url = "file:///android_asset/assistant.html?mode=mapping&pkg="
            + Uri.encode(pkg);
        webView.loadUrl(url);

        /* Tell the JS side we are now in mapping-edit mode. */
        new Handler(Looper.getMainLooper()).postDelayed(() -> dispatchEvent(pkg), 400);
    }

    public void hideEditMode() {
        if (!attached || whiteMode) return;
        try { windowManager.removeView(webView); } catch (Exception ignored) {}
        webView.destroy();
        webView        = null;
        windowManager  = null;
        windowContext  = null;
        attached       = false;
        editingPkg     = null;
        Log.i(TAG, "overlay hidden");
    }

    /** Debug hook: run JS inside the live overlay and log the result.
     *  Used from ADB to prove what the page can and cannot see. */
    public void evalJs(String js) {
        final WebView wv = webView;
        if (wv == null) { android.util.Log.i("ThorTopOverlay", "eval: no webview"); return; }
        wv.post(() -> wv.evaluateJavascript(js,
            value -> android.util.Log.i("ThorTopOverlay", "eval=" + value)));
    }

    private void dispatchEvent(String pkg) {
        if (webView == null) return;
        String escaped = pkg.replace("'", "\\'");
        String js = String.format(Locale.ROOT,
            "window.dispatchEvent(new CustomEvent('mappingEdit',{detail:'%s'}))", escaped);
        webView.evaluateJavascript(js, null);
    }

    private void callJs(String js) {
        MappingWebView w = webView;
        if (w == null) return;
        w.evaluateJavascript(js, null);
    }

    /** Evaluate JS in the overlay page; the result is handed to cb. */
    public void evalJs(String js, android.webkit.ValueCallback<String> cb) {
        MappingWebView w = webView;
        if (w == null) { if (cb != null) cb.onReceiveValue("no-overlay"); return; }
        w.evaluateJavascript(js, cb);
    }

    /** Hands the pad's key/motion events to the page.
     *
     *  navigator.getGamepads() is dead here: Chromium's Android backend reads
     *  the pad nodes straight out of /dev/input, and SELinux denies that to an
     *  app, so the list stays empty no matter how the window is focused.  The
     *  events themselves do land on the focused window as ordinary key and
     *  motion events, so they are forwarded to JS from here instead. */
    private static class PadSink implements MappingWebView.Sink {

        private final ThorTopOverlay owner;

        PadSink(ThorTopOverlay owner) { this.owner = owner; }

        @Override public void onPadKey(int keyCode, boolean down) {
            Log.d(TAG, "pad key " + keyCode + (down ? " down" : " up"));
            owner.callJs("window.__thorPadKey&&window.__thorPadKey(" + keyCode
                + (down ? ",1)" : ",0)"));
        }
        @Override public void onPadAxis(int index, float value) {
            Log.d(TAG, "pad axis " + index + " = " + value);
            owner.callJs("window.__thorPadAxis&&window.__thorPadAxis(" + index + ","
                + Float.toString(value) + ")");
        }
    }

    /** WebView that turns physical gamepad input into page calls. */
    static class MappingWebView extends WebView {

        interface Sink {
            void onPadKey(int keyCode, boolean down);
            void onPadAxis(int index, float value);
        }

        private final Sink sink;
        /* HAT-axis edge tracker: the AYN Thor D-pad sends only EV_ABS HAT0X/Y,
         * never EV_KEY BTN_DPAD_*.  Android's WebView layer does not synthesise
         * KEYCODE_DPAD_* from HAT events, so we do it here on every threshold
         * crossing so the existing pad-button poll path can arm palette entries. */
        private boolean hatUp, hatDown, hatLeft, hatRight;

        MappingWebView(Context context, Sink sink) {
            super(context);
            this.sink = sink;
        }

        @Override
        public boolean dispatchKeyEvent(KeyEvent e) {
            int kc = e.getKeyCode();
            if (isPadKey(kc)) {
                int action = e.getAction();
                // A held button repeats; only the edges change state, and passing
                // the repeats on would spam the page with a JS call every few ms.
                if (e.getRepeatCount() == 0
                    && (action == KeyEvent.ACTION_DOWN || action == KeyEvent.ACTION_UP)) {
                    sink.onPadKey(kc, action == KeyEvent.ACTION_DOWN);
                }
                return true;
            }
            return super.dispatchKeyEvent(e);
        }

        @Override
        public boolean onGenericMotionEvent(MotionEvent e) {
            int src = e.getSource();
            boolean pad = (src & InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD
                       || (src & InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK;
            if (pad && e.getAction() == MotionEvent.ACTION_MOVE) {
                sink.onPadAxis(0, e.getAxisValue(MotionEvent.AXIS_X));      // LS X
                sink.onPadAxis(1, e.getAxisValue(MotionEvent.AXIS_Y));      // LS Y
                sink.onPadAxis(2, e.getAxisValue(MotionEvent.AXIS_RX));     // RS X
                sink.onPadAxis(3, e.getAxisValue(MotionEvent.AXIS_RY));     // RS Y
                float hx = e.getAxisValue(MotionEvent.AXIS_HAT_X);
                float hy = e.getAxisValue(MotionEvent.AXIS_HAT_Y);
                sink.onPadAxis(6, hx);
                sink.onPadAxis(7, hy);
                // The AYN Thor D-pad sends only EV_ABS HAT0X/Y; Android's WebView
                // does not auto-synthesise KEYCODE_DPAD_* from HAT, so we do it:
                boolean nowUp    = hy < -0.5f;
                boolean nowDown  = hy >  0.5f;
                boolean nowLeft  = hx < -0.5f;
                boolean nowRight = hx >  0.5f;
                if (nowUp    != hatUp)    { hatUp    = nowUp;    sink.onPadKey(KeyEvent.KEYCODE_DPAD_UP,    nowUp);    }
                if (nowDown  != hatDown)  { hatDown  = nowDown;  sink.onPadKey(KeyEvent.KEYCODE_DPAD_DOWN,  nowDown);  }
                if (nowLeft  != hatLeft)  { hatLeft  = nowLeft;  sink.onPadKey(KeyEvent.KEYCODE_DPAD_LEFT,  nowLeft);  }
                if (nowRight != hatRight) { hatRight = nowRight; sink.onPadKey(KeyEvent.KEYCODE_DPAD_RIGHT, nowRight); }
                return true;
            }
            return super.onGenericMotionEvent(e);
        }

        private static boolean isPadKey(int kc) {
            switch (kc) {
                case KeyEvent.KEYCODE_BUTTON_A:
                case KeyEvent.KEYCODE_BUTTON_B:
                case KeyEvent.KEYCODE_BUTTON_X:
                case KeyEvent.KEYCODE_BUTTON_Y:
                case KeyEvent.KEYCODE_BUTTON_L1:
                case KeyEvent.KEYCODE_BUTTON_R1:
                case KeyEvent.KEYCODE_BUTTON_L2:
                case KeyEvent.KEYCODE_BUTTON_R2:
                case KeyEvent.KEYCODE_BUTTON_THUMBL:
                case KeyEvent.KEYCODE_BUTTON_THUMBR:
                case KeyEvent.KEYCODE_BUTTON_START:
                case KeyEvent.KEYCODE_BUTTON_SELECT:
                case KeyEvent.KEYCODE_DPAD_UP:
                case KeyEvent.KEYCODE_DPAD_DOWN:
                case KeyEvent.KEYCODE_DPAD_LEFT:
                case KeyEvent.KEYCODE_DPAD_RIGHT:
                    return true;
                default:
                    return false;
            }
        }
    }
}

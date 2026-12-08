package com.thor.dreams;

import android.app.Presentation;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.hardware.display.DisplayManager;
import android.os.Bundle;
import android.service.dreams.DreamService;
import android.view.Display;
import android.view.KeyEvent;
import android.view.WindowManager;
import android.webkit.WebSettings;
import android.webkit.WebView;

public class ThorDreamService extends DreamService {

    private Presentation secondScreen;
    private HomeReceiver homeReceiver;

    static class HomeReceiver extends BroadcastReceiver {
        private final ThorDreamService dream;
        HomeReceiver(ThorDreamService d) { dream = d; }
        @Override public void onReceive(Context ctx, Intent intent) { dream.dismissAndWake(); }
    }

    @Override
    public void onCreate() {
        super.onCreate();
        WebView.setDataDirectorySuffix("thor_dream");
    }

    @Override
    public void onAttachedToWindow() {
        super.onAttachedToWindow();
        setInteractive(false);
        setFullscreen(true);
        setScreenBright(false);

        homeReceiver = new HomeReceiver(this);
        registerReceiver(homeReceiver, new IntentFilter(Intent.ACTION_CLOSE_SYSTEM_DIALOGS));

        setContentView(makeWebView(this));
        attachSecondScreen();
    }

    @Override
    public void onDetachedFromWindow() {
        if (homeReceiver != null) {
            try { unregisterReceiver(homeReceiver); } catch (Exception ignored) {}
            homeReceiver = null;
        }
        if (secondScreen != null) {
            secondScreen.dismiss();
            secondScreen = null;
        }
        super.onDetachedFromWindow();
    }

    // Dismiss the secondary screen first, then wake — prevents the 16:9 flash
    // that occurs when the Presentation outlives the primary dream window transition.
    void dismissAndWake() {
        if (secondScreen != null) {
            secondScreen.dismiss();
            secondScreen = null;
        }
        wakeUp();
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        if (event.getAction() == KeyEvent.ACTION_DOWN) {
            dismissAndWake();
            return true;
        }
        return super.dispatchKeyEvent(event);
    }

    private void attachSecondScreen() {
        try {
            DisplayManager dm = (DisplayManager) getSystemService(Context.DISPLAY_SERVICE);
            if (dm == null) return;
            for (Display d : dm.getDisplays()) {
                if (d.getDisplayId() != Display.DEFAULT_DISPLAY) {
                    secondScreen = new SecondScreenPresentation(this, d, this);
                    secondScreen.show();
                    break;
                }
            }
        } catch (Exception ignored) {}
    }

    static WebView makeWebView(Context ctx) {
        WebView wv = new WebView(ctx);
        wv.setBackgroundColor(Color.BLACK);
        WebSettings s = wv.getSettings();
        s.setJavaScriptEnabled(true);
        s.setUseWideViewPort(true);
        s.setLoadWithOverviewMode(true);
        wv.loadUrl("file:///android_asset/screensaver.html");
        return wv;
    }

    static class SecondScreenPresentation extends Presentation {
        private final ThorDreamService dream;

        SecondScreenPresentation(Context ctx, Display d, ThorDreamService dream) {
            super(ctx, d);
            this.dream = dream;
        }

        @Override
        protected void onCreate(Bundle savedInstanceState) {
            super.onCreate(savedInstanceState);
            getWindow().setBackgroundDrawable(new ColorDrawable(Color.BLACK));
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN);
            WebView wv = makeWebView(getContext());
            wv.setOnTouchListener((v, e) -> { dream.dismissAndWake(); return true; });
            setContentView(wv);
        }
    }
}

package com.thor.eq;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.Intent;
import android.media.audiofx.DynamicsProcessing;
import android.os.IBinder;
import android.util.Log;

public class EqService extends Service {

    private static final String TAG = "ThorEQ";
    private static final String CHANNEL_ID = "thor_eq";

    // Original JamesDSP GraphicEQ curve (18 points)
    private static final float[] EQ_FREQS = {
        70, 110, 120, 200, 300, 444, 600, 700, 850,
        1200, 1860, 2800, 3800, 5000, 7000, 9050, 11000, 12000
    };
    private static final float[] EQ_GAINS = {
        -32f, -4.5f, -4f, -4f, -5f, -9f, -13.5f, -17f, -17f,
        -18.5f, -20f, -19.5f, -21.5f, -13f, -6f, -0.5f, 0.5f, -0.5f
    };
    // JamesDSP: output_postgain=15.0, limiter_threshold=-0.1, limiter_release=500ms
    private static final float POST_GAIN_DB   = 15.0f;
    private static final float LIM_THRESHOLD  = -0.1f;
    private static final float LIM_RELEASE_MS = 500.0f;

    private DynamicsProcessing mDynProc;

    @Override
    public void onCreate() {
        super.onCreate();
        // Stay foreground permanently — idle-kill prevention.
        // POST_NOTIFICATIONS not granted → Android 13 suppresses the notification silently.
        startForegroundMinimal();
        applyEq();
    }

    private void startForegroundMinimal() {
        NotificationManager nm = getSystemService(NotificationManager.class);
        NotificationChannel ch = new NotificationChannel(
                CHANNEL_ID, getString(R.string.notif_title), NotificationManager.IMPORTANCE_MIN);
        ch.setShowBadge(false);
        ch.setSound(null, null);
        nm.createNotificationChannel(ch);
        Notification n = new Notification.Builder(this, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_media_play)
                .setContentTitle(getString(R.string.notif_title))
                .setOngoing(false)
                .build();
        startForeground(1, n);
    }

    private void applyEq() {
        try {
            int numBands = EQ_FREQS.length;

            DynamicsProcessing.Eq preEq = new DynamicsProcessing.Eq(true, true, numBands);
            for (int i = 0; i < numBands; i++) {
                preEq.setBand(i, new DynamicsProcessing.EqBand(true, EQ_FREQS[i], EQ_GAINS[i]));
            }

            // Brickwall limiter: threshold=-0.1dBFS, release=500ms, postGain=+15dB
            DynamicsProcessing.Limiter limiter = new DynamicsProcessing.Limiter(
                /* inUse=     */ true,
                /* enabled=   */ true,
                /* linkGroup= */ 0,
                /* attackTime=*/ 0f,
                /* releaseTime*/ LIM_RELEASE_MS,
                /* ratio=     */ 1000f,
                /* threshold= */ LIM_THRESHOLD,
                /* postGain=  */ POST_GAIN_DB);

            DynamicsProcessing.Config.Builder builder =
                new DynamicsProcessing.Config.Builder(
                    0, 2,
                    /* preEqInUse=  */ true,  /* preEqBands= */ numBands,
                    /* mbcInUse=    */ false, /* mbcBands=   */ 0,
                    /* postEqInUse= */ false, /* postEqBands=*/ 0,
                    /* limiterInUse=*/ true);

            builder.setPreEqAllChannelsTo(preEq);
            builder.setLimiterAllChannelsTo(limiter);

            mDynProc = new DynamicsProcessing(0, 0, builder.build());
            mDynProc.setEnabled(true);
            Log.i(TAG, "EQ + limiter applied");

        } catch (Exception e) {
            Log.e(TAG, "Failed: " + e.getMessage(), e);
        }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        // Re-satisfy startForeground() contract on each startForegroundService() call.
        startForegroundMinimal();
        return START_STICKY;
    }

    @Override
    public IBinder onBind(Intent intent) { return null; }

    @Override
    public void onDestroy() {
        if (mDynProc != null) mDynProc.release();
        super.onDestroy();
    }
}

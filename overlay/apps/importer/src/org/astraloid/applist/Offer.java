// SPDX-License-Identifier: MPL-2.0

package org.astraloid.applist;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.util.Log;

import org.json.JSONException;

import java.io.IOException;
import java.util.List;

/** One notification per new set of pending apps; a dismissed one is not repeated. */
final class Offer {
    static final String TAG = "AstraloidAppList";
    private static final String CHANNEL = "offer";
    private static final String NOTIFIED = "notified";
    private static final int ID = 1;

    private Offer() {}

    static void notifyIfPending(Context context) {
        Pack pack = new Pack(context);
        List<String> pending;
        try {
            pending = pack.pending();
        } catch (IOException | JSONException e) {
            Log.e(TAG, "cannot read the app pack", e);
            return;
        }
        NotificationManager manager = context.getSystemService(NotificationManager.class);
        if (pending.isEmpty() || !manager.areNotificationsEnabled()
                || pending.toString().equals(pack.state().getString(NOTIFIED, null))) {
            return;
        }
        manager.createNotificationChannel(new NotificationChannel(CHANNEL,
                context.getString(R.string.channel_name), NotificationManager.IMPORTANCE_DEFAULT));
        PendingIntent open = PendingIntent.getActivity(context, 0,
                new Intent(context, OfferActivity.class), PendingIntent.FLAG_IMMUTABLE);
        manager.notify(ID, new Notification.Builder(context, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle(context.getString(R.string.notification_title))
                .setContentText(context.getString(R.string.notification_text, pending.size()))
                .setContentIntent(open)
                .setAutoCancel(true)
                .build());
        pack.state().edit().putString(NOTIFIED, pending.toString()).apply();
    }
}

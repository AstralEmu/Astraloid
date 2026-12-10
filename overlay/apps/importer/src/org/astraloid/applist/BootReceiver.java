// SPDX-License-Identifier: MPL-2.0

package org.astraloid.applist;

import android.app.job.JobInfo;
import android.app.job.JobScheduler;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;

import java.util.concurrent.TimeUnit;

public final class BootReceiver extends BroadcastReceiver {
    private static final int JOB = 1;

    @Override
    public void onReceive(Context context, Intent intent) {
        if (!Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())) {
            return;
        }
        Offer.notifyIfPending(context);
        context.getSystemService(JobScheduler.class).schedule(
                new JobInfo.Builder(JOB, new ComponentName(context, UpdateJob.class))
                        .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED)
                        .setPeriodic(TimeUnit.DAYS.toMillis(1))
                        .build());
    }
}

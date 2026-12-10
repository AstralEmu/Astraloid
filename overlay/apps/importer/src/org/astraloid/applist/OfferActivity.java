// SPDX-License-Identifier: MPL-2.0

package org.astraloid.applist;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.os.Bundle;
import android.util.Log;
import android.widget.Toast;

import org.json.JSONException;

import java.io.IOException;

/** Reached from the notification or the launcher, so it may start Obtainium. */
public final class OfferActivity extends Activity {
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        Pack pack = new Pack(this);
        try {
            if (!pack.pending().isEmpty()) {
                send(pack);
                return;
            }
        } catch (IOException | JSONException e) {
            fail(R.string.pack_unreadable, e);
            return;
        }
        new AlertDialog.Builder(this)
                .setTitle(R.string.resend_title)
                .setMessage(R.string.resend_message)
                .setPositiveButton(android.R.string.ok, (dialog, which) -> {
                    pack.forgetOffered();
                    send(pack);
                })
                .setNegativeButton(android.R.string.cancel, (dialog, which) -> finish())
                .setOnCancelListener(dialog -> finish())
                .show();
    }

    private void send(Pack pack) {
        try {
            pack.sendPending();
        } catch (IOException | JSONException | IllegalArgumentException e) {
            fail(R.string.pack_unreadable, e);
            return;
        } catch (ActivityNotFoundException e) {
            fail(R.string.send_failed, e);
            return;
        }
        // Entries left for a further link get their own notification.
        Offer.notifyIfPending(this);
        finish();
    }

    private void fail(int message, Exception e) {
        Log.e(Offer.TAG, getString(message), e);
        Toast.makeText(this, message, Toast.LENGTH_LONG).show();
        finish();
    }
}

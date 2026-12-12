// SPDX-License-Identifier: MPL-2.0
package org.astraloid.shizukutile;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ComponentName;
import android.content.Intent;
import android.os.Bundle;
import android.widget.Toast;

/**
 * Settings tile of the preinstalled Shizuku manager.
 *
 * <p>The manager is a privileged app with no launcher icon; Android Settings
 * lists this exported activity because of its EXTRA_SETTINGS intent filter and
 * its category meta-data (TileUtils.loadActivityTiles keeps only system apps).
 * The tile opens the manager's default activity and leaves the screen to it.
 */
public final class ShizukuSettingsActivity extends Activity {

    private static final ComponentName MANAGER = new ComponentName(
            "moe.shizuku.privileged.api", "moe.shizuku.manager.MainActivity");

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        try {
            startActivity(new Intent().setComponent(MANAGER));
        } catch (ActivityNotFoundException e) {
            Toast.makeText(this, R.string.manager_missing, Toast.LENGTH_LONG).show();
        }
        finish();
    }
}

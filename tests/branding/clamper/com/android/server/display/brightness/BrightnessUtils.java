/*
 * Test fixture for the dim ratio contract test (tests/branding/test.sh, tk-515538).
 * Stub of services BrightnessUtils, limited to clampAbsoluteBrightness with the same
 * constrain semantics between BRIGHTNESS_MIN and BRIGHTNESS_MAX as upstream.
 */
package com.android.server.display.brightness;

import android.os.PowerManager;

public final class BrightnessUtils {
    private BrightnessUtils() {}

    public static float clampAbsoluteBrightness(float value) {
        if (value < PowerManager.BRIGHTNESS_MIN) {
            return PowerManager.BRIGHTNESS_MIN;
        }
        if (value > PowerManager.BRIGHTNESS_MAX) {
            return PowerManager.BRIGHTNESS_MAX;
        }
        return value;
    }
}

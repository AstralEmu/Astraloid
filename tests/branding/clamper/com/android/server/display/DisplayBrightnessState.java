/*
 * Test fixture for the dim ratio contract test (tests/branding/test.sh, tk-515538).
 * Stub of services DisplayBrightnessState: the Builder the apply() glue of
 * BrightnessModifier drives. Only the members BrightnessModifier touches.
 */
package com.android.server.display;

import com.android.server.display.brightness.BrightnessReason;

public final class DisplayBrightnessState {
    public static final int CUSTOM_ANIMATION_RATE_NOT_SET = -1;

    private DisplayBrightnessState() {}

    public static final class Builder {
        private float brightness;
        private final BrightnessReason reason = new BrightnessReason();
        private boolean isSlowChange;
        private int customAnimationRate = CUSTOM_ANIMATION_RATE_NOT_SET;

        public Builder setBrightness(float brightness) {
            this.brightness = brightness;
            return this;
        }

        public float getBrightness() {
            return brightness;
        }

        public BrightnessReason getBrightnessReason() {
            return reason;
        }

        public Builder setIsSlowChange(boolean slow) {
            this.isSlowChange = slow;
            return this;
        }

        public Builder setCustomAnimationRate(int rate) {
            this.customAnimationRate = rate;
            return this;
        }
    }
}

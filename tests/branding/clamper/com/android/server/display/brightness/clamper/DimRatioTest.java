/*
 * Contract test for the dim ratio (tk-515538): the dim level of DisplayDimModifier must
 * also push down a panel that already works at or under the absolute dim level, by the
 * same visible ratio the primary panel gets, while the primary panel keeps the configured
 * dim level. The values are the ones measured on the console (ticket tk-515538): the top
 * panel at 0.5098 dims to 0.05, the bottom panel at 0.0835 barely moved to 0.0435.
 * argv[0] is the ratio parsed from the patched config resource by tests/branding/test.sh.
 */
package com.android.server.display.brightness.clamper;

import android.hardware.display.DisplayManagerInternal;
import android.os.PowerManager;

public final class DimRatioTest {
    private static void check(String label, float got, float want, float eps) {
        if (Math.abs(got - want) > eps) {
            throw new AssertionError(label + ": got " + got + " want " + want);
        }
        System.out.println("  " + label + ": " + got);
    }

    public static void main(String[] args) {
        if (args.length != 1) {
            throw new IllegalArgumentException("usage: DimRatioTest <dim ratio>");
        }
        float ratio = Float.parseFloat(args[0]);
        if (ratio <= 0.0f || ratio >= 1.0f) {
            throw new IllegalArgumentException("the dim ratio must be in (0,1): " + ratio);
        }
        float dimConfig = 0.05f;  // measured dim level of the top panel
        float minAmount = 0.04f;  // config_screenBrightnessMinimumDimAmountFloat default
        TestContext context = new TestContext(dimConfig, minAmount, ratio);
        DisplayDimModifier modifier = new DisplayDimModifier(0, context);
        DisplayManagerInternal.DisplayPowerRequest dim =
                new DisplayManagerInternal.DisplayPowerRequest();
        dim.policy = DisplayManagerInternal.DisplayPowerRequest.POLICY_DIM;

        check("top 0.5098 keeps the configured dim",
                modifier.getBrightnessAdjusted(0.5098f, dim), dimConfig, 1e-6f);
        float bottom = modifier.getBrightnessAdjusted(0.0835f, dim);
        check("bottom 0.0835 dims by the ratio", bottom, 0.0835f * ratio, 1e-6f);
        if (bottom >= 0.0835f - minAmount) {
            throw new AssertionError(
                    "the ratio did not push the bottom dim below the old minimum amount");
        }
        check("a nearly black panel stays at zero",
                modifier.getBrightnessAdjusted(0.01f, dim), 0.0f, 1e-9f);
        if (modifier.getModifier()
                != com.android.server.display.brightness.BrightnessReason.MODIFIER_DIMMED) {
            throw new AssertionError("the dim modifier lost its reason");
        }
        DisplayManagerInternal.DisplayPowerRequest bright =
                new DisplayManagerInternal.DisplayPowerRequest();
        bright.policy = DisplayManagerInternal.DisplayPowerRequest.POLICY_BRIGHT;
        if (modifier.shouldApply(bright)) {
            throw new AssertionError("the ratio applied outside the dim policy");
        }
        System.out.println("dim ratio contract: ok");
    }

    private static final class TestContext extends android.content.Context {
        private final float mDimConfig;
        private final float mMinAmount;
        private final float mRatio;

        TestContext(float dimConfig, float minAmount, float ratio) {
            mDimConfig = dimConfig;
            mMinAmount = minAmount;
            mRatio = ratio;
        }

        @SuppressWarnings("unchecked")
        @Override
        public <T> T getSystemService(Class<T> serviceClass) {
            if (serviceClass == PowerManager.class) {
                return (T) new TestPowerManager();
            }
            throw new IllegalArgumentException("only PowerManager is stubbed");
        }

        @Override
        public android.content.res.Resources getResources() {
            return new TestResources();
        }

        private final class TestPowerManager extends PowerManager {
            @Override
            public float getBrightnessConstraint(int displayId, int constraint) {
                if (constraint != PowerManager.BRIGHTNESS_CONSTRAINT_TYPE_DIM) {
                    throw new IllegalArgumentException("only the dim constraint is stubbed");
                }
                return mDimConfig;
            }
        }

        private final class TestResources extends android.content.res.Resources {
            @Override
            public float getFloat(int id) {
                if (id == com.android.internal.R.dimen
                        .config_screenBrightnessMinimumDimAmountFloat) {
                    return mMinAmount;
                }
                if (id == com.android.internal.R.dimen
                        .config_screenBrightnessDimRatioFloat) {
                    return mRatio;
                }
                throw new IllegalArgumentException("resource not stubbed: " + id);
            }
        }
    }
}

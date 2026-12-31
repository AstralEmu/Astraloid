/*
 * Test fixture for the dim ratio contract test (tests/branding/test.sh, tk-515538).
 * Minimal platform stub: only the members the patched DisplayDimModifier.java touches,
 * so the patched file compiles and runs on the JVM without the platform jars.
 * The full graph is covered separately by the tree javac classpath compile.
 */
package com.android.internal;

/** The dimen ids the compiled dim code reads; unique values inside the fixture. */
public final class R {
    public static final class dimen {
        public static final int config_screenBrightnessMinimumDimAmountFloat = 1;
        public static final int config_screenBrightnessDimRatioFloat = 2;
    }
}

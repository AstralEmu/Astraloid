/*
 * Test fixture for the dim ratio contract test (tests/branding/test.sh, tk-515538).
 * Minimal platform stub: only the members the patched DisplayDimModifier.java touches,
 * so the patched file compiles and runs on the JVM without the platform jars.
 * The full graph is covered separately by the tree javac classpath compile.
 */
package android.os;

/** Constants from frameworks/base/core/java/android/os/PowerManager.java:323,329,685. */
public class PowerManager {
    public static final float BRIGHTNESS_MAX = 1.0f;
    public static final float BRIGHTNESS_MIN = 0.0f;
    public static final int BRIGHTNESS_CONSTRAINT_TYPE_DIM = 3;

    public float getBrightnessConstraint(int displayId, int constraint) {
        throw new UnsupportedOperationException();
    }
}

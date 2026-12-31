/*
 * Test fixture for the dim ratio contract test (tests/branding/test.sh, tk-515538).
 * Minimal platform stub: only the members the patched DisplayDimModifier.java touches,
 * so the patched file compiles and runs on the JVM without the platform jars.
 * The full graph is covered separately by the tree javac classpath compile.
 */
package android.hardware.display;

/** POLICY_* and policy from DisplayManagerInternal.java:612-624 of the synced tree. */
public class DisplayManagerInternal {
    public static class DisplayPowerRequest {
        public static final int POLICY_OFF = 0;
        public static final int POLICY_DOZE = 1;
        public static final int POLICY_DIM = 2;
        public static final int POLICY_BRIGHT = 3;
        public int policy;
    }
}

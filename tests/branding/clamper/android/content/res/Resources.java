/*
 * Test fixture for the dim ratio contract test (tests/branding/test.sh, tk-515538).
 * Minimal platform stub: only the members the patched DisplayDimModifier.java touches,
 * so the patched file compiles and runs on the JVM without the platform jars.
 * The full graph is covered separately by the tree javac classpath compile.
 */
package android.content.res;

public class Resources {
    /** The float resource lookup (upstream signature Resources.getFloat). */
    public float getFloat(int id) {
        throw new UnsupportedOperationException();
    }
}

/*
 * Test fixture for the dim ratio contract test (tests/branding/test.sh, tk-515538).
 * Minimal platform stub: only the members the patched DisplayDimModifier.java touches,
 * so the patched file compiles and runs on the JVM without the platform jars.
 * The full graph is covered separately by the tree javac classpath compile.
 */
package android.content;

public class Context {
    /** The system service lookup (upstream signature in Context.java). */
    public <T> T getSystemService(Class<T> serviceClass) {
        throw new UnsupportedOperationException();
    }

    /** The resources of this context. */
    public android.content.res.Resources getResources() {
        throw new UnsupportedOperationException();
    }
}

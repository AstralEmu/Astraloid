/*
 * Test fixture for the dim ratio contract test (tests/branding/test.sh, tk-515538).
 * Minimal platform stub: only the members the patched DisplayDimModifier.java touches,
 * so the patched file compiles and runs on the JVM without the platform jars.
 * The full graph is covered separately by the tree javac classpath compile.
 */
package android.util;

import java.io.PrintWriter;
import java.io.Writer;

/** Constructor shapes of upstream IndentingPrintWriter.java:56,60. */
public class IndentingPrintWriter extends PrintWriter {
    public IndentingPrintWriter(Writer writer) {
        super(writer, true);
    }

    public IndentingPrintWriter(Writer writer, String singleIndent) {
        super(writer, true);
    }
}

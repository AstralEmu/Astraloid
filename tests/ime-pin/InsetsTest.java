// SPDX-License-Identifier: MPL-2.0
// Host test of ShellInsets (tk-fb2294): the region the pinned keyboard claims above its letters.
package com.android.inputmethod.latin.shell;

public final class InsetsTest {
    private static int failures;

    private static void check(final String what, final int expected, final int actual) {
        if (expected != actual) {
            System.err.println("FAIL: " + what + ": expected " + expected + ", got " + actual);
            failures++;
        }
    }

    public static void main(final String[] args) {
        // The console numbers of the report: the input view is 1024 px high, the letters are
        // 526 px, the strip is 72 px and the bar is 96 px.
        final int input = 1024;
        final int keys = 526;
        final int strip = 72;
        final int bar = 96;
        // Nominal: the bar is shown, its height joins the strip and the keys.
        check("bar shown", input - keys - strip - bar,
                ShellInsets.visibleTop(input, keys, strip, bar));
        // A normal text field: no bar, the value is the one of the stock keyboard.
        check("no bar", input - keys - strip, ShellInsets.visibleTop(input, keys, strip, 0));
        // A hidden strip (password field): only the bar and the keys count.
        check("no strip", input - keys - bar, ShellInsets.visibleTop(input, keys, 0, bar));
        // Edge: a bar not laid out yet has no height, a negative value is never used.
        check("unmeasured bar", input - keys - strip, ShellInsets.visibleTop(input, keys, strip, -5));
        // Edge: the claim never goes above the top of the input view.
        check("taller than the view", 0, ShellInsets.visibleTop(100, 80, 40, 40));
        if (failures != 0) {
            System.exit(1);
        }
    }
}

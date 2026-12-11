// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

public final class DreamRestoreTest {

    private static void expect(boolean want, boolean got, String step) {
        if (want != got) {
            throw new AssertionError(step + ": got " + got + ", want " + want);
        }
    }

    public static void main(String[] args) {
        DreamRestore dream = new DreamRestore();
        dream.started(false);
        expect(false, dream.stopped(), "closed panel stays closed");
        dream.started(true);
        expect(true, dream.stopped(), "open panel comes back");
        expect(false, dream.stopped(), "it comes back once");
        dream.started(true);
        dream.started(false);
        expect(true, dream.stopped(), "doze then screensaver keeps the first state");
        System.out.println("dream restore tests passed");
    }
}

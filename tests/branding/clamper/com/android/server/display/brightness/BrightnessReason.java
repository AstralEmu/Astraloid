/*
 * Test fixture for the dim ratio contract test (tests/branding/test.sh, tk-515538).
 * Stub of services BrightnessReason, limited to the members the dim contract compiles:
 * the MODIFIER_* constants (BrightnessReason.java:50-51 in the synced tree), the
 * @Modifier annotation (:74) and the addModifier/​setModifier accessors (:117, :235).
 * Extend it when the compiled sources touch further members.
 */
package com.android.server.display.brightness;

public final class BrightnessReason {
    public static final int MODIFIER_NONE = 0x0;
    public static final int MODIFIER_DIMMED = 0x1;

    /** Marks an int carrying a MODIFIER_* value. */
    public @interface Modifier {}

    private int modifiers;

    public void addModifier(int modifier) {
        modifiers |= modifier;
    }

    public int getModifier() {
        return modifiers;
    }

    public void setModifier(int modifier) {
        modifiers = modifier;
    }
}

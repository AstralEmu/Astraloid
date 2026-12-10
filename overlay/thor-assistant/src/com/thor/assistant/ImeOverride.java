// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

/**
 * Keeps the touch keyboard available while a layout sends keyboard keys: the
 * virtual keyboard is a hardware keyboard to Android, which then hides the touch
 * keyboard unless show_ime_with_hard_keyboard is on
 * (InputMethodService#onEvaluateInputViewShown). The user's value is persisted
 * before it is overridden, so it is restored even after this process died.
 * No Android import: the host tests run this class.
 */
final class ImeOverride {

    static final String FORCED = "1";

    interface Store {
        /** Current value of the setting, null when never set. */
        String read();
        void write(String value);
        /** Whether a user value is held; it must survive a process death. */
        boolean held();
        String heldValue();
        void hold(String value);
        void release();
    }

    private final Store store;

    ImeOverride(Store store) {
        this.store = store;
    }

    void update(boolean keyboardBound) {
        if (keyboardBound) {
            if (!store.held()) store.hold(store.read());
            store.write(FORCED);
        } else if (store.held()) {
            // A value changed meanwhile is the user's newer choice: keep it.
            if (FORCED.equals(store.read())) store.write(store.heldValue());
            store.release();
        }
    }
}

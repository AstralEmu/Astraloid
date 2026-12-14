// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

/**
 * Remembers whether the panel was on screen when dreaming began, so that waking
 * restores it only then. LineageOS dozes through a dream too: showing the panel
 * on every wake would open it unasked over the lock screen.
 */
final class DreamRestore {

    private boolean restore;

    /** A dream may start again (doze, then screensaver) before it stops. */
    void started(boolean visible) {
        restore |= visible;
    }

    /** @return whether the panel must be shown again */
    boolean stopped() {
        boolean show = restore;
        restore = false;
        return show;
    }
}

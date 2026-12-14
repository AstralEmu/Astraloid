// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.util.EnumMap;
import java.util.EnumSet;
import java.util.Map;
import java.util.Set;

/**
 * Press logic of the optional button mode: HOME drives the top panel, BACK the
 * bottom one; a short press is back on that panel, a long press is home on it.
 * No platform dependency: the caller injects the keys and owns the clock.
 */
final class ButtonMode {

    /** Boolean preference of the "thor" file; absent means stock Android keys. */
    static final String PREF = "button_mode";

    enum Panel { TOP, BOTTOM }

    enum Button {
        HOME(Panel.TOP),
        BACK(Panel.BOTTOM);

        final Panel panel;

        Button(Panel panel) {
            this.panel = panel;
        }
    }

    interface Sink {
        void back(Panel panel);
        void home(Panel panel);
    }

    interface Timer {
        void schedule(Runnable task, long delayMs);
        void cancel(Runnable task);
    }

    private final Sink sink;
    private final Timer timer;
    private final long longPressMs;
    /** Presses taken over at their down event, with their long press task. */
    private final Map<Button, Runnable> held = new EnumMap<>(Button.class);
    private final Set<Button> longFired = EnumSet.noneOf(Button.class);

    ButtonMode(Sink sink, Timer timer, long longPressMs) {
        this.sink = sink;
        this.timer = timer;
        this.longPressMs = longPressMs;
    }

    /**
     * Returns true when the event is consumed. The choice is made on the first
     * down event and holds until the up: toggling the mode during a press never
     * leaves an application with half of it.
     */
    boolean down(Button button, boolean enabled, int repeatCount) {
        if (repeatCount > 0) return held.containsKey(button);
        release(button);
        if (!enabled) return false;
        Runnable longPress = () -> {
            longFired.add(button);
            sink.home(button.panel);
        };
        held.put(button, longPress);
        timer.schedule(longPress, longPressMs);
        return true;
    }

    boolean up(Button button, boolean canceled) {
        if (!held.containsKey(button)) return false;
        boolean fired = longFired.contains(button);
        release(button);
        if (!fired && !canceled) sink.back(button.panel);
        return true;
    }

    /** Drops every press in progress without acting. */
    void reset() {
        for (Button button : Button.values()) release(button);
    }

    private void release(Button button) {
        Runnable longPress = held.remove(button);
        if (longPress != null) timer.cancel(longPress);
        longFired.remove(button);
    }
}

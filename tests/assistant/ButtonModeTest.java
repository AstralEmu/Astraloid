// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.util.ArrayList;
import java.util.List;

/** Host test of the button mode: which panel and which action each press gives. */
public final class ButtonModeTest {

    private static final long LONG_MS = 400;

    /** Records the actions and holds the pending long presses until fired. */
    private static final class Fake implements ButtonMode.Sink, ButtonMode.Timer {
        final List<String> done = new ArrayList<>();
        final List<Runnable> pending = new ArrayList<>();

        @Override
        public void back(ButtonMode.Panel panel) {
            done.add("back " + panel);
        }

        @Override
        public void home(ButtonMode.Panel panel) {
            done.add("home " + panel);
        }

        @Override
        public void schedule(Runnable task, long delayMs) {
            check(delayMs == LONG_MS, "long press delay is " + delayMs);
            pending.add(task);
        }

        @Override
        public void cancel(Runnable task) {
            pending.remove(task);
        }

        void hold() {
            List<Runnable> due = new ArrayList<>(pending);
            pending.clear();
            due.forEach(Runnable::run);
        }
    }

    public static void main(String[] args) {
        shortPress(ButtonMode.Button.HOME, "back TOP");
        shortPress(ButtonMode.Button.BACK, "back BOTTOM");
        longPress(ButtonMode.Button.HOME, "home TOP");
        longPress(ButtonMode.Button.BACK, "home BOTTOM");
        modeOffIsStock();
        toggledOffWhileHeld();
        toggledOnWhileHeld();
        canceledPress();
        bothHeld();
        reset();
        System.out.println("button mode tests passed");
    }

    private static void shortPress(ButtonMode.Button button, String want) {
        Fake fake = new Fake();
        ButtonMode mode = new ButtonMode(fake, fake, LONG_MS);
        check(mode.down(button, true, 0), "down not consumed");
        check(fake.done.isEmpty(), "acted on the down event");
        check(mode.up(button, false), "up not consumed");
        fake.hold();
        expect(fake, want);
    }

    private static void longPress(ButtonMode.Button button, String want) {
        Fake fake = new Fake();
        ButtonMode mode = new ButtonMode(fake, fake, LONG_MS);
        mode.down(button, true, 0);
        check(mode.down(button, true, 1), "repeat not consumed");
        check(fake.pending.size() == 1, "a repeat rescheduled the long press");
        fake.hold();
        expect(fake, want);
        check(mode.up(button, false), "up of a long press not consumed");
        expect(fake, want);
    }

    private static void modeOffIsStock() {
        Fake fake = new Fake();
        ButtonMode mode = new ButtonMode(fake, fake, LONG_MS);
        for (ButtonMode.Button button : ButtonMode.Button.values()) {
            check(!mode.down(button, false, 0), "consumed with the mode off");
            check(!mode.down(button, false, 1), "repeat consumed with the mode off");
            check(!mode.up(button, false), "up consumed with the mode off");
        }
        check(fake.pending.isEmpty() && fake.done.isEmpty(), "acted with the mode off");
    }

    private static void toggledOffWhileHeld() {
        Fake fake = new Fake();
        ButtonMode mode = new ButtonMode(fake, fake, LONG_MS);
        mode.down(ButtonMode.Button.HOME, true, 0);
        check(mode.down(ButtonMode.Button.HOME, false, 1), "repeat of a consumed press leaked");
        check(mode.up(ButtonMode.Button.HOME, false), "up of a consumed press leaked");
        expect(fake, "back TOP");
    }

    private static void toggledOnWhileHeld() {
        Fake fake = new Fake();
        ButtonMode mode = new ButtonMode(fake, fake, LONG_MS);
        mode.down(ButtonMode.Button.BACK, false, 0);
        check(!mode.down(ButtonMode.Button.BACK, true, 1), "repeat of a stock press consumed");
        check(!mode.up(ButtonMode.Button.BACK, false), "up of a stock press consumed");
        check(fake.done.isEmpty(), "acted on a stock press");
    }

    private static void canceledPress() {
        Fake fake = new Fake();
        ButtonMode mode = new ButtonMode(fake, fake, LONG_MS);
        mode.down(ButtonMode.Button.BACK, true, 0);
        check(mode.up(ButtonMode.Button.BACK, true), "canceled up not consumed");
        fake.hold();
        check(fake.done.isEmpty(), "a canceled press acted");
    }

    private static void bothHeld() {
        Fake fake = new Fake();
        ButtonMode mode = new ButtonMode(fake, fake, LONG_MS);
        mode.down(ButtonMode.Button.HOME, true, 0);
        mode.down(ButtonMode.Button.BACK, true, 0);
        mode.up(ButtonMode.Button.HOME, false);
        fake.hold();
        mode.up(ButtonMode.Button.BACK, false);
        check(fake.done.equals(List.of("back TOP", "home BOTTOM")), "got " + fake.done);
    }

    private static void reset() {
        Fake fake = new Fake();
        ButtonMode mode = new ButtonMode(fake, fake, LONG_MS);
        mode.down(ButtonMode.Button.HOME, true, 0);
        mode.reset();
        check(fake.pending.isEmpty(), "reset kept a long press");
        check(!mode.up(ButtonMode.Button.HOME, false), "reset kept a press");
    }

    private static void expect(Fake fake, String want) {
        check(fake.done.equals(List.of(want)), "expected " + want + ", got " + fake.done);
    }

    private static void check(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
    }
}

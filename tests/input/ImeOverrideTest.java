// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.util.Objects;

public final class ImeOverrideTest {

    /** The setting and the held value both outlive the ImeOverride instance. */
    private static final class FakeStore implements ImeOverride.Store {
        String setting, value;
        boolean held;
        public String read() { return setting; }
        public void write(String v) { setting = v; }
        public boolean held() { return held; }
        public String heldValue() { return value; }
        public void hold(String v) { held = true; value = v; }
        public void release() { held = false; value = null; }
    }

    private static void expect(String want, FakeStore store, String step) {
        if (!Objects.equals(want, store.setting)) {
            throw new AssertionError(step + ": setting is " + store.setting + ", want " + want);
        }
    }

    public static void main(String[] args) {
        for (String user : new String[] {null, "0", "1"}) {
            FakeStore store = new FakeStore();
            store.setting = user;
            ImeOverride ime = new ImeOverride(store);
            ime.update(false);
            expect(user, store, "no key bound");
            ime.update(true);
            ime.update(true);
            expect("1", store, "key bound");
            ime.update(false);
            expect(user, store, "restored");
            ime.update(true);
            new ImeOverride(store).update(false);
            expect(user, store, "restored after process death");
        }
        FakeStore store = new FakeStore();
        ImeOverride ime = new ImeOverride(store);
        ime.update(true);
        store.setting = "0";
        ime.update(false);
        expect("0", store, "newer user choice kept");
        System.out.println("ime override: ok");
    }
}

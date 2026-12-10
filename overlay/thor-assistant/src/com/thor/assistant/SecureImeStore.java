// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import android.content.ContentResolver;
import android.content.Context;
import android.content.SharedPreferences;
import android.provider.Settings;

/** The show_ime_with_hard_keyboard setting and the held user value. */
final class SecureImeStore implements ImeOverride.Store {

    private static final String HELD = "held";
    private static final String VALUE = "value";

    private final ContentResolver resolver;
    private final SharedPreferences prefs;

    SecureImeStore(Context context) {
        resolver = context.getContentResolver();
        prefs = context.getSharedPreferences("ime_override", Context.MODE_PRIVATE);
    }

    @Override public String read() {
        return Settings.Secure.getString(resolver, Settings.Secure.SHOW_IME_WITH_HARD_KEYBOARD);
    }

    @Override public void write(String value) {
        Settings.Secure.putString(resolver, Settings.Secure.SHOW_IME_WITH_HARD_KEYBOARD, value);
    }

    @Override public boolean held() {
        return prefs.getBoolean(HELD, false);
    }

    @Override public String heldValue() {
        return prefs.getString(VALUE, null);
    }

    // commit(), not apply(): the value must be on disk before the override.
    @Override public void hold(String value) {
        prefs.edit().putBoolean(HELD, true).putString(VALUE, value).commit();
    }

    @Override public void release() {
        prefs.edit().clear().commit();
    }
}

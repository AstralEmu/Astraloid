// SPDX-License-Identifier: MPL-2.0
package android.content;

import java.util.Set;

public interface SharedPreferences {
    Set<String> getStringSet(String key, Set<String> fallback);
    boolean getBoolean(String key, boolean fallback);
    Editor edit();

    interface Editor {
        Editor putStringSet(String key, Set<String> value);
        Editor putBoolean(String key, boolean value);
        void apply();
    }
}

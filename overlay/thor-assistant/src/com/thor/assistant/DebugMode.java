package com.thor.assistant;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.os.SystemProperties;

/**
 * The development hooks of the assistant: the WebView DevTools socket
 * (ThorTopOverlay) and the ADB debug receiver (ThorAssistantService). Both
 * reach the bridge, which carries WRITE_SECURE_SETTINGS, REBOOT and the
 * hardware sysfs nodes, so a release build must not expose them.
 *
 * A hook is on in a debuggable app: the build system sets android:debuggable
 * for the eng and userdebug variants. An image that needs them without a
 * debuggable app sets ro.thor.assistant.debug=1 at boot instead.
 */
final class DebugMode {

    /** Build property: 1 turns the development hooks on. */
    static final String PROPERTY = "ro.thor.assistant.debug";

    private DebugMode() {}

    static boolean enabled(Context context) {
        if (context == null) return false;
        if ((context.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            return true;
        }
        return SystemProperties.getBoolean(PROPERTY, false);
    }
}

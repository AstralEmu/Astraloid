package com.thor.assistant;

import android.content.Context;
import android.graphics.Point;
import android.hardware.display.DisplayManager;
import android.view.Display;

/**
 * Locates the two panels of the device through DisplayManager.
 *
 * The display ids are not stable across ROMs: the stock firmware exposes the
 * bottom panel as id 4, LineageOS as id 1. The top panel is always the system
 * default display, and the bottom panel is the remaining physical display.
 * Nothing here depends on an id or on a panel resolution.
 */
final class ThorDisplays {

    private ThorDisplays() {}

    /** Top panel: the system's default display. */
    static Display primary(Context context) {
        DisplayManager dm = manager(context);
        return dm == null ? null : dm.getDisplay(Display.DEFAULT_DISPLAY);
    }

    /**
     * Bottom panel: the lowest-id valid built-in display that is not the
     * primary one, falling back to any other physical display. Virtual
     * displays (screen recording, cast) and overlay displays are not panels
     * and are ignored.
     */
    static Display secondary(Context context) {
        DisplayManager dm = manager(context);
        if (dm == null) return null;
        Display internal = null;
        Display physical = null;
        for (Display d : dm.getDisplays()) {
            if (!isSecondaryPanel(d)) continue;
            if (physical == null || d.getDisplayId() < physical.getDisplayId()) physical = d;
            if (d.getType() == Display.TYPE_INTERNAL
                    && (internal == null || d.getDisplayId() < internal.getDisplayId())) {
                internal = d;
            }
        }
        return internal != null ? internal : physical;
    }

    private static boolean isSecondaryPanel(Display d) {
        if (d == null || !d.isValid()) return false;
        if (d.getDisplayId() == Display.DEFAULT_DISPLAY) return false;
        int type = d.getType();
        return type != Display.TYPE_VIRTUAL && type != Display.TYPE_OVERLAY;
    }

    /** Panel size in pixels, or null when the display cannot be measured. */
    @SuppressWarnings("deprecation")
    static Point size(Display display) {
        if (display == null) return null;
        Point size = new Point();
        display.getRealSize(size);
        if (size.x > 0 && size.y > 0) return size;
        Display.Mode mode = display.getMode();
        if (mode != null && mode.getPhysicalWidth() > 0 && mode.getPhysicalHeight() > 0) {
            return new Point(mode.getPhysicalWidth(), mode.getPhysicalHeight());
        }
        return null;
    }

    private static DisplayManager manager(Context context) {
        return (DisplayManager) context.getSystemService(Context.DISPLAY_SERVICE);
    }
}

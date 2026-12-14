package com.thor.assistant;

/**
 * Value translations of the panel controls, free of platform classes so the host
 * tests run them. The integers are the ones of the Magisk module UI
 * (thor-module ThorJsBridge).
 */
public final class ControlValues {

    public static final int DISPLAY_DUAL = 0;
    public static final int DISPLAY_TOP = 1;
    public static final int DISPLAY_BOTTOM = 2;

    public static final int FOCUS_AUTO = 0;
    public static final int FOCUS_TOP = 1;
    public static final int FOCUS_BOTTOM = 2;

    public static final int TRIGGER_ARROW = 0;
    public static final int TRIGGER_NORMAL = 2;

    public static final int THEME_SYSTEM = 0;
    public static final int THEME_DARK = 1;
    public static final int THEME_LIGHT = 2;

    /** Values of UiModeManager.MODE_NIGHT_AUTO, _NO and _YES. */
    public static final int NIGHT_AUTO = 0;
    public static final int NIGHT_NO = 1;
    public static final int NIGHT_YES = 2;

    /** The module UI expresses volumes on 0-15. */
    public static final int VOLUME_STEPS = 15;

    /** Level at which the module watchdog powers the device off. */
    public static final int BATTERY_SHUTDOWN_PCT = 3;

    private ControlValues() {}

    public static boolean blanksTop(int mode) {
        return mode == DISPLAY_BOTTOM;
    }

    public static boolean blanksBottom(int mode) {
        return mode == DISPLAY_TOP;
    }

    /** Value of the moorechip joystick "triggers" attribute. */
    public static String triggerNode(int mode) {
        return mode == TRIGGER_ARROW ? "digital" : "both";
    }

    public static int triggerFromNode(String value) {
        return value != null && "digital".equals(value.trim()) ? TRIGGER_ARROW : TRIGGER_NORMAL;
    }

    public static int nightMode(int theme) {
        if (theme == THEME_DARK) return NIGHT_YES;
        return theme == THEME_LIGHT ? NIGHT_NO : NIGHT_AUTO;
    }

    public static int themeFromNight(int night) {
        if (night == NIGHT_YES) return THEME_DARK;
        return night == NIGHT_NO ? THEME_LIGHT : THEME_SYSTEM;
    }

    public static int clampVolume(int level) {
        return Math.max(0, Math.min(VOLUME_STEPS, level));
    }

    public static float volumeGain(int level) {
        return clampVolume(level) / (float) VOLUME_STEPS;
    }

    public static boolean mustShutDown(int level, int scale) {
        return level >= 0 && scale > 0 && level * 100 / scale <= BATTERY_SHUTDOWN_PCT;
    }
}

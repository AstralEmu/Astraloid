package com.thor.assistant;

public class MappingEntry {
    public int type;
    public int code;
    public char mode;   // 'h' hold, 'p' positive, 'n' negative, 'a' analog, 'b' button-remap,
                        // 'k' keyboard key, 'c' mouse button, 'm' mouse axis, 'd' digital direction
    public long x0, y0, x1, y1;
    public long cmin, cmax, dead;

    public MappingEntry() {}

    public MappingEntry(int type, int code, char mode, long x0, long y0) {
        this.type = type; this.code = code; this.mode = mode;
        this.x0 = x0; this.y0 = y0; this.x1 = x0; this.y1 = y0;
    }

    public MappingEntry(int type, int code, long cmin, long cmax, long dead,
                        long x0, long y0, long x1, long y1) {
        this.type = type; this.code = code; this.mode = 'a';
        this.cmin = cmin; this.cmax = cmax; this.dead = dead;
        this.x0 = x0; this.y0 = y0; this.x1 = x1; this.y1 = y1;
    }

    /** Serialise to the thor-input stdin protocol line. */
    public String toProtocolLine() {
        if (mode == 'a') {
            return "e " + type + " " + code + " a "
                + cmin + " " + cmax + " " + dead + " "
                + x0 + " " + y0 + " " + x1 + " " + y1;
        }
        if (mode == 'b') {
            // x0 holds the destination button code, y0 the source's axis half
            // (-1 negative, +1 positive, 0 = digital button). Without y0 two
            // remaps on one HAT axis collapse into "fire on any non-zero".
            return "e " + type + " " + code + " b " + x0 + " " + y0;
        }
        if (mode == 'm') {
            // x0 holds the REL_* axis code, y0 the sensitivity divisor
            return "e " + type + " " + code + " m " + x0 + " " + y0 + " " + dead;
        }
        if (mode == 'd') {
            // x0 holds the REL_* axis code, y0 the fixed step per tick
            return "e " + type + " " + code + " d " + x0 + " " + y0;
        }
        if (mode == 's') {
            // stick circle: x1 = radius (logical px), y1 = paired Y-axis code
            return "e " + type + " " + code + " s "
                + cmin + " " + cmax + " " + dead + " "
                + x0 + " " + y0 + " " + x1 + " " + y1;
        }
        // 'h', 'p', 'n', 'k' and 'c' are all a single destination value in x0
        return "e " + type + " " + code + " " + mode + " " + x0 + " " + y0;
    }

    /** Parse a JSON object fragment.  Minimal hand-rolled parser — no Gson dependency. */
    public static MappingEntry fromJson(String obj) {
        MappingEntry e = new MappingEntry();
        e.type  = (int) jsonLong(obj, "type",  1);
        e.code  = (int) jsonLong(obj, "code",  0);
        String m = jsonStr(obj, "mode");
        e.mode  = (m != null && m.length() > 0) ? m.charAt(0) : 'h';
        e.x0    = jsonLong(obj, "x0", 0);
        e.y0    = jsonLong(obj, "y0", 0);
        e.x1    = jsonLong(obj, "x1", e.x0);
        e.y1    = jsonLong(obj, "y1", e.y0);
        e.cmin  = jsonLong(obj, "cmin", 0);
        e.cmax  = jsonLong(obj, "cmax", 65535);
        e.dead  = jsonLong(obj, "dead", 0);
        if (e.mode == 's') {
            // Sentinel codes: -1 = LS circle (ABS_X/ABS_Y), -2 = RS circle (ABS_RX/ABS_RY)
            long ycodeDefault = (e.code == -1) ? 1L : 4L;
            e.code  = (e.code == -1) ? 0 : 3;   // X-axis code
            e.x1    = jsonLong(obj, "r", 100);   // radius in logical px
            e.y1    = jsonLong(obj, "ycode", ycodeDefault);
            e.cmin  = jsonLong(obj, "cmin", -32767);
            e.cmax  = jsonLong(obj, "cmax",  32767);
            e.dead  = jsonLong(obj, "dead",  4000);
        }
        return e;
    }

    public String toJson() {
        if (mode == 'a') {
            return "{\"type\":" + type + ",\"code\":" + code + ",\"mode\":\"a\""
                + ",\"cmin\":" + cmin + ",\"cmax\":" + cmax + ",\"dead\":" + dead
                + ",\"x0\":" + x0 + ",\"y0\":" + y0 + ",\"x1\":" + x1 + ",\"y1\":" + y1 + "}";
        }
        if (mode == 'm') {
            return "{\"type\":" + type + ",\"code\":" + code + ",\"mode\":\"m\""
                + ",\"x0\":" + x0 + ",\"y0\":" + y0 + ",\"dead\":" + dead + "}";
        }
        if (mode == 'd') {
            return "{\"type\":" + type + ",\"code\":" + code + ",\"mode\":\"d\""
                + ",\"x0\":" + x0 + ",\"y0\":" + y0 + "}";
        }
        return "{\"type\":" + type + ",\"code\":" + code + ",\"mode\":\"" + mode + "\""
            + ",\"x0\":" + x0 + ",\"y0\":" + y0 + "}";
    }

    private static long jsonLong(String s, String key, long def) {
        String tag = "\"" + key + "\":";
        int i = s.indexOf(tag);
        if (i < 0) return def;
        i += tag.length();
        while (i < s.length() && s.charAt(i) == ' ') i++;
        int start = i;
        if (i < s.length() && s.charAt(i) == '-') i++;
        while (i < s.length() && s.charAt(i) >= '0' && s.charAt(i) <= '9') i++;
        if (i == start) return def;
        try { return Long.parseLong(s.substring(start, i)); } catch (Exception ex) { return def; }
    }

    private static String jsonStr(String s, String key) {
        String tag = "\"" + key + "\":\"";
        int i = s.indexOf(tag);
        if (i < 0) return null;
        i += tag.length();
        int end = s.indexOf('"', i);
        if (end < 0) return null;
        return s.substring(i, end);
    }
}

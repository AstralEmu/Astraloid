package com.thor.assistant;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * Applies a per-package layout on top of the global controller style.
 *
 * <p>Both lists are independent mappings and the engine fires every entry whose
 * source matches an event, so two entries on one source would both run. The
 * per-package entry wins for the source it drives and the conflicting style
 * entry is dropped. A source is the (type, code) pair plus the direction half
 * for an axis; a stick circle claims both of its axes. A whole-source claim
 * hides every direction of that source.
 */
public final class LayoutMerge {
    private LayoutMerge() {}

    public static List<MappingEntry> merge(List<MappingEntry> perApp,
                                           List<MappingEntry> style) {
        List<MappingEntry> out = new ArrayList<>();
        Set<String> whole = new HashSet<>();
        Set<String> halves = new HashSet<>();
        if (perApp != null) {
            for (MappingEntry e : perApp) {
                out.add(e);
                claim(whole, halves, e);
            }
        }
        if (style != null) {
            for (MappingEntry e : style) {
                if (!overrides(whole, halves, e)) out.add(e);
            }
        }
        return out;
    }

    private static void claim(Set<String> whole, Set<String> halves, MappingEntry e) {
        int dir = direction(e);
        if (dir == 0) {
            whole.add(e.type + ":" + e.code);
            if (e.mode == 's') whole.add(e.type + ":" + e.y1);
        } else {
            halves.add(e.type + ":" + e.code + ":" + dir);
        }
    }

    private static boolean overrides(Set<String> whole, Set<String> halves, MappingEntry e) {
        String base = e.type + ":" + e.code;
        if (whole.contains(base)) return true;
        int dir = direction(e);
        if (dir != 0) return halves.contains(base + ":" + dir);
        return halves.contains(base + ":1") || halves.contains(base + ":-1");
    }

    /** Axis half an entry drives: +1 positive, -1 negative, 0 the whole control. */
    static int direction(MappingEntry e) {
        if (e.mode == 'p') return 1;
        if (e.mode == 'n') return -1;
        if (e.type == 3 && (e.mode == 'b' || e.mode == 'k' || e.mode == 'c' || e.mode == 'd')) {
            if (e.y0 > 0) return 1;
            if (e.y0 < 0) return -1;
        }
        return 0;
    }
}

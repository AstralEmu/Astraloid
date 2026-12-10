package com.thor.assistant;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/** Host test of LayoutMerge: the per-game profile is applied over the style. */
public final class LayoutMergeTest {
    private static int checks;
    private static int failures;

    private LayoutMergeTest() {}

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) {
            failures++;
            System.out.println("FAIL: " + what);
        }
    }

    private static MappingEntry button(int code, char mode, long x0, long y0) {
        return new MappingEntry(1, code, mode, x0, y0);
    }

    private static MappingEntry axis(int code, char mode, long x0, long y0) {
        return new MappingEntry(3, code, mode, x0, y0);
    }

    public static void main(String[] args) {
        // A per-game entry replaces the style entry for the same button.
        List<MappingEntry> perApp = new ArrayList<>(Arrays.asList(button(304, 'h', 100, 200)));
        List<MappingEntry> style = new ArrayList<>(Arrays.asList(
                button(304, 'b', 305, 0), button(305, 'b', 304, 0)));
        List<MappingEntry> merged = LayoutMerge.merge(perApp, style);
        check(merged.size() == 2, "one style entry survives");
        check(merged.get(0) == perApp.get(0), "the per-game entry keeps its place");
        check(merged.get(1).code == 305, "the unrelated style entry survives");

        // Direction-aware: only the claimed half of an axis is replaced.
        perApp = new ArrayList<>(Arrays.asList(axis(0, 'p', 100, 200)));
        style = new ArrayList<>(Arrays.asList(axis(0, 'd', 0, 15), axis(0, 'd', 0, -15)));
        merged = LayoutMerge.merge(perApp, style);
        check(merged.size() == 2, "the opposite axis half survives");
        check(merged.get(1).y0 == -15, "the negative style entry is kept");

        // A whole-axis profile entry hides both directions of the style.
        perApp = new ArrayList<>(Arrays.asList(axis(0, 'm', 0, 10)));
        merged = LayoutMerge.merge(perApp, style);
        check(merged.size() == 1, "a whole-axis claim hides both halves");

        // A stick circle claims both of its axes, not the other stick.
        MappingEntry circle = MappingEntry.fromJson(
                "{\"type\":3,\"code\":-1,\"mode\":\"s\",\"x0\":500,\"y0\":500,"
                        + "\"r\":100,\"ycode\":1}");
        perApp = new ArrayList<>(Arrays.asList(circle));
        style = new ArrayList<>(Arrays.asList(
                axis(0, 'd', 0, 15), axis(1, 'd', 1, 15), axis(3, 'd', 3, 15)));
        merged = LayoutMerge.merge(perApp, style);
        check(merged.size() == 2, "the circle claims ABS_X and ABS_Y, not ABS_RX");

        // Empty inputs.
        check(LayoutMerge.merge(null, null).isEmpty(), "null/null is empty");
        check(LayoutMerge.merge(new ArrayList<MappingEntry>(), style).size() == 3,
                "an empty profile keeps the style");
        check(LayoutMerge.merge(perApp, null).size() == 1, "a null style keeps the profile");

        System.out.println(checks + " checks, " + failures + " failure(s)");
        if (failures != 0) System.exit(1);
    }
}

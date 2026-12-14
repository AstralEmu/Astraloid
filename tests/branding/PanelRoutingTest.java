// SPDX-License-Identifier: MPL-2.0
import com.android.quickstep.util.PanelRouting;
import java.util.function.IntPredicate;

/** Host test of the panel rules of the recents launcher patch. Display ids are arbitrary. */
public final class PanelRoutingTest {
    private static final int MAIN = 0;
    private static final int LOWER = 7;
    private static final int HDMI = 9;

    public static void main(String[] args) {
        IntPredicate builtIn = id -> id == MAIN || id == LOWER;
        int[] all = {MAIN, HDMI, LOWER};

        check(PanelRouting.isListedOn(MAIN, LOWER, MAIN, builtIn), "top lists the lower panel");
        check(PanelRouting.isListedOn(MAIN, MAIN, MAIN, builtIn), "top lists itself");
        check(PanelRouting.isListedOn(MAIN, -1, MAIN, builtIn), "an unset display is the top");
        check(!PanelRouting.isListedOn(MAIN, HDMI, MAIN, builtIn), "external stays apart");
        check(PanelRouting.isListedOn(HDMI, HDMI, MAIN, builtIn), "external lists itself");
        check(!PanelRouting.isListedOn(HDMI, LOWER, MAIN, builtIn), "external lists only itself");

        check(PanelRouting.recentsDisplay(LOWER, MAIN, builtIn) == MAIN, "no recents below");
        check(PanelRouting.recentsDisplay(MAIN, MAIN, builtIn) == MAIN, "top stays");
        check(PanelRouting.recentsDisplay(HDMI, MAIN, builtIn) == HDMI, "external stays");

        check(PanelRouting.moveTarget(MAIN, MAIN, all, builtIn) == LOWER, "top to bottom");
        check(PanelRouting.moveTarget(-1, MAIN, all, builtIn) == LOWER, "unset to bottom");
        check(PanelRouting.moveTarget(LOWER, MAIN, all, builtIn) == MAIN, "bottom to top");
        check(PanelRouting.moveTarget(HDMI, MAIN, all, builtIn) == PanelRouting.NONE,
                "no move from an external display");
        check(PanelRouting.moveTarget(MAIN, MAIN, new int[] {MAIN, HDMI}, builtIn)
                == PanelRouting.NONE, "single panel: no action");
    }

    private static void check(boolean ok, String what) {
        if (!ok) {
            throw new AssertionError(what);
        }
    }
}

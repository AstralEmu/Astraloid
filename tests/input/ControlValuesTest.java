package com.thor.assistant;

/** Host test of the panel control value translations. */
public final class ControlValuesTest {
    private static int checks;
    private static int failures;

    private ControlValuesTest() {}

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) {
            failures++;
            System.err.println("FAIL: " + what);
        }
    }

    public static void main(String[] args) {
        check(!ControlValues.blanksTop(0) && !ControlValues.blanksBottom(0), "dual");
        check(!ControlValues.blanksTop(1) && ControlValues.blanksBottom(1), "top only");
        check(ControlValues.blanksTop(2) && !ControlValues.blanksBottom(2), "bottom only");
        check("digital".equals(ControlValues.triggerNode(0)), "arrow trigger");
        check("both".equals(ControlValues.triggerNode(2)), "normal trigger");
        check(ControlValues.triggerFromNode("digital\n") == 0, "digital node");
        check(ControlValues.triggerFromNode("both\n") == 2, "both node");
        check(ControlValues.triggerFromNode(null) == 2, "unreadable node");
        for (int theme = 0; theme <= 2; theme++) {
            check(ControlValues.themeFromNight(ControlValues.nightMode(theme)) == theme,
                "theme " + theme);
        }
        check(ControlValues.volumeGain(15) == 1.0f, "full volume");
        check(ControlValues.volumeGain(0) == 0.0f, "muted");
        check(ControlValues.volumeGain(99) == 1.0f && ControlValues.volumeGain(-1) == 0.0f,
            "volume clamp");
        check(ControlValues.mustShutDown(3, 100), "3 percent");
        check(!ControlValues.mustShutDown(4, 100), "4 percent");
        check(!ControlValues.mustShutDown(-1, 100), "unknown level");
        System.out.println(checks + " checks, " + failures + " failures");
        if (failures != 0) System.exit(1);
    }
}

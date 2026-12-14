// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.util.List;

/** Inline hunk diff (tk-98547f): default keeps the current side, every hunk is chosen. */
public class PackDiffTest {
    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
    }

    private static String merged(List<PackDiff.Segment> seg, Boolean[] take) {
        boolean[] sides = new boolean[take.length];
        for (int i = 0; i < take.length; i++) sides[i] = take[i];
        return PackDiff.merge(seg, sides);
    }

    public static void main(String[] args) {
        String base = "a\nb\nc\n";
        String pack = "a\nB\nc\n";

        List<PackDiff.Segment> s = PackDiff.diff(PackDiff.lines(base), PackDiff.lines(pack));
        check(s.size() == 3, "same, change, same");
        check(!s.get(0).change && s.get(0).base.equals(List.of("a\n")), "unchanged head");
        check(s.get(1).change && s.get(1).index == 0, "one change");
        check(s.get(1).base.equals(List.of("b\n")), "old line kept");
        check(s.get(1).pack.equals(List.of("B\n")), "new line offered");
        check(merged(s, new Boolean[]{false}).equals(base), "default deny keeps the file");
        check(merged(s, new Boolean[]{true}).equals(pack), "accepting the hunk takes the pack");

        // Insertion: the red block is empty, the green block is the added lines.
        s = PackDiff.diff(PackDiff.lines("a\nc\n"), PackDiff.lines("a\nb\nc\n"));
        check(s.get(1).change && s.get(1).base.isEmpty(), "insertion has no old line");
        check(s.get(1).pack.equals(List.of("b\n")), "inserted line");
        check(merged(s, new Boolean[]{false}).equals("a\nc\n"), "denied insertion");
        check(merged(s, new Boolean[]{true}).equals("a\nb\nc\n"), "accepted insertion");

        // Deletion.
        s = PackDiff.diff(PackDiff.lines("a\nb\nc\n"), PackDiff.lines("a\nc\n"));
        check(s.get(1).change && s.get(1).pack.isEmpty(), "deletion has no new line");
        check(merged(s, new Boolean[]{true}).equals("a\nc\n"), "accepted deletion");

        // Two hunks are chosen independently.
        s = PackDiff.diff(PackDiff.lines("1\n2\n3\n4\n5\n"), PackDiff.lines("1\nX\n3\nY\n5\n"));
        check(s.get(1).index == 0 && s.get(3).index == 1, "two hunks numbered");
        check(merged(s, new Boolean[]{false, true}).equals("1\n2\n3\nY\n5\n"), "mixed choice");

        // No trailing newline is a difference of its own.
        s = PackDiff.diff(PackDiff.lines("a"), PackDiff.lines("a\n"));
        check(s.get(s.size() - 1).change, "trailing newline change");
        check(merged(s, new Boolean[]{false}).equals("a"), "keep without newline");

        // Empty target: the whole pack file is one green block.
        s = PackDiff.diff(PackDiff.lines(""), PackDiff.lines("x\ny\n"));
        check(s.size() == 1 && s.get(0).change && s.get(0).base.isEmpty(), "new file");
        check(s.get(0).pack.size() == 2, "both lines");
        check(merged(s, new Boolean[]{false}).isEmpty(), "default deny writes nothing");

        // An unchanged file has no hunk.
        s = PackDiff.diff(PackDiff.lines(base), PackDiff.lines(base));
        check(s.size() == 1 && !s.get(0).change, "identical");
        check(PackDiff.merge(s, new boolean[0]).equals(base), "identical merge");

        // Binary content is never patched.
        check(!PackDiff.isText(new byte[]{'a', 0, 'b'}), "NUL is binary");
        check(PackDiff.isText("a\n".getBytes(java.nio.charset.StandardCharsets.UTF_8)), "text");
        check(!PackDiff.isText(new byte[]{(byte) 0xff, (byte) 0xfe}), "invalid UTF-8");
        System.out.println("pack diff: ok");
    }
}

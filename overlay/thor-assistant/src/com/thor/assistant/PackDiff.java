// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * Line diff of one config file (tk-98547f). The result is a list of segments:
 * unchanged runs and change hunks, each hunk holding the lines the pack would
 * remove (red) and the lines it would add (green). The merge keeps the current
 * side of every hunk unless that hunk was accepted, so the default is deny.
 */
final class PackDiff {

    /** Above this many cells the file is shown as one hunk instead of a diff. */
    private static final long MAX_CELLS = 1_000_000L;

    static final class Segment {
        /** False for an unchanged run, true for a change hunk. */
        final boolean change;
        /** Hunk number, -1 for an unchanged run. */
        final int index;
        final List<String> base;
        final List<String> pack;

        Segment(boolean change, int index, List<String> base, List<String> pack) {
            this.change = change;
            this.index = index;
            this.base = base;
            this.pack = pack;
        }
    }

    private PackDiff() { }

    /** True when the bytes are UTF-8 text with no NUL: only such files are patched. */
    static boolean isText(byte[] data) {
        for (byte b : data) {
            if (b == 0) return false;
        }
        try {
            StandardCharsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(data));
            return true;
        } catch (CharacterCodingException e) {
            return false;
        }
    }

    static String text(byte[] data) {
        return new String(data, StandardCharsets.UTF_8);
    }

    /** Splits into lines that keep their terminator, so a merge rebuilds the file byte for byte. */
    static List<String> lines(String text) {
        List<String> out = new ArrayList<>();
        int start = 0;
        for (int i = 0; i < text.length(); i++) {
            if (text.charAt(i) == '\n') {
                out.add(text.substring(start, i + 1));
                start = i + 1;
            }
        }
        if (start < text.length()) out.add(text.substring(start));
        return out;
    }

    static List<Segment> diff(List<String> base, List<String> pack) {
        if (base.equals(pack)) {
            List<Segment> same = new ArrayList<>();
            same.add(new Segment(false, -1, base, base));
            return same;
        }
        int n = base.size();
        int m = pack.size();
        if ((long) n * m > MAX_CELLS) {
            List<Segment> whole = new ArrayList<>();
            whole.add(new Segment(true, 0, base, pack));
            return whole;
        }
        int[][] lcs = new int[n + 1][m + 1];
        for (int i = n - 1; i >= 0; i--) {
            for (int j = m - 1; j >= 0; j--) {
                lcs[i][j] = base.get(i).equals(pack.get(j))
                    ? lcs[i + 1][j + 1] + 1
                    : Math.max(lcs[i + 1][j], lcs[i][j + 1]);
            }
        }
        List<Segment> out = new ArrayList<>();
        List<String> same = new ArrayList<>();
        List<String> old = new ArrayList<>();
        List<String> added = new ArrayList<>();
        int hunk = 0;
        int i = 0;
        int j = 0;
        while (i < n || j < m) {
            boolean equal = i < n && j < m && base.get(i).equals(pack.get(j));
            if (equal) {
                if (!old.isEmpty() || !added.isEmpty()) {
                    out.add(new Segment(true, hunk++, old, added));
                    old = new ArrayList<>();
                    added = new ArrayList<>();
                }
                same.add(base.get(i));
                i++;
                j++;
                continue;
            }
            if (!same.isEmpty()) {
                out.add(new Segment(false, -1, same, same));
                same = new ArrayList<>();
            }
            if (j >= m || (i < n && lcs[i + 1][j] >= lcs[i][j + 1])) {
                old.add(base.get(i));
                i++;
            } else {
                added.add(pack.get(j));
                j++;
            }
        }
        if (!old.isEmpty() || !added.isEmpty()) out.add(new Segment(true, hunk, old, added));
        if (!same.isEmpty()) out.add(new Segment(false, -1, same, same));
        return out;
    }

    /** Rebuilds the file: the current lines, with each accepted hunk replaced by the pack's. */
    static String merge(List<Segment> segments, boolean[] takePack) {
        StringBuilder out = new StringBuilder();
        for (Segment segment : segments) {
            List<String> lines = segment.change && takePack[segment.index] ? segment.pack : segment.base;
            for (String line : lines) out.append(line);
        }
        return out.toString();
    }
}

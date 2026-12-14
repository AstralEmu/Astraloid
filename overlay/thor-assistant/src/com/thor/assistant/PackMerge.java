// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Three-way merge of one config file (tk-98547f). base is the content the
 * previous pack applied, ours is what sits on disk, theirs is the new pack.
 *
 * A line ours changed or removed is a USER line and is never touched: the
 * change block of ours is emitted whole and every pack change overlapping it is
 * dropped. Every other line takes the new pack, added and removed lines
 * included. Pack changes are therefore applied per block, and a block of the
 * pack that overlaps a user line is left for a later pack: the merge never asks
 * a question and never rewrites what the user typed.
 *
 * Where only insertions happened (base holds no line there), the user's lines
 * come first and the pack's additions follow, since neither side removed a base
 * line and both must survive.
 *
 * The counts returned feed the read-only report of the screen: kept = our lines
 * preserved, updated = base lines the pack replaced or removed, added = pack
 * lines added where base held none.
 */
final class PackMerge {

    /** Above this many cells the file is one block instead of an aligned merge. */
    private static final long MAX_CELLS = 1_000_000L;

    static final class Result {
        final List<String> lines;
        final int kept;
        final int updated;
        final int added;
        /** True when the merged file differs from ours and has to be written. */
        final boolean changed;

        Result(List<String> lines, int kept, int updated, int added, boolean changed) {
            this.lines = lines;
            this.kept = kept;
            this.updated = updated;
            this.added = added;
            this.changed = changed;
        }
    }

    /** A run of base lines one side replaced or removed, with the lines it wrote instead. */
    private static final class Block {
        final int start;
        final int end;
        final List<String> lines;

        Block(int start, int end, List<String> lines) {
            this.start = start;
            this.end = end;
            this.lines = lines;
        }
    }

    private PackMerge() { }

    static Result merge(List<String> base, List<String> ours, List<String> theirs) {
        int[] inOurs = match(base, ours);
        Script mine = script(base, ours, inOurs);
        Script pack = script(base, theirs, match(base, theirs));
        List<String> out = new ArrayList<>(ours.size() + theirs.size());
        Counts counts = new Counts();
        int oursBlock = 0;
        int packBlock = 0;
        int i = 0;
        while (i <= base.size()) {
            for (String line : mine.insertionsAt(i)) {
                out.add(line);
                counts.kept++;
            }
            for (String line : pack.insertionsAt(i)) {
                out.add(line);
                counts.added++;
            }
            if (i == base.size()) break;
            Block take = oursBlock < mine.blocks.size() && mine.blocks.get(oursBlock).start == i
                ? mine.blocks.get(oursBlock++) : null;
            if (take != null) {
                out.addAll(take.lines);
                counts.kept += take.lines.size();
                while (packBlock < pack.blocks.size() && pack.blocks.get(packBlock).start < take.end) {
                    packBlock++; // the user's block wins: the pack change is dropped
                }
                i = take.end;
                continue;
            }
            Block add = packBlock < pack.blocks.size() && pack.blocks.get(packBlock).start == i
                ? pack.blocks.get(packBlock++) : null;
            if (add != null) {
                // A pack block that reaches into a user block is dropped whole:
                // no line of ours inside it is rewritten, and the pack change is
                // left for a later pack. The base lines before the user block are
                // unchanged in ours, so they are emitted as they are.
                if (oursBlock < mine.blocks.size()
                        && mine.blocks.get(oursBlock).start < add.end) {
                    int userStart = mine.blocks.get(oursBlock).start;
                    for (int k = i; k < userStart; k++) out.add(base.get(k));
                    i = userStart;
                    continue;
                }
                out.addAll(add.lines);
                counts.updated += add.end - add.start;
                if (add.lines.size() > add.end - add.start) {
                    counts.added += add.lines.size() - (add.end - add.start);
                }
                i = add.end;
                continue;
            }
            out.add(base.get(i));
            i++;
        }
        boolean changed = !out.equals(ours);
        return new Result(out, counts.kept, counts.updated, counts.added, changed);
    }

    private static final class Counts {
        int kept;
        int updated;
        int added;
    }

    /** Change blocks and pure insertions of one side, placed on base positions. */
    private static final class Script {
        final List<Block> blocks = new ArrayList<>();
        final Map<Integer, List<String>> insertions = new HashMap<>();

        List<String> insertionsAt(int boundary) {
            List<String> lines = insertions.get(boundary);
            return lines == null ? List.<String>of() : lines;
        }
    }

    private static Script script(List<String> base, List<String> side, int[] match) {
        Script script = new Script();
        int n = base.size();
        int m = side.size();
        int last = -1;
        int i = 0;
        while (i < n) {
            if (match[i] >= 0) {
                if (match[i] > last + 1) {
                    script.insertions.put(i, new ArrayList<>(side.subList(last + 1, match[i])));
                }
                last = match[i];
                i++;
                continue;
            }
            int start = i;
            while (i < n && match[i] < 0) i++;
            int next = i < n ? match[i] : m;
            script.blocks.add(new Block(start, i, new ArrayList<>(side.subList(last + 1, next))));
            last = next - 1;
        }
        if (last + 1 < m) {
            script.insertions.put(n, new ArrayList<>(side.subList(last + 1, m)));
        }
        return script;
    }

    /**
     * Index in side of each base line left unchanged, or -1. A line absent from
     * the alignment was changed or removed by that side. Above MAX_CELLS no line
     * is aligned, so the file is decided as one block rather than allocating a
     * quadratic table.
     */
    private static int[] match(List<String> base, List<String> side) {
        int n = base.size();
        int m = side.size();
        int[] match = new int[n];
        Arrays.fill(match, -1);
        if (n == 0 || m == 0 || (long) n * m > MAX_CELLS) return match;
        int[][] lcs = new int[n + 1][m + 1];
        for (int i = n - 1; i >= 0; i--) {
            for (int j = m - 1; j >= 0; j--) {
                lcs[i][j] = base.get(i).equals(side.get(j))
                    ? lcs[i + 1][j + 1] + 1
                    : Math.max(lcs[i + 1][j], lcs[i][j + 1]);
            }
        }
        int i = 0;
        int j = 0;
        while (i < n && j < m) {
            if (base.get(i).equals(side.get(j))) {
                match[i] = j;
                i++;
                j++;
            } else if (lcs[i + 1][j] >= lcs[i][j + 1]) {
                i++;
            } else {
                j++;
            }
        }
        return match;
    }
}

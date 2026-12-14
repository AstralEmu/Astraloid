// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.nio.charset.StandardCharsets;
import java.util.Arrays;

/**
 * What a pack does to one destination (tk-98547f), decided before anything is
 * written so the screen can report it and the writer can act on it:
 *
 * - base is null: no pack ever applied this file. Absent on disk it is created;
 *   identical to the pack it is adopted; different it is left alone (SKIP).
 * - base present: ours and theirs are merged by PackMerge; a file the user
 *   deleted (ours null) is not recreated (KEEP), and a file past the alignment
 *   bound is left alone (LARGE), its old base kept for a later pack.
 * - the pack dropped a destination it applied before: removed only when the
 *   disk still holds base, kept when the user changed it.
 *
 * base is the next base snapshot, not the pack bytes: it holds the previous
 * base with only the pack changes that were applied, so a region this pack had
 * to defer is still open to a later pack. Every byte string here is UTF-8 text
 * already validated by PackArchive and by the caller, so the decisions are pure
 * and host-testable.
 */
final class PackApply {

    static final String CREATE = "create";
    static final String UPDATE = "update";
    static final String UNCHANGED = "unchanged";
    static final String SKIP = "skip";
    static final String KEEP = "keep";
    static final String DELETE = "delete";
    static final String GONE = "gone";
    static final String LARGE = "large";

    static final class Result {
        final String status;
        /** Bytes to write, or null when nothing is written. */
        final byte[] bytes;
        final int kept;
        final int updated;
        final int added;
        /** The next base snapshot, or null when no pack applies the file. */
        final byte[] base;

        Result(String status, byte[] bytes, int kept, int updated, int added, byte[] base) {
            this.status = status;
            this.bytes = bytes;
            this.kept = kept;
            this.updated = updated;
            this.added = added;
            this.base = base;
        }
    }

    private PackApply() { }

    static Result plan(byte[] base, byte[] ours, byte[] theirs) {
        if (base == null) {
            if (ours == null) {
                return new Result(CREATE, theirs, 0, 0,
                    PackDiff.lines(PackDiff.text(theirs)).size(), theirs);
            }
            if (Arrays.equals(ours, theirs)) {
                return new Result(UNCHANGED, null, 0, 0, 0, theirs);
            }
            return new Result(SKIP, null, 0, 0, 0, null);
        }
        if (ours == null) {
            return new Result(KEEP, null, 0, 0, 0, base);
        }
        if (Arrays.equals(ours, theirs)) {
            return new Result(UNCHANGED, null, 0, 0, 0, theirs);
        }
        PackMerge.Result merged = PackMerge.merge(
            PackDiff.lines(PackDiff.text(base)),
            PackDiff.lines(PackDiff.text(ours)),
            PackDiff.lines(PackDiff.text(theirs)));
        if (merged.unaligned) {
            return new Result(LARGE, null, 0, 0, 0, base);
        }
        byte[] nextBase = join(merged.nextBase).getBytes(StandardCharsets.UTF_8);
        if (!merged.changed) {
            return new Result(UNCHANGED, null, merged.kept, merged.updated, merged.added, nextBase);
        }
        return new Result(UPDATE, join(merged.lines).getBytes(StandardCharsets.UTF_8),
            merged.kept, merged.updated, merged.added, nextBase);
    }

    /** The decision when the new pack no longer lists a destination it applied before. */
    static String removal(byte[] base, byte[] ours) {
        if (ours == null) return GONE;
        if (base != null && Arrays.equals(base, ours)) return DELETE;
        return KEEP;
    }

    private static String join(java.util.List<String> lines) {
        StringBuilder out = new StringBuilder();
        for (String line : lines) out.append(line);
        return out.toString();
    }
}

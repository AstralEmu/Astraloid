// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.nio.charset.StandardCharsets;

/**
 * Per-file decision of a pack (tk-98547f): create a file absent everywhere,
 * merge a file a pack already applied, leave alone a file no pack ever touched
 * and the user changed, and honour a deletion by the pack or by the user.
 */
public class PackApplyTest {
    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
    }

    private static byte[] bytes(String value) {
        return value.getBytes(StandardCharsets.UTF_8);
    }

    private static String text(byte[] value) {
        return value == null ? null : new String(value, StandardCharsets.UTF_8);
    }

    public static void main(String[] args) {
        // Nothing on disk and no pack applied before: the whole file is written.
        PackApply.Result create = PackApply.plan(null, null, bytes("a\nb\n"));
        check(create.status.equals(PackApply.CREATE), "absent file created");
        check("a\nb\n".equals(text(create.bytes)), "whole file written");
        check(create.added == 2 && create.kept == 0 && create.updated == 0, "created lines counted as added");
        check("a\nb\n".equals(text(create.base)), "a created file becomes the base snapshot");

        // The file already holds exactly the pack content: nothing to write.
        PackApply.Result same = PackApply.plan(null, bytes("a\n"), bytes("a\n"));
        check(same.status.equals(PackApply.UNCHANGED), "identical file unchanged");
        check(same.bytes == null, "nothing to write");
        check("a\n".equals(text(same.base)), "an adopted file becomes the base snapshot");

        // Never applied by us and different: left alone, reported.
        PackApply.Result skip = PackApply.plan(null, bytes("mine\n"), bytes("pack\n"));
        check(skip.status.equals(PackApply.SKIP), "foreign file left alone");
        check(skip.bytes == null, "foreign file not written");
        check(skip.base == null, "a foreign file gets no base snapshot");

        // A file absent on disk is written whole, even when a pack applied it
        // before: there is no user line in it to protect.
        PackApply.Result deleted = PackApply.plan(bytes("a\n"), null, bytes("b\n"));
        check(deleted.status.equals(PackApply.CREATE), "absent applied file written again");
        check(deleted.base != null && java.util.Arrays.equals(deleted.bytes, deleted.base),
            "the whole pack file is written and becomes the base");

        // The pack only rewrote the line the user changed: the merge keeps the
        // user line and the disk already holds the result, so nothing is written.
        PackApply.Result kept = PackApply.plan(bytes("a\nb\n"), bytes("a\nB\n"), bytes("a\nb2\n"));
        check(kept.status.equals(PackApply.UNCHANGED), "user line wins, no write");
        check(kept.bytes == null, "user line wins, nothing to write");
        check(kept.kept == 1 && kept.updated == 0 && kept.added == 0, "merge counts");
        check("a\nb\n".equals(text(kept.base)), "a colliding pack line is not recorded as applied");

        // The user changed one line, the pack changed another: both apply.
        PackApply.Result update = PackApply.plan(bytes("a\nb\n"), bytes("A\nb\n"), bytes("a\nB\n"));
        check(update.status.equals(PackApply.UPDATE), "merge updates the untouched line");
        check("A\nB\n".equals(text(update.bytes)), "user line and pack line both present");
        check(update.kept == 1 && update.updated == 1 && update.added == 0, "merge counts");
        // The base keeps what the pack applied: the pack line B, not the user's
        // A, which is no pack content and stays a user line for every later pack.
        check("a\nB\n".equals(text(update.base)),
            "the next base keeps the old line and takes the applied pack line");

        // The disk already holds the new pack content.
        PackApply.Result adopted = PackApply.plan(bytes("a\n"), bytes("b\n"), bytes("b\n"));
        check(adopted.status.equals(PackApply.UNCHANGED), "disk already at the pack version");
        check("b\n".equals(text(adopted.base)), "a file already at the pack version is adopted");

        // A file past the alignment bound is left alone and reported, with its
        // previous base kept so a later pack can try again.
        StringBuilder big = new StringBuilder();
        for (int i = 0; i < 4100; i++) big.append("line ").append(i).append('\n');
        byte[] bigBase = bytes(big.toString());
        byte[] bigPack = bytes(big.toString().replace("line 0\n", "pack 0\n"));
        PackApply.Result large = PackApply.plan(bigBase, bigBase, bigPack);
        check(large.status.equals(PackApply.LARGE), "a file past the bound is reported large");
        check(large.bytes == null, "a large file is not written");
        check(large.base == bigBase, "the previous base stays for a later pack");

        // The pack dropped a file it applied before.
        check(PackApply.removal(bytes("a\n"), bytes("a\n")).equals(PackApply.DELETE),
            "untouched applied file deleted");
        check(PackApply.removal(bytes("a\n"), bytes("mine\n")).equals(PackApply.KEEP),
            "user-edited file kept when the pack removes it");
        check(PackApply.removal(bytes("a\n"), null).equals(PackApply.GONE),
            "already absent file only loses its state");
        check(PackApply.removal(null, bytes("mine\n")).equals(PackApply.KEEP),
            "unknown base file kept");

        System.out.println("pack apply: ok");
    }
}

// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.util.ArrayList;
import java.util.List;

/**
 * Three-way merge of one config file (tk-98547f): base is what the previous
 * pack applied, ours is what sits on disk now, theirs is the new pack. A line
 * where ours differs from base belongs to the user and is never touched; every
 * other line takes the new pack, added lines included.
 */
public class PackMergeTest {
    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
    }

    private static List<String> lines(String... values) {
        return List.of(values);
    }

    private static String text(List<String> lines) {
        StringBuilder out = new StringBuilder();
        for (String line : lines) out.append(line);
        return out.toString();
    }

    private static List<String> numbered(int count) {
        List<String> out = new ArrayList<>();
        for (int i = 0; i < count; i++) out.add("line " + i + "\n");
        return out;
    }

    private static void unchanged() {
        List<String> base = lines("a\n", "b\n");
        PackMerge.Result r = PackMerge.merge(base, base, base);
        check(!r.changed, "unchanged file is not rewritten");
        check(r.kept == 0 && r.updated == 0 && r.added == 0, "unchanged counts");
        check(text(r.lines).equals("a\nb\n"), "unchanged content");
    }

    private static void userLineKept() {
        PackMerge.Result r = PackMerge.merge(
            lines("a\n", "b\n", "c\n"),
            lines("a\n", "B\n", "c\n"),
            lines("a\n", "b2\n", "c\n"));
        check(text(r.lines).equals("a\nB\nc\n"), "the user line survives the pack change");
        check(r.kept == 1, "one user line kept");
        check(r.updated == 0 && r.added == 0, "nothing of the pack applied on the user line");
        check(!r.changed, "the file on disk is already the merged file");
    }

    private static void packChangeApplied() {
        PackMerge.Result r = PackMerge.merge(
            lines("a\n", "b\n", "c\n"),
            lines("a\n", "b\n", "c\n"),
            lines("a\n", "b2\n", "c\n"));
        check(text(r.lines).equals("a\nb2\nc\n"), "an untouched line takes the pack");
        check(r.kept == 0, "no user line");
        check(r.updated == 1, "one line updated");
        check(r.added == 0, "no added line");
        check(r.changed, "the file changes");
    }

    private static void packAddsLines() {
        PackMerge.Result r = PackMerge.merge(
            lines("a\n", "c\n"),
            lines("a\n", "c\n"),
            lines("a\n", "x\n", "y\n", "c\n"));
        check(text(r.lines).equals("a\nx\ny\nc\n"), "lines added by the pack are applied");
        check(r.updated == 0 && r.added == 2, "two added lines");
    }

    private static void packRemovesLine() {
        PackMerge.Result r = PackMerge.merge(
            lines("a\n", "b\n", "c\n"),
            lines("a\n", "b\n", "c\n"),
            lines("a\n", "c\n"));
        check(text(r.lines).equals("a\nc\n"), "a line removed by the pack disappears");
        check(r.updated == 1 && r.added == 0, "one line updated");
    }

    private static void userRemovalKept() {
        PackMerge.Result r = PackMerge.merge(
            lines("a\n", "b\n", "c\n"),
            lines("a\n", "c\n"),
            lines("a\n", "b\n", "c\n"));
        check(text(r.lines).equals("a\nc\n"), "a line the user removed is not brought back");
        check(r.kept == 0 && r.updated == 0 && r.added == 0, "nothing applied, nothing kept");
    }

    private static void lineGranularity() {
        // The user changed b, the pack changed b and d. A hunk-level merge would
        // keep the whole region and lose d; the rule is per line, so d applies.
        PackMerge.Result r = PackMerge.merge(
            lines("a\n", "b\n", "c\n", "d\n"),
            lines("a\n", "B\n", "c\n", "d\n"),
            lines("a\n", "b2\n", "c\n", "D\n"));
        check(text(r.lines).equals("a\nB\nc\nD\n"), "untouched lines around a user line take the pack");
        check(r.kept == 1, "one user line kept");
        check(r.updated == 1, "the far pack change applies");
        check(r.added == 0, "no added line");
    }

    private static void bothAddAtTheSamePlace() {
        PackMerge.Result r = PackMerge.merge(
            lines("a\n", "c\n"),
            lines("a\n", "u\n", "c\n"),
            lines("a\n", "t\n", "c\n"));
        check(text(r.lines).equals("a\nu\nt\nc\n"), "the user insertion and the pack addition both survive");
        check(r.kept == 1 && r.added == 1 && r.updated == 0, "one kept, one added");
    }

    private static void userBlockInsideAPackBlock() {
        // The pack rewrote a long run that contains one line the user changed.
        // The whole pack block is deferred: no user line may ever be rewritten.
        PackMerge.Result r = PackMerge.merge(
            lines("a\n", "b\n", "c\n", "d\n", "e\n"),
            lines("a\n", "b\n", "C\n", "d\n", "e\n"),
            lines("a\n", "X\n", "Y\n", "Z\n", "e\n"));
        check(text(r.lines).equals("a\nb\nC\nd\ne\n"), "the user block survives a wider pack block");
        check(r.kept == 1, "one user line kept");
        check(!r.changed, "nothing of the colliding pack block is written");
    }

    private static void userBlockBesideAPackBlock() {
        PackMerge.Result r = PackMerge.merge(
            lines("a\n", "b\n", "c\n", "d\n"),
            lines("a\n", "b\n", "C\n", "d\n"),
            lines("a\n", "X\n", "Y\n", "Z\n"));
        check(text(r.lines).equals("a\nb\nC\nd\n"),
            "a pack block starting before the user block is deferred to it");
        check(r.kept == 1 && r.updated == 0, "one user line kept, the colliding block deferred");
    }

    private static void bytesExact() {
        PackMerge.Result r = PackMerge.merge(
            List.of("a\r\n", "b"),
            List.of("a\r\n", "B"),
            List.of("a\r\n", "b2"));
        check(text(r.lines).equals("a\r\nB"), "CRLF and the last line without newline survive");
    }

    private static void emptyBase() {
        PackMerge.Result r = PackMerge.merge(List.of(), List.of(), lines("x\n", "y\n"));
        check(text(r.lines).equals("x\ny\n"), "a file absent everywhere takes the pack");
        check(r.added == 2 && r.kept == 0 && r.updated == 0, "two added lines");
    }

    private static void userInsertionInsideAPackBlock() {
        // The pack rewrites the two lines around a line the user added. The user
        // line survives and the pack block applies: neither side loses a line.
        PackMerge.Result r = PackMerge.merge(
            lines("a\n", "b\n", "c\n"),
            lines("a\n", "b\n", "u\n", "c\n"),
            lines("a\n", "B\n", "C\n"));
        check(text(r.lines).equals("a\nB\nC\nu\n"), "the user insertion survives a pack block");
        check(r.kept == 1 && r.updated == 2 && r.added == 0, "user line kept, pack block applied");
        check(text(r.nextBase).equals("a\nB\nC\n"), "the next base is the pack content");
    }

    private static void packInsertionInsideAUserBlock() {
        // The user rewrote two lines; the pack added one line between them. A
        // pack addition is no user line: it is applied, after the user block.
        PackMerge.Result r = PackMerge.merge(
            lines("a\n", "b\n", "c\n", "d\n"),
            lines("a\n", "B\n", "C\n", "d\n"),
            lines("a\n", "b\n", "x\n", "c\n", "d\n"));
        check(text(r.lines).equals("a\nB\nC\nx\nd\n"), "the pack insertion survives a user block");
        check(r.kept == 2 && r.added == 1, "two user lines kept, one pack line added");
        // The pack line is recorded after the base lines of the user block, the
        // block itself being deferred: a later pack may still rewrite b and c.
        check(text(r.nextBase).equals("a\nb\nc\nx\nd\n"), "the next base holds the pack insertion");
    }

    private static void nextBaseAfterACollision() {
        // The pack and the user rewrote the same line: the pack change is
        // deferred, so the next base keeps the old line and a later pack can
        // offer the change again.
        PackMerge.Result r = PackMerge.merge(
            lines("a\n", "b\n", "c\n"),
            lines("a\n", "B\n", "c\n"),
            lines("a\n", "b2\n", "c\n"));
        check(text(r.nextBase).equals("a\nb\nc\n"), "a deferred region keeps the old base");
    }

    private static void nextBaseMixesAppliedAndDeferredRegions() {
        PackMerge.Result r = PackMerge.merge(
            lines("a\n", "b\n"),
            lines("A\n", "b\n"),
            lines("a\n", "B\n"));
        check(text(r.lines).equals("A\nB\n"), "the pack line applies beside the user line");
        check(text(r.nextBase).equals("a\nB\n"),
            "the next base keeps the user region and the applied pack line");
    }

    private static void largeUntouchedTakesThePack() {
        // 1500 lines: 2.25M alignment cells, more than a quadratic table can
        // hold on a phone, under the linear-memory bound. The user changed
        // nothing, so every line takes the pack.
        List<String> base = numbered(1500);
        List<String> theirs = new ArrayList<>(base);
        theirs.set(7, "pack 7\n");
        PackMerge.Result r = PackMerge.merge(base, base, theirs);
        check(r.changed, "a large untouched file takes the pack");
        check(r.lines.get(7).equals("pack 7\n"), "the pack line applies in a large file");
        check(r.kept == 0 && r.updated == 1 && r.added == 0, "large file counts");
    }

    private static void largeUserLineKept() {
        List<String> base = numbered(1500);
        List<String> ours = new ArrayList<>(base);
        ours.set(10, "user 10\n");
        List<String> theirs = new ArrayList<>(base);
        theirs.set(20, "pack 20\n");
        PackMerge.Result r = PackMerge.merge(base, ours, theirs);
        check(r.lines.get(10).equals("user 10\n"), "the user line of a large file is kept");
        check(r.lines.get(20).equals("pack 20\n"), "the pack line of a large file applies");
        check(r.kept == 1 && r.updated == 1, "large file counts with a user line");
    }

    private static void aboveTheBoundIsReported() {
        // 4100 lines: 16.8M cells, past the alignment bound. The file is left
        // alone and the caller reports it instead of pretending it is unchanged.
        List<String> base = numbered(4100);
        List<String> theirs = new ArrayList<>(base);
        theirs.set(0, "pack 0\n");
        PackMerge.Result r = PackMerge.merge(base, base, theirs);
        check(r.unaligned, "a file past the bound is reported unaligned");
        check(!r.changed, "an unaligned file is not rewritten");
    }

    public static void main(String[] args) {
        unchanged();
        userLineKept();
        packChangeApplied();
        packAddsLines();
        packRemovesLine();
        userRemovalKept();
        lineGranularity();
        bothAddAtTheSamePlace();
        bytesExact();
        emptyBase();
        userInsertionInsideAPackBlock();
        packInsertionInsideAUserBlock();
        nextBaseAfterACollision();
        nextBaseMixesAppliedAndDeferredRegions();
        largeUntouchedTakesThePack();
        largeUserLineKept();
        aboveTheBoundIsReported();
        System.out.println("pack merge: ok");
    }
}

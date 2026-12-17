// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

/** Shared-storage writes (tk-98547f): containment, atomic rename, applied digests. */
public class PackStoreTest {
    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
    }

    private static void refused(PackStore store, String dest, String what) {
        try {
            store.resolve(dest);
        } catch (PackStore.Invalid e) {
            return;
        }
        throw new AssertionError(what + ": accepted");
    }

    public static void main(String[] args) throws Exception {
        File tmp = Files.createTempDirectory("pack-store").toFile();
        File root = new File(tmp, "sd");
        File state = new File(tmp, "state");
        check(root.mkdirs(), "root");
        PackStore store = new PackStore(root, state);

        File target = store.resolve("Android/data/com.app/files/a.json");
        check(target.getPath().equals(new File(root, "Android/data/com.app/files/a.json").getPath()),
            "resolved path");

        refused(store, "../x", "traversal");
        refused(store, "a/../../x", "inner traversal");
        refused(store, "/x", "absolute");
        refused(store, "a//b", "empty segment");
        refused(store, "a\\b", "backslash");
        refused(store, "", "empty");
        refused(store, "a\u0000b", "NUL");

        // A symlink inside the shared storage must not carry a write outside it.
        File outside = new File(tmp, "outside");
        check(outside.mkdirs(), "outside");
        Files.createSymbolicLink(new File(root, "link").toPath(), outside.toPath());
        refused(store, "link/x", "symlinked directory");

        // Atomic write: content replaced, no temporary file left behind.
        check(store.write(target, "one\n".getBytes(StandardCharsets.UTF_8)), "write");
        check("one\n".equals(new String(store.read(target), StandardCharsets.UTF_8)), "read");
        check(store.write(target, "two\n".getBytes(StandardCharsets.UTF_8)), "replace");
        check("two\n".equals(new String(store.read(target), StandardCharsets.UTF_8)), "replaced");
        String[] left = target.getParentFile().list();
        check(left != null && left.length == 1 && left[0].equals("a.json"), "no temporary file left");

        check(PackStore.sha256("abc".getBytes(StandardCharsets.UTF_8))
            .equals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"), "sha256");

        store.recordApplied("aurora", "1.2.0", "Android/data/com.app/files/a.json", "abc");
        check("1.2.0".equals(store.applied("aurora").get("Android/data/com.app/files/a.json").version),
            "applied version recorded");
        check("abc".equals(store.applied("aurora").get("Android/data/com.app/files/a.json").sha256),
            "applied digest recorded");
        check(store.applied("other").isEmpty(), "state per pack");

        // The base snapshot is what the previous pack applied, kept apart from
        // the file on disk and checked against its digest before a merge.
        byte[] baseBytes = "base\n".getBytes(StandardCharsets.UTF_8);
        String baseSha = PackStore.sha256(baseBytes);
        store.writeBase("aurora", "Android/data/com.app/files/a.json", baseBytes);
        check("base\n".equals(new String(store.readBase("aurora",
            "Android/data/com.app/files/a.json", baseSha), StandardCharsets.UTF_8)),
            "base snapshot read back");
        try {
            store.readBase("aurora", "Android/data/com.app/files/a.json", "00");
            throw new AssertionError("a base snapshot with the wrong digest was accepted");
        } catch (PackStore.Invalid expected) {
            // the digest of the snapshot does not match its record
        }
        check(store.readBase("aurora", "Android/data/com.app/files/missing", baseSha) == null,
            "missing base snapshot is null");
        store.deleteBase("aurora", "Android/data/com.app/files/a.json");
        check(store.readBase("aurora", "Android/data/com.app/files/a.json", baseSha) == null,
            "base snapshot deleted");

        // A destination the pack dropped loses its applied record.
        store.recordApplied("aurora", "1.3.0", "Documents/notes.txt", "def");
        store.removeApplied("aurora", "Documents/notes.txt");
        check(!store.applied("aurora").containsKey("Documents/notes.txt"), "applied record removed");
        check(store.applied("aurora").containsKey("Android/data/com.app/files/a.json"),
            "other applied records kept");

        check(store.seen("aurora") == null, "no seen tag yet");
        store.markSeen("aurora", "v3");
        check("v3".equals(store.seen("aurora")), "seen tag");
        store.markSeen("aurora", "v4");
        check("v4".equals(store.seen("aurora")), "seen tag replaced");

        // A write that cannot complete leaves the previous file untouched and no
        // temporary file behind (the parent directory refuses creation).
        File protectedDir = new File(root, "locked");
        check(protectedDir.mkdirs(), "protected directory");
        File kept = new File(protectedDir, "kept.json");
        check(store.write(kept, "before\n".getBytes(StandardCharsets.UTF_8)), "write before");
        check(protectedDir.setWritable(false), "make the directory read-only");
        try {
            try {
                store.write(kept, "after\n".getBytes(StandardCharsets.UTF_8));
                throw new AssertionError("a write into a read-only directory was accepted");
            } catch (java.io.IOException expected) {
                // the temporary file could not be created
            }
            check("before\n".equals(new String(store.read(kept), StandardCharsets.UTF_8)),
                "the previous file survives a failed write");
        } finally {
            check(protectedDir.setWritable(true), "restore the directory");
        }
        check(!new File(protectedDir, ".kept.json.astraloid").exists(), "no temporary file left");

        // The read is bounded like a pack entry: a file past the limit is
        // refused instead of being loaded whole into memory (tk-3c6cea, S1).
        File huge = new File(target.getParentFile(), "huge.bin");
        Files.write(huge.toPath(), new byte[(int) PackArchive.MAX_ENTRY + 1]);
        try {
            store.read(huge);
            throw new AssertionError("a file past the pack entry limit was read whole");
        } catch (java.io.IOException expected) {
            // too large to be pack content
        }

        // Exactly at the limit the bytes are still read back unchanged.
        byte[] atLimit = new byte[(int) PackArchive.MAX_ENTRY];
        atLimit[0] = 'x';
        atLimit[atLimit.length - 1] = 'y';
        Files.write(huge.toPath(), atLimit);
        byte[] readBack = store.read(huge);
        check(readBack.length == atLimit.length && readBack[0] == 'x'
            && readBack[readBack.length - 1] == 'y', "a file at the limit is read whole");

        // A symlink as the last component is refused: its parent sits inside
        // the shared storage, but the file it names need not, and a read would
        // follow the link out of the root (tk-3c6cea, S2).
        File secret = new File(outside, "secret.json");
        Files.write(secret.toPath(), "secret\n".getBytes(StandardCharsets.UTF_8));
        File linkTarget = new File(target.getParentFile(), "link.json");
        Files.createSymbolicLink(linkTarget.toPath(), secret.toPath());
        try {
            store.read(linkTarget);
            throw new AssertionError("a symlink target was read");
        } catch (java.io.IOException expected) {
            // a symlink is never followed
        }

        // Reads of a missing file are null, not an exception.
        check(store.read(new File(root, "missing")) == null, "missing read");
        System.out.println("pack store: ok");
    }
}

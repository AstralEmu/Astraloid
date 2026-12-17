// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * The shared-storage side of the config packs (tk-98547f): every destination is
 * checked to sit inside /storage/emulated/0 once symlinks are resolved, every
 * file is replaced by a temporary file renamed over it (never truncated in
 * place), and the SHA-256 applied per file is recorded so the same pack is not
 * written twice and the applied state survives a reboot.
 *
 * v1 does not touch an app's private /data/data configuration: that needs the
 * UID/MLS writer helper and is out of scope (docs/config-packs.md).
 */
final class PackStore {

    private static final String APPLIED = "applied.tsv";
    private static final String SEEN = "seen.tsv";
    private static final String BASE = "base";
    /** Size limit of one pack entry; here because the pack writer compiles this class alone. */
    static final long MAX_ENTRY = 4L << 20;

    static final class Invalid extends Exception {
        private static final long serialVersionUID = 1L;
        Invalid(String message) { super(message); }
    }

    static final class Applied {
        final String version;
        final String sha256;

        Applied(String version, String sha256) {
            this.version = version;
            this.sha256 = sha256;
        }
    }

    private final File root;
    private final File state;

    PackStore(File sharedRoot, File stateDir) {
        this.root = sharedRoot;
        this.state = stateDir;
    }

    /** Resolves a manifest destination, refusing anything that lands outside the shared root. */
    File resolve(String dest) throws Invalid {
        try {
            PackManifest.checkRelative(dest, "destination");
        } catch (PackManifest.Invalid e) {
            throw new Invalid(e.getMessage());
        }
        try {
            File canonicalRoot = root.getCanonicalFile();
            File target = new File(root, dest);
            File parent = target.getParentFile();
            File canonicalParent = parent == null ? canonicalRoot : parent.getCanonicalFile();
            if (!canonicalParent.equals(canonicalRoot)
                    && !canonicalParent.getPath().startsWith(canonicalRoot.getPath() + File.separator)) {
                throw new Invalid("destination escapes the shared storage: " + dest);
            }
            return new File(canonicalParent, target.getName());
        } catch (IOException e) {
            throw new Invalid("cannot resolve " + dest + ": " + e.getMessage());
        }
    }

    /**
     * The current bytes of a destination, or null when the file does not exist.
     * resolve() canonicalises the parent, but the last component could still be
     * a symlink naming a file outside the shared storage, so a symlink is
     * refused instead of followed. The size is bounded like a pack entry: the
     * archive reader never hands the store more than MAX_ENTRY, so
     * a file past it grew behind the store and is refused instead of loaded
     * whole into memory (tk-3c6cea).
     */
    byte[] read(File target) throws IOException {
        Path path = target.toPath();
        BasicFileAttributes attributes;
        try {
            attributes = Files.readAttributes(path, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
        } catch (NoSuchFileException e) {
            return null;
        }
        if (attributes.isSymbolicLink()) {
            throw new IOException("refusing to follow a symlink: " + target);
        }
        if (attributes.size() > MAX_ENTRY) {
            throw new IOException("refusing to read " + target + ": " + attributes.size()
                + " bytes, more than a pack entry (" + MAX_ENTRY + ")");
        }
        // NOFOLLOW on the open itself closes the race with the check above: the
        // descriptor read is the one that was checked, not a replaced path.
        try (InputStream in = Files.newInputStream(path, StandardOpenOption.READ, LinkOption.NOFOLLOW_LINKS)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream((int) attributes.size());
            byte[] buffer = new byte[8192];
            int n;
            while ((n = in.read(buffer)) != -1) {
                out.write(buffer, 0, n);
                if (out.size() > MAX_ENTRY) {
                    throw new IOException("refusing to read " + target + ": it grew past a pack entry");
                }
            }
            return out.toByteArray();
        }
    }

    /**
     * Writes the bytes beside the target and renames them over it. A failure
     * leaves the previous file untouched; the temporary file is removed.
     */
    boolean write(File target, byte[] data) throws IOException, Invalid {
        File parent = target.getParentFile();
        if (parent == null) throw new Invalid("destination has no directory: " + target);
        if (!parent.isDirectory() && !parent.mkdirs() && !parent.isDirectory()) {
            throw new IOException("cannot create " + parent);
        }
        File canonicalRoot = root.getCanonicalFile();
        File canonicalParent = parent.getCanonicalFile();
        if (!canonicalParent.equals(canonicalRoot)
                && !canonicalParent.getPath().startsWith(canonicalRoot.getPath() + File.separator)) {
            throw new Invalid("destination escapes the shared storage: " + target);
        }
        File temp = new File(canonicalParent, "." + target.getName() + ".astraloid");
        boolean moved = false;
        try {
            try (FileOutputStream out = new FileOutputStream(temp)) {
                out.write(data);
                out.flush();
                out.getFD().sync();
            }
            Files.move(temp.toPath(), target.toPath(),
                StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            moved = true;
        } finally {
            if (!moved) Files.deleteIfExists(temp.toPath());
        }
        return true;
    }

    static String sha256(byte[] data) {
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256").digest(data);
            StringBuilder sb = new StringBuilder(64);
            for (byte b : digest) sb.append(String.format("%02x", b));
            return sb.toString();
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException("SHA-256 is missing from the platform", e);
        }
    }

    /** Records the digest of a destination written from a pack version. */
    void recordApplied(String id, String version, String dest, String sha256) throws IOException {
        List<String> lines = new ArrayList<>();
        boolean replaced = false;
        for (String line : readLines(APPLIED)) {
            String[] fields = line.split("\t", -1);
            if (fields.length == 4 && fields[0].equals(id) && fields[2].equals(dest)) {
                lines.add(id + "\t" + version + "\t" + dest + "\t" + sha256);
                replaced = true;
            } else {
                lines.add(line);
            }
        }
        if (!replaced) lines.add(id + "\t" + version + "\t" + dest + "\t" + sha256);
        writeLines(APPLIED, lines);
    }

    Map<String, Applied> applied(String id) throws IOException {
        Map<String, Applied> out = new LinkedHashMap<>();
        for (String line : readLines(APPLIED)) {
            String[] fields = line.split("\t", -1);
            if (fields.length == 4 && fields[0].equals(id)) {
                out.put(fields[2], new Applied(fields[1], fields[3]));
            }
        }
        return out;
    }

    /** The release tag a pack was last seen at: a newer tag is what re-offers it. */
    String seen(String id) throws IOException {
        for (String line : readLines(SEEN)) {
            String[] fields = line.split("\t", -1);
            if (fields.length == 2 && fields[0].equals(id)) return fields[1];
        }
        return null;
    }

    void markSeen(String id, String tag) throws IOException {
        List<String> lines = new ArrayList<>();
        boolean replaced = false;
        for (String line : readLines(SEEN)) {
            String[] fields = line.split("\t", -1);
            if (fields.length == 2 && fields[0].equals(id)) {
                lines.add(id + "\t" + tag);
                replaced = true;
            } else {
                lines.add(line);
            }
        }
        if (!replaced) lines.add(id + "\t" + tag);
        writeLines(SEEN, lines);
    }

    /**
     * The base snapshot of a destination: what the previous pack applied, kept
     * apart from the file on disk so a later pack can merge against it. The
     * recorded digest is checked before the bytes are trusted; a snapshot that
     * does not match is refused instead of merged against.
     */
    byte[] readBase(String id, String dest, String expectedSha256) throws IOException, Invalid {
        File file = basePath(id, dest);
        if (!file.exists()) return null;
        byte[] data = Files.readAllBytes(file.toPath());
        if (!sha256(data).equals(expectedSha256)) {
            throw new Invalid("the base snapshot of " + dest + " does not match its digest");
        }
        return data;
    }

    void writeBase(String id, String dest, byte[] data) throws IOException, Invalid {
        File file = basePath(id, dest);
        File parent = file.getParentFile();
        if (parent == null) throw new Invalid("base snapshot has no directory: " + dest);
        if (!parent.isDirectory() && !parent.mkdirs() && !parent.isDirectory()) {
            throw new IOException("cannot create " + parent);
        }
        File temp = new File(parent, "." + file.getName() + ".astraloid");
        boolean moved = false;
        try {
            try (FileOutputStream out = new FileOutputStream(temp)) {
                out.write(data);
                out.flush();
                out.getFD().sync();
            }
            Files.move(temp.toPath(), file.toPath(),
                StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            moved = true;
        } finally {
            if (!moved) Files.deleteIfExists(temp.toPath());
        }
    }

    void deleteBase(String id, String dest) throws IOException, Invalid {
        Files.deleteIfExists(basePath(id, dest).toPath());
    }

    /** Drops the applied record of a destination the pack no longer ships. */
    void removeApplied(String id, String dest) throws IOException {
        List<String> lines = new ArrayList<>();
        for (String line : readLines(APPLIED)) {
            String[] fields = line.split("\t", -1);
            if (fields.length == 4 && fields[0].equals(id) && fields[2].equals(dest)) continue;
            lines.add(line);
        }
        writeLines(APPLIED, lines);
    }

    private File basePath(String id, String dest) throws Invalid {
        try {
            PackManifest.checkRelative(dest, "destination");
            PackManifest.checkRelative(id, "pack id");
        } catch (PackManifest.Invalid e) {
            throw new Invalid(e.getMessage());
        }
        return new File(new File(state, BASE), id + "/" + dest);
    }

    private List<String> readLines(String name) throws IOException {
        File file = new File(state, name);
        if (!file.exists()) return new ArrayList<>();
        List<String> lines = new ArrayList<>();
        for (String line : Files.readAllLines(file.toPath(), StandardCharsets.UTF_8)) {
            if (!line.isEmpty()) lines.add(line);
        }
        return lines;
    }

    private void writeLines(String name, List<String> lines) throws IOException {
        if (!state.isDirectory() && !state.mkdirs() && !state.isDirectory()) {
            throw new IOException("cannot create " + state);
        }
        Path temp = new File(state, name + ".tmp").toPath();
        StringBuilder body = new StringBuilder();
        for (String line : lines) body.append(line).append('\n');
        Files.write(temp, body.toString().getBytes(StandardCharsets.UTF_8));
        Files.move(temp, new File(state, name).toPath(),
            StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
    }
}

// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * config-packs.sources (tk-98547f): one line per pack, "<id> <owner/repo>
 * <asset-pattern>". No URL and no version lives in the code; the file is
 * installed by the ROM and the app resolves the latest release of each mirror
 * repository. {tag} and {id} in the pattern are replaced when the release is
 * read.
 */
final class PackSources {

    private static final Pattern ID = Pattern.compile("[a-z0-9][a-z0-9-]{0,31}");
    private static final Pattern REPO =
        Pattern.compile("[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*");
    private static final Pattern PATTERN = Pattern.compile("[A-Za-z0-9._+{}-]+");

    static final class Invalid extends Exception {
        private static final long serialVersionUID = 1L;
        Invalid(String message) { super(message); }
    }

    static final class Source {
        final String id;
        final String repo;
        final String assetPattern;

        Source(String id, String repo, String assetPattern) {
            this.id = id;
            this.repo = repo;
            this.assetPattern = assetPattern;
        }
    }

    private PackSources() { }

    static List<Source> parse(List<String> lines) throws Invalid {
        List<Source> sources = new ArrayList<>();
        Set<String> ids = new HashSet<>();
        int number = 0;
        for (String raw : lines) {
            number++;
            String line = raw.trim();
            if (line.isEmpty() || line.startsWith("#")) continue;
            String[] fields = line.split("\\s+");
            if (fields.length != 3) {
                throw new Invalid("line " + number + ": <id> <owner/repo> <asset-pattern> expected");
            }
            String id = fields[0];
            String repo = fields[1];
            String pattern = fields[2];
            if (!ID.matcher(id).matches()) {
                throw new Invalid("line " + number + ": invalid pack id " + id);
            }
            if (!REPO.matcher(repo).matches() || repo.contains("..")) {
                throw new Invalid("line " + number + ": invalid repository " + repo);
            }
            if (!PATTERN.matcher(pattern).matches() || !pattern.endsWith(".zip")
                    || !pattern.contains("{tag}")) {
                throw new Invalid("line " + number
                    + ": the asset pattern must name a {tag}.zip: " + pattern);
            }
            if (!ids.add(id)) throw new Invalid("line " + number + ": duplicate pack id " + id);
            sources.add(new Source(id, repo, pattern));
        }
        return sources;
    }
}

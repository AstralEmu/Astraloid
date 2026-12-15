// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * config-packs.sources (tk-99f2e6): one mirror repository per line,
 * "owner/repo". No pack id, no asset name, no URL and no version lives here or
 * in the code: the packs of a mirror are found by reading its releases (an
 * asset named "&lt;package id&gt;.zip" is the pack of that app).
 */
final class PackSources {

    private static final Pattern REPO =
        Pattern.compile("[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*");

    static final class Invalid extends Exception {
        private static final long serialVersionUID = 1L;
        Invalid(String message) { super(message); }
    }

    static final class Source {
        final String repo;

        Source(String repo) {
            this.repo = repo;
        }
    }

    private PackSources() { }

    static List<Source> parse(List<String> lines) throws Invalid {
        List<Source> sources = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        int number = 0;
        for (String raw : lines) {
            number++;
            String line = raw.trim();
            if (line.isEmpty() || line.startsWith("#")) continue;
            if (line.split("\\s+").length != 1) {
                throw new Invalid("line " + number + ": only an owner/repo mirror is expected");
            }
            if (!REPO.matcher(line).matches() || line.contains("..")) {
                throw new Invalid("line " + number + ": invalid repository " + line);
            }
            if (!seen.add(line)) throw new Invalid("line " + number + ": duplicate repository " + line);
            sources.add(new Source(line));
        }
        return sources;
    }
}

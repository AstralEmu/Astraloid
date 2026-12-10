// SPDX-License-Identifier: MPL-2.0

package org.astraloid.applist;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** The decisions of the app list, free of Android classes so the host can test them. */
final class Plan {
    /**
     * Largest encoded link in one intent. Two bytes per character in the binder
     * parcel, well under the 1 MiB transaction buffer.
     */
    static final int MAX_LINK_CHARS = 200_000;

    private static final Pattern VARIABLE = Pattern.compile("\\$([A-Za-z_][A-Za-z0-9_]*)");
    private static final Pattern RELEASE_URL =
            Pattern.compile("https://github\\.com/([\\w.-]+/[\\w.-]+)/releases/download/.+");

    private Plan() {}

    /** NAME=value lines of the pin file, with $NAME expanded as the shell does. */
    static Map<String, String> parsePin(String text) {
        Map<String, String> values = new HashMap<>();
        for (String line : text.split("\n")) {
            int equals = line.indexOf('=');
            if (line.startsWith("#") || equals <= 0) {
                continue;
            }
            Matcher m = VARIABLE.matcher(line.substring(equals + 1).trim());
            StringBuffer value = new StringBuffer();
            while (m.find()) {
                m.appendReplacement(value,
                        Matcher.quoteReplacement(values.getOrDefault(m.group(1), "")));
            }
            m.appendTail(value);
            values.put(line.substring(0, equals), value.toString());
        }
        return values;
    }

    /** GitHub "latest release" endpoint of the repository the pack was pinned from. */
    static String latestReleaseApi(String packUrl) {
        Matcher m = RELEASE_URL.matcher(packUrl == null ? "" : packUrl);
        if (!m.matches()) {
            throw new IllegalArgumentException("not a GitHub release asset: " + packUrl);
        }
        return "https://api.github.com/repos/" + m.group(1) + "/releases/latest";
    }

    /** The pinned asset name carried over to another release tag. */
    static String assetName(String pinnedAsset, String pinnedVersion, String tag) {
        return pinnedAsset.replace(pinnedVersion, tag);
    }

    /** Ids never handed to Obtainium: a changed or removed entry is not in this list. */
    static List<String> pending(List<String> ids, Set<String> offered) {
        List<String> pending = new ArrayList<>();
        for (String id : ids) {
            if (!offered.contains(id) && !pending.contains(id)) {
                pending.add(id);
            }
        }
        return pending;
    }

    /** How many leading entries fit in one link, given their encoded lengths. */
    static int batchSize(List<Integer> encodedLengths, int maxChars) {
        long total = 0;
        int count = 0;
        for (int length : encodedLengths) {
            // 3 characters for the encoded separator.
            total += length + 3;
            if (total > maxChars) {
                break;
            }
            count++;
        }
        if (count == 0 && !encodedLengths.isEmpty()) {
            throw new IllegalArgumentException("one entry is too large for an intent");
        }
        return count;
    }
}

// SPDX-License-Identifier: MPL-2.0

package org.astraloid.applist;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** Host test of the app list decisions, on the committed pin file. */
public final class PlanTest {
    private static void check(String label, Object got, Object want) {
        if (!want.equals(got)) {
            throw new AssertionError(label + ": expected " + want + ", got " + got);
        }
    }

    private static void refused(String label, Runnable action) {
        try {
            action.run();
        } catch (IllegalArgumentException expected) {
            return;
        }
        throw new AssertionError(label + ": accepted");
    }

    public static void main(String[] args) throws Exception {
        Map<String, String> pin = Plan.parsePin(Files.readString(Path.of(args[0])));
        String version = pin.get("PACK_VERSION");
        String asset = pin.get("PACK_ASSET");
        check("expanded URL", pin.get("PACK_URL").endsWith("/" + version + "/" + asset), true);
        check("latest release", Plan.latestReleaseApi(pin.get("PACK_URL")),
                "https://api.github.com/repos/RJNY/Obtainium-Emulation-Pack/releases/latest");
        check("next asset", Plan.assetName(asset, version, "v99.0.0"),
                "obtainium-emulation-pack-v99.0.0.json");
        refused("foreign host", () -> Plan.latestReleaseApi("https://example.invalid/pack.json"));
        refused("no URL", () -> Plan.latestReleaseApi(null));

        List<String> ids = List.of("a", "b", "b", "c");
        check("fresh ROM", Plan.pending(ids, Set.of()), List.of("a", "b", "c"));
        check("idempotent", Plan.pending(ids, Set.of("a", "b", "c")), List.of());
        // "b" removed or edited in Obtainium stays offered; only the new id comes.
        check("update", Plan.pending(List.of("a", "b", "d"), Set.of("a", "b", "c")), List.of("d"));

        check("all fit", Plan.batchSize(List.of(10, 10), 26), 2);
        check("split", Plan.batchSize(List.of(10, 10), 25), 1);
        check("empty", Plan.batchSize(List.of(), 25), 0);
        refused("oversized entry", () -> Plan.batchSize(List.of(30), 25));
        System.out.println("app list plan tests passed");
    }
}

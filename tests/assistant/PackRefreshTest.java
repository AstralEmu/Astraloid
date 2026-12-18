// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

/** A pack check started before the network is up runs again when it arrives. */
public final class PackRefreshTest {
    public static void main(String[] args) {
        PackRefresh offline = new PackRefresh();
        check(offline.start(), "the first pass starts");
        check(!offline.start(), "a second pass started beside the first");
        check(!offline.finish(true), "retried with no network event");
        check(offline.networkAvailable(), "a failed pass is not retried when the network comes up");

        PackRefresh midway = new PackRefresh();
        check(midway.start(), "start");
        check(!midway.networkAvailable(), "a running pass was doubled");
        check(midway.finish(true), "the network that came up during a failed pass is lost");

        PackRefresh online = new PackRefresh();
        check(online.start(), "start");
        check(!online.networkAvailable(), "a running pass was doubled");
        check(!online.finish(false), "a successful pass ran again");
        check(!online.networkAvailable(), "a network change re-ran a successful pass");
    }

    private static void check(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
    }
}

// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

/** A pack check runs alone, a failed one is only cleared by a success, and the
 *  VALIDATED network that a failed pass saw retries it at once (tk-211b50). */
public final class PackRefreshTest {
    public static void main(String[] args) {
        PackRefresh first = new PackRefresh();
        check(first.start(), "the first pass starts");
        check(!first.start(), "a second pass started beside the first");
        check(!first.failed(), "a running pass is read as failed");
        first.validated();
        first.end(true);
        check(!first.running(), "the ended pass still runs");
        check(first.failed(), "the skipped pass did not keep its failure");
        check(first.validatedDue(), "the validated network of the failed pass is lost");
        check(first.attempts() == 1, "the backoff did not count the failure");
        check(first.start(), "the pass does not claim again after a failure");
        check(!first.validatedDue(), "the spent transition was kept for the next pass");
        check(!first.failed(), "a claimed pass reads as failed");
        first.end(false);
        check(!first.failed(), "a success is read as failed");
        check(first.attempts() == 0, "a success did not reset the backoff");
        check(!first.validatedDue(), "a success waits for a retry");

        PackRefresh online = new PackRefresh();
        check(online.start(), "start");
        online.validated();
        online.end(false);
        check(!online.validatedDue(), "a transition retried a successful pass");
        check(!online.failed(), "a successful pass is marked for a retry");
    }

    private static void check(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
    }
}

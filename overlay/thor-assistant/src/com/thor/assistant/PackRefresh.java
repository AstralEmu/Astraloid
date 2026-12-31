// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

/** When a pack check runs: one pass at a time, a failed one stays marked until a
 *  check succeeds, the VALIDATED transition it saw retries it at once, and
 *  everything else is the bounded backoff of the caller (tk-211b50). */
final class PackRefresh {
    private boolean running;
    private boolean failed;
    private boolean validatedArrived;
    private int attempts;

    /** Claims the pass; false when one is already running. */
    synchronized boolean start() {
        if (running) return false;
        running = true;
        validatedArrived = false;
        return true;
    }

    synchronized boolean running() {
        return running;
    }

    /** The last pass failed and none runs: a retry is due (transition, backoff, tab open). */
    synchronized boolean failed() {
        return failed && !running;
    }

    /** Failed passes so far: the caller bounds its backoff with them. */
    synchronized int attempts() {
        return attempts;
    }

    /** A network validated while a pass runs: remembered for the end of the pass. */
    synchronized void validated() {
        validatedArrived = true;
    }

    /** True when the ended pass failed and a network validated during it. */
    synchronized boolean validatedDue() {
        return failed && !running && validatedArrived;
    }

    /** Ends the pass. Only a success clears the failure: a retry that could not
     *  run (stop, a fresh check holding the slot) still leaves the failure marked. */
    synchronized void end(boolean failure) {
        running = false;
        if (failure) {
            failed = true;
            attempts++;
        } else {
            failed = false;
            attempts = 0;
        }
    }
}

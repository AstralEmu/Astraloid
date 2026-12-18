// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

/** When a pack check runs: one pass at a time, and a failed one again once a
 *  network comes up (the service starts before the console is online). */
final class PackRefresh {
    private boolean running;
    private boolean failed;
    private boolean networkArrived;

    /** Claims the pass; false when one is already running. */
    synchronized boolean start() {
        if (running) return false;
        running = true;
        networkArrived = false;
        return true;
    }

    synchronized boolean running() {
        return running;
    }

    /** A network came up; true when the last pass failed and must run again now. */
    synchronized boolean networkAvailable() {
        if (running) {
            networkArrived = true;
            return false;
        }
        return failed;
    }

    /** Ends the pass; true when it failed although a network came up meanwhile. */
    synchronized boolean finish(boolean failure) {
        running = false;
        failed = failure;
        return failure && networkArrived;
    }
}

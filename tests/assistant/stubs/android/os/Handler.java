// SPDX-License-Identifier: MPL-2.0
package android.os;

import java.util.ArrayList;
import java.util.List;

public class Handler {
    /** The tasks the test fires by hand: the host has no clock that runs them. */
    public final List<Runnable> delayed = new ArrayList<>();
    public Handler(Looper looper) { }
    public boolean post(Runnable task) {
        task.run();
        return true;
    }

    public boolean postDelayed(Runnable task, long delayMs) {
        delayed.add(task);
        return true;
    }

    public void removeCallbacks(Runnable task) {
        delayed.remove(task);
    }
}

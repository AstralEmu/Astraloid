// SPDX-License-Identifier: MPL-2.0
// Unstable AIDL interface between Thor Assistant and the thor-inputd service.
// The daemon validates the caller's signature permission before every call.
package thor.input;

interface IThorInput {
    // eventPath is empty to discover the gamepad from its capabilities.
    // width and height are the raw panel size used for the virtual touchscreen.
    // client is a token owned by the caller process: the session is stopped when
    // that process dies.
    void start(IBinder client, @utf8InCpp String eventPath, int width, int height);
    // One mapping-protocol line per call, without the trailing newline.
    void sendLine(@utf8InCpp String line);
    void stop();
    boolean isRunning();
}

// SPDX-License-Identifier: MPL-2.0
package android.net;

public class ConnectivityManager {
    public static class NetworkCallback {
        public void onAvailable(Network network) { }
        public void onCapabilitiesChanged(Network network, NetworkCapabilities capabilities) { }
    }
    /** The last registered callback: the test plays the network coming up. */
    public NetworkCallback callback;
    public void registerDefaultNetworkCallback(NetworkCallback c) { callback = c; }
    public void unregisterNetworkCallback(NetworkCallback c) { callback = null; }
}

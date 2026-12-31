// SPDX-License-Identifier: MPL-2.0
package android.net;

/** Host stand-in for the transport capabilities; only validation is modelled. */
public class NetworkCapabilities {
    public static final int NET_CAPABILITY_VALIDATED = 1;
    private int capabilities;

    public void addCapability(int capability) { capabilities |= 1 << capability; }
    public boolean hasCapability(int capability) { return (capabilities & (1 << capability)) != 0; }
}

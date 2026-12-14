<!-- SPDX-License-Identifier: MPL-2.0 -->
# thor-input

Freestanding aarch64 helper that turns a physical gamepad into a virtual
gamepad plus optional keyboard, mouse and touchscreen events. The Thor daemon
owns configuration and process lifetime; this binary only executes the
mapping protocol.

## Build and test

    make -C overlay/input
    make -C tests/input check

`make -C overlay/input` cross-compiles with clang/lld for
`aarch64-linux-gnu` and links no C library. `tests/input/run.sh` compiles
the pure logic natively, checks the source for the removed vendor node, and
cross builds the binary when clang is available.

## Commands

- `thor-input pad [eventPath]` prints `name`, one
  `abs <code> <min> <max> <flat>` line per axis, then `ready`, and dumps
  events until EOF. Without a path it discovers the gamepad. An explicit path
  is opened as asked, so the command stays usable on any input node.
- `thor-input map [eventPath] <rawW> <rawH>` reads mapping commands on stdin
  and emits input events. Without a path it discovers the gamepad; an explicit
  path is used only when it scores as a gamepad, otherwise discovery runs.
- `thor-input touch <rawW> <rawH>` reads the touch protocol on stdin.

## Gamepad discovery (L8)

`discovery.c` enumerates `/dev/input` with `getdents64`, then scores each
`event*` node from `EVIOCGNAME`, `EVIOCGBIT(EV_KEY)` gamepad buttons
(0x130..0x13e) and at least two `EVIOCGBIT(EV_ABS)` axes. It rejects nodes
whose name contains `virtual`, `touchscreen` or `touch screen`. No event
number is assumed; `/dev/input/event9` is not referenced.

## Virtual gamepad (L9)

`gp_axis_plan()` copies every usable source axis code and its
`EVIOCGABS` range (minimum, maximum, fuzz, flat, resolution) to the virtual
gamepad, and `gp_create()` registers every source `EV_KEY` bit. The virtual
device therefore mirrors the source layout instead of a fixed list. This fixes
right-stick axes (ABS_RX/ABS_RY, codes 3/4) being swallowed when no mapping
entry claims them.

The device also carries the source identity: its `EVIOCGNAME` name and its
`EVIOCGID` `input_id` (bus, vendor, product, version), instead of the fixed
"Thor Virtual Gamepad" 0x5448:0x0002. Android, games and emulators key the
per-device layout, the auto-mapping and the saved controller profile on that
identity; a different one made a remap lose the rest of the controls. A remap
therefore acts as the built-in pad (owner decision, emulator compatibility).
`uinput` cannot set `uniq` or `phys`, so those two fields stay empty and
only the input-device descriptor differs from the source.

Pass-through follows the same rule: an entry claims an axis as a whole
(`a`, `m`, `s`) or one direction (`b`, `k`, `c`, `d` with a signed
half, `h` with a `p`/`n` trigger). A direction-limited entry absorbs only
its half; the opposite half and the centre still reach the virtual gamepad, so
remapping D-pad up does not swallow D-pad down. A whole-axis entry absorbs
every value, including the release.

Follow-up outside this repository (thor-module): the UI still assumes the
right stick is ABS_Z/ABS_RZ (codes 2/5) in `thor-ui/src/App.tsx` and
`thor-ui/src/components/mapping-keys.tsx`, and saved layouts may encode those
codes. They must move to ABS_RX/ABS_RY or be translated.

## Touch injection (L10)

The helper creates a virtual touchscreen through `/dev/uinput` only; the
vendor injection node `/dev/rstouch` and its coordinate transform are gone.
The device is vendor 0x5448 / product 0x0001. Android associates it with a
display through an IDC file installed by the daemon (for example
`Vendor_5448_Product_0001.idc` with `touch.displayId=local:<unique id>`).
Creating that file and choosing the display is integration work, not part of
this helper.

## Privileged daemon (L7)

The runtime path is now `thor-inputd`, a system_ext native service. It replaces
`su -c "thor-input map ..."`: Thor Assistant binds the unstable AIDL interface
`thor.input` and never spawns a process or touches `/dev/uinput`.

### Packaging

- `Android.bp` declares `aidl_interface thor_input_aidl` (unstable, C++ and
  Java backends) and `cc_binary thor-inputd` (`system_ext_specific`,
  `init_rc`). The service links `thor_input_aidl-cpp`.
- `thor-inputd.rc` runs it as `user nobody`, `group input uhid`, with an empty
  `capabilities` line (all capabilities dropped) and
  `interface aidl thor.input`.
- `product.mk` in this directory adds `thor-inputd` to `PRODUCT_PACKAGES`.
  It is a fragment: `overlay/product.mk` must inherit it with
  `$(call inherit-product-if-exists, vendor/extra/input/product.mk)`.
  That one line is the only wiring left outside this directory.
- `overlay/BoardConfigExtra.mk` adds `vendor/extra/sepolicy` to
  `SYSTEM_EXT_PRIVATE_SEPOLICY_DIRS`. `thor_input.te`, `file_contexts` and
  `service_contexts` define the `thor_input` domain, the
  `thor_input_exec` file label and the `thor_input_service` service label.

### Security model

- The daemon is unprivileged: `nobody`, groups `input` and `uhid`, no
  capabilities. SELinux grants only read/ioctl on `input_device`,
  read/write/ioctl on `uhid_device`, `permission_service` lookup and its own
  service publication.
- Every AIDL transaction calls `android::checkPermission()` with the calling
  pid/uid for `com.thor.assistant.permission.CONTROL_INPUT` (signature). The
  SELinux label only gates service discovery; it is not the authorization.
- `start()` accepts an empty path (capability discovery, no hardcoded event
  number) or `/dev/input/eventN` and nothing else. Dimensions are bounded to
  1..32768. `sendLine()` accepts one non-empty line of at most 512 bytes with
  no newline, carriage return or NUL, and the queue is bounded.
- The daemon never reads `/data/adb`, never invokes `su`, and never opens a
  caller-supplied path other than a validated event node.

### Virtual keyboard and the touch keyboard

An alphabetic uinput device is a hardware keyboard to Android: the
configuration becomes `qwerty`
(`DisplayContent#computeScreenConfiguration`) and the touch keyboard is hidden
(`InputMethodService#onEvaluateInputViewShown`). Therefore:

- the daemon creates `Thor Virtual Keyboard` only while the loaded layout has a
  `k` entry, and removes it 200 ms after the last one is gone (a reload is
  sent line by line) or at once when the session stops;
- while such a layout is loaded, Thor Assistant sets
  `Settings.Secure.show_ime_with_hard_keyboard` to 1 (`ImeOverride`), then
  restores the user's value, also at its next start after a crash. A value the
  user changed in between is kept.

The other virtual devices stay for the whole session: the touchscreen, gamepad
and mouse are not alphabetic keyboards, so they do not change that part of the
configuration.

### Client death

`start()` takes a binder token owned by the caller. The daemon links a death
recipient to it and stops the session when the caller process dies.

### Client change (ThorMappingEngine.java, not applied here)

`overlay/thor-assistant` still contains the `su` engine. The exact change is:

1. In `AndroidManifest.xml`, request the permission the app already declares:

       <uses-permission android:name="com.thor.assistant.permission.CONTROL_INPUT" />

2. In `overlay/thor-assistant/Android.bp`, add the generated Java backend to
   the `android_app`:

       static_libs: ["thor_input_aidl-java"],

3. In `ThorMappingEngine.java`, replace the process plumbing with the binder
   proxy. Remove the `BINARY` and `PAD_PATH` constants, the `Process` and
   `PrintWriter` fields, `lastStartTime`, the `ProcessBuilder` block and the
   `thor-mapping-drain` thread (including its restart logic); the daemon now
   reconnects the gamepad itself.

       import android.os.IBinder;
       import android.os.RemoteException;
       import android.os.ServiceManager;

       import thor.input.IThorInput;

       private IThorInput input;

       public ThorMappingEngine(Context ctx) {
           this.context = ctx;
           startService();
       }

       private synchronized void startService() {
           IBinder binder = null;
           for (int i = 0; i < 30 && binder == null; i++) {
               binder = ServiceManager.getService("thor.input");
               if (binder == null) {
                   try { Thread.sleep(100); }
                   catch (InterruptedException e) {
                       Thread.currentThread().interrupt();
                       break;
                   }
               }
           }
           if (binder == null) {
               Log.e(TAG, "thor.input is not published");
               return;
           }
           input = IThorInput.Stub.asInterface(binder);
           try {
               input.start(clientToken, "", RAW_W, RAW_H);  // empty path: discovery
               input.sendLine("t 0 0 0 " + RAW_W + " " + RAW_H);
           } catch (RemoteException first) {
               // A session left by a previous app process: replace it once.
               try {
                   input.stop();
                   input.start(clientToken, "", RAW_W, RAW_H);
                   input.sendLine("t 0 0 0 " + RAW_W + " " + RAW_H);
               } catch (RemoteException second) {
                   Log.e(TAG, "cannot start the input session", second);
                   try { input.stop(); } catch (RemoteException ignored) {}
                   input = null;
               }
           }
       }

       private synchronized void send(String cmd) {
           if (input == null) return;
           try { input.sendLine(cmd); }
           catch (RemoteException e) { Log.w(TAG, "sendLine failed", e); }
       }

       private synchronized void sendBatch(String batch) {
           if (input == null) return;
           for (String line : batch.split("\n")) {
               if (!line.isEmpty()) send(line);
           }
       }

       public synchronized void shutdown() {
           if (input != null) {
               try { input.stop(); }
               catch (RemoteException e) { Log.w(TAG, "stop failed", e); }
               input = null;
           }
           grabActive = false;
       }

       public synchronized boolean isRunning() {
           if (input == null) return false;
           try { return input.isRunning(); }
           catch (RemoteException e) { return false; }
       }

   `reloadCurrentPkg()` and the layout callers are unchanged: they already go
   through `send()` and `sendBatch()`. The per-game profile is applied over
   the selected controller style by `LayoutMerge`: the per-game entry wins for
   the source it drives and the style fills the rest. Before that, a non-default
   style returned early and hid the saved per-game remap. One exception:
   `suspendForEdit()` must clear the entries before releasing the grab, because
   each line is now a separate transaction:

       public synchronized void suspendForEdit() {
           sendBatch("l\ng 0\n");
           grabActive = false;
       }

   With the old `g 0\nl\n` order, an event read between the two calls could
   still fire a stale mapping.

Known limitation: a signature permission is granted to any app signed with the
platform certificate that requests it; the daemon does not pin the caller
package. If the platform key is shared with apps that must not control input,
add a package/UID allowlist to `start()`.

Residual: no ROM build was run, so the SELinux policy and init rc are checked
against the AOSP conventions but not compiled by `checkpolicy`.

### Diagnostic helper

`thor-input.c` remains the freestanding reference and test target. No product
fragment installs it; it is not a runtime dependency of the daemon.

### Build status

No ROM or Soong build was run for this change: a build was already running and
the source tree is read-only in this worktree. Verified here: the host engine
and daemon-policy tests, a real AIDL compile for both backends, and a
`clang++ -fsyntax-only` pass of `thor-inputd.cpp` against the AOSP binder,
log and utils headers.

## License

MPL-2.0.

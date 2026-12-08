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

## License

MPL-2.0.

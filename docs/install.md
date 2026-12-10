# Install Astraloid on the AYN Thor

Astraloid is an unofficial LineageOS-based ROM. This guide follows the LineageOS
installation guide of the Thor (codename `odin2thor`) and says where Astraloid
differs or where a step is not proven.

Nothing in this guide was run on a Thor: no Astraloid ROM was built or flashed
while it was written (a CI ROM run was in progress, and sync/build were
forbidden for this change). Every step comes from the sources below. Anything
marked **Unverified** has no source for this device or this ROM and must be
checked by you before you rely on it.

## Sources

- LineageOS install guide, as published at
  <https://wiki.lineageos.org/devices/odin2thor/install/> and update guide
  <https://wiki.lineageos.org/devices/odin2thor/update/>. The rendered pages
  answered HTTP 403 to the tool used here, so the text was taken from the
  source of the same wiki, which generates those pages:
  - device data: <https://raw.githubusercontent.com/LineageOS/lineage_wiki/main/_data/devices/odin2thor.yml>
  - install page: <https://raw.githubusercontent.com/LineageOS/lineage_wiki/main/_includes/templates/device_install.md>
  - recovery step: <https://raw.githubusercontent.com/LineageOS/lineage_wiki/main/_includes/templates/recovery_install_fastboot_generic.md>
  - extra partitions: <https://raw.githubusercontent.com/LineageOS/lineage_wiki/main/_includes/templates/device_specific/before_recovery_install_boot_stack.md>
  - firmware requirement: <https://raw.githubusercontent.com/LineageOS/lineage_wiki/main/_includes/templates/device_specific/before_install_needs_specific_android_fw.md>
  - update page: <https://raw.githubusercontent.com/LineageOS/lineage_wiki/main/_includes/templates/device_update.md>
- This repository, quoted as `file:line`.

The wiki describes official LineageOS builds. Astraloid is not an official build
and is not affiliated with LineageOS or AYN (`README.md:3-4`).

## Before you start

From the LineageOS guide for the Thor:

1. Read the whole guide once before you follow it. Do not continue after a step fails.
2. Your computer needs `adb` and `fastboot`.
3. Enable USB debugging on the console.
4. The model must be exactly `Thor` (`models` in `odin2thor.yml`).
5. Boot the stock OS at least once and check every function.
6. Remove all Google accounts from the console (factory reset protection).
7. Firmware: the Thor needs the firmware of an **Android 13** stock version before
   the install (`before_install: needs_specific_android_fw, version '13'`). If
   several updates of that version exist, use the latest. Check the Android
   version, not the vendor OS version. The wiki says that having another custom
   ROM installed does not prove this requirement is met, and that returning to
   the stock OS is the safe way when unsure. A wrong firmware may cause a failed
   install, crashes, or permanent damage.
8. Installing is at your own risk: no warranty.

## Get the ROM

Astraloid has no download channel yet: the OTA channel and signing are not done
(`README.md:78-80`). Build it with `./astraloid` (`README.md:7`) or take the
`rom` artifact of a CI run: it holds the `lineage-*.zip`, `build-info.txt`,
`SHA256SUMS` and `manifest-synced.xml` (`.github/workflows/build.yml:99-108`).
The ROM is built with `bacon` (`scripts/in-container.sh:95`) for the device
`odin2thor` (`scripts/lib.sh:149`). Check the zip against `SHA256SUMS`
before flashing.

The images `boot.img`, `dtbo.img`, `vbmeta.img`, `vendor_boot.img` and
`recovery.img` used below are normally in the build output directory
`out/target/product/odin2thor` of the tree (`.github/workflows/build.yml:86`
names that directory). **Unverified**: the CI workflow uploads only the zip
(`.github/workflows/build.yml:99`), and that these five images are produced by
this build was not checked.

Builds are signed with the public AOSP test keys, for development only
(`README.md:24`).

## Unlock the bootloader

The LineageOS guide for the Thor requires an unlocked bootloader
(`install_method: fastboot_unlocked`) and **does not describe how to unlock
it**: the page jumps straight to flashing. No unlock command or menu is given by
this repository either. **Unverified**: how to unlock the Thor bootloader. Use the
vendor's own instructions. Unlocking wipes the console; do it before you put any
data on it.

## Flash the recovery

Source: `before_recovery_install.md` (boot stack) and
`recovery_install_fastboot_generic.md` in the LineageOS wiki.

The Thor needs four extra partitions flashed for the recovery to work
(`before_recovery_install: boot_stack, partitions boot, dtbo, vbmeta,
vendor_boot`).

1. Connect the powered-off console to the computer by USB.
2. Boot the bootloader: with the device powered off, hold
   <kbd>Volume Down</kbd> + <kbd>Power</kbd> (`download_boot`). Alternatively,
   with the system running and USB debugging on: `adb -d reboot bootloader`.
3. Flash the four images:

       fastboot flash boot boot.img
       fastboot flash dtbo dtbo.img
       fastboot flash vbmeta vbmeta.img
       fastboot flash vendor_boot vendor_boot.img

4. Reboot to the bootloader mode:

       fastboot reboot bootloader

5. Flash the recovery (partition name `recovery`, `recovery_partition_name`):

       fastboot flash recovery recovery.img

6. Do not boot the existing OS: it would overwrite the recovery. Reboot into the
   recovery: hold <kbd>Volume Down</kbd> + <kbd>Power</kbd> and, in the menu,
   select *Recovery Mode* (`recovery_boot`). The wiki's reboot snippet for this
   device (`recovery_reboot: fastboot_menu`) names the same menu entry
   `Recovery`: use the volume keys to move and the power key to select.
7. The recovery should show the LineageOS logo. If it does not, you booted the
   wrong recovery: start this section again.

If `fastboot flash` reports `No such file or directory`, give the full path of
the image. If `fastboot devices` lists nothing, check the USB cable and port (a
USB Type-A 2.0 port or a hub is advised by the wiki); on Linux, `no permissions`
means fastboot needs more rights.

## Install the ROM (sideload)

Source: `device_install.md`, section "Installing LineageOS from recovery". The
Thor is an A/B device with the stock (non-TWRP) recovery.

1. In the recovery (see above), select *Factory Reset*, then
   *Format data / factory reset*, and continue. This removes encryption and
   deletes everything in the internal storage.
2. Return to the main menu.
3. Select *Apply update*, then *Apply from ADB*.
4. On the computer:

       adb -d sideload /path/to/lineage-zip

   Do not reboot to the system yet. adb may stop at 47% and print
   `adb: failed to read command: Success` (or `No error`, or
   `Undefined error: 0`) even when the install worked.
5. When the recovery says a reboot to recovery is required to install add-ons,
   select *No* if you install no add-on (the wiki: select *Yes* only to add
   packages). This guide installs no add-on.

The recovery may report that signature verification failed. For official builds
the wiki says this means a corrupted or non-official image. **Unverified**:
whether the recovery of an Astraloid build accepts a zip signed with the test
keys (`README.md:24`).

## First boot

Click the back arrow at the top left of the recovery screen, then
*Reboot system now*. The wiki says the first boot usually takes no more than 15
minutes; if it takes longer a step was probably missed. **Unverified**: the first
boot time and behaviour of Astraloid on a Thor: no image was run on a device.

## Update

The wiki advises the Updater app: *Settings*, *System*, *Updater*, the refresh
icon at the top right, *Download*, then *Install* and the *Reboot* button
(A/B device). **Unverified** for Astraloid: it has no OTA channel yet
(`README.md:78-80`), so the Updater has nothing to list.

The wiki's second method pushes a zip from the computer (Linux or macOS):

1. In *Settings*, *System*, *Developer options*, enable *Rooted debugging*
   (the build variant is `userdebug` by default, `astraloid:100`).
2. `adb -d root`
3. `wget https://raw.githubusercontent.com/LineageOS/android_packages_apps_Updater/lineage-24.0/push-update.sh && chmod +x push-update.sh`
   (`lineage-24.0` is the branch of the Thor, `current_branch: 24.0`).
4. `./push-update.sh /path/to/zip`
5. In *Settings*, *System*, *Updater*, click *Install*, then *Reboot* when it
   finishes.

**Unverified**: this method on an Astraloid build. For A/B devices the wiki
states that add-ons are only backed up by the Updater app or this script, not
by a recovery sideload.

For development, a single module can be pushed to a connected console without a
full update: see `docs/dev-loop.md`.

## Backup

The LineageOS guide for the Thor describes no backup. The install step *Format
data / factory reset* deletes the internal storage (see "Install the ROM"):
copy your files off the console first.

Back up with [bkerler/edl](https://github.com/bkerler/edl). It reads the
partitions in the Qualcomm emergency download mode (EDL), with the programmer
`xbl_s_devprg_ns.melf` of AYN's factory package:

    edl rl thor-backup --memory=ufs --genxml --skip=userdata --loader=xbl_s_devprg_ns.melf

`--genxml` writes the `rawprogram` XML files next to the images. The result
holds data unique to your console: keep it private.

If the console no longer reaches fastboot, only the Qualcomm emergency download
mode (EDL) is left, with a factory package from AYN (programmer
`xbl_s_devprg_ns.melf` and the `rawprogram` XML files,
[user report](https://mitanyan98.hatenablog.com/entry/2026/07/10/044006)). No
public official download for the Thor was found: ask AYN for it.

This command was run on a Thor with the programmer of the factory package
`Thor_20260112`. The first run crashed while parsing the programmer's answer; a
second run, with the programmer already loaded, worked. The `gpt_main` and
`gpt_backup` files came out truncated: read them again with
`edl rs <first sector> <count> <file> --lun=<n>` (6 sectors from 0, and the
last 5 of each LUN).

The factory package overwrites `persist` (calibrations: keep your copy) and
erases `devinfo`, which holds the bootloader lock state.

The factory package was flashed from Linux with
[qdl](https://github.com/linux-msm/qdl), from the extracted directory, with the
console in emergency mode (this erases all data); it then booted AYN's stock
system:

    qdl --storage=ufs xbl_s_devprg_ns.melf rawprogram*.xml patch*.xml

The bootloader was still unlocked after the factory flash (`devinfo` of a backup
taken afterwards). That flash also replaces `persist`, so the console reports
uncalibrated joysticks until the saved copy is written back:

    edl w persist <backup>/lun0/persist.bin --lun=0 --memory=ufs --loader=xbl_s_devprg_ns.melf

To flash a whole backup back with `qdl`, remove the `userdata` and `secdata`
entries from its `rawprogram` files first (`qdl` refuses to write the
`secdata` fuse partition).

**Unverified**: flashing a whole backup back (only its dry run).

## Known limits

- Never run on a device: no Astraloid image was flashed or booted by this
  project's documentation work. The feature documents list what each change
  left unverified: `docs/hardware.md:188`, `docs/dev-loop.md:106`,
  `docs/apps.md:146`, `docs/defaults.md:97`, `docs/pixel-shift.md:126`.
- Development signing keys (`README.md:24`); no OTA channel and no release
  yet (`README.md:78-80`).
- Bootloader unlock and the build images are not sourced; restoring a backup
  is untested (see above).
- The wiki's "What next" section: relocking the bootloader is covered by the
  LineageOS FAQ (<https://wiki.lineageos.org/faq#canshould-i-relock-my-bootloader>);
  do not uninstall system apps; rooting is not supported; apps may refuse to
  run on a device that fails integrity checks (the "Device integrity" item of
  the device page quirks).
- Get help for the LineageOS side of this guide: the LineageOS subreddit,
  Discord, or #LineageOS on Libera.Chat (links in the wiki install page).
  Astraloid is not supported by LineageOS.

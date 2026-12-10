# Performance governor

Port of the "dynamic performance governor" of the old module
(`module/service.sh:98-342` of thor-module), kept as it behaved so that it can
be improved from a known base. `astraloid-perfd` (`overlay/performance`) is a
vendor binary started by init.

Paths starting with `overlay/` or `tests/` are in this repository; `service.sh`
is the old module; the others are in the synced tree.

## Behaviour

| Step | Old module | Port (`overlay/performance/governor.c`) |
| --- | --- | --- |
| Clear the perf-hal request lists (`msm_performance` `cpu_min_freq`, `cpu_max_freq`) at start and every 100 ticks, then rewrite the CPU ceilings | `service.sh:114-135,197-214` | `release_locks`, start of `gov_tick` |
| GPU devfreq governor `msm-adreno-tz` | `service.sh:162-163` | `gov_init` |
| Start on `schedutil`, floors at the minimum, ceilings at the maximum, GPU on its slowest level | `service.sh:165-181` | `gov_init` |
| Every 300 ms: demand = max(CPU load, GPU load); instant rise, 12% decay | `service.sh:216-273` | `gov_tick`, `smooth` |
| Transition hold: 20 ticks of 1% bleed when demand >= 60 collapses to <= 35 | `service.sh:243-269` | `smooth` |
| Dead zone: nothing is written while demand moved by less than 3 | `service.sh:275-279` | `gov_tick` |
| `walt` after 2 evaluated ticks at >= 50, `schedutil` after 10 below 35 | `service.sh:293-316` | `switch_governor` |
| CPU floor interpolated per cluster; the fastest cluster also follows its own core load | `service.sh:281-287,318-325` | `gov_tick` |
| GPU floor written to `min_pwrlevel` and `devfreq/min_freq` when the level changes | `service.sh:289-291,327-340` | `gov_tick`, `set_gpu_level` |

The old hardcoded values are read at run time: the clusters and their CPUs from
`cpufreq/policy*` (the ceiling is the highest of `cpuinfo_max_freq` and the
available and boost lists), the CPU count from `cpu/present`, the GPU from the
`/sys/class/kgsl` entry that has `min_pwrlevel`, and its levels from
`gpu_available_frequencies`. A missing node is logged once (tag
`astraloid-perfd`) and the rest keeps working.

The port was compared once with the original shell block: both ran over the same
random load traces (3 seeds of 3000 ticks, Thor layout, fake sysfs) and the
governor, floors, ceilings, GPU nodes and request lists were identical after
every tick. That comparison needs the thor-module checkout, so it is not part of
`tests/`.

## Quirks kept from the old module

To be looked at when the governor is improved:

- With a perfectly steady demand the dead zone also stops the governor counter,
  so `walt` is not engaged until the demand moves again
  (`tests/performance/test_governor.c`, `governor_hysteresis`).
- A comment of the old code says the GPU floor is written every tick to beat the
  perf-hal, which reverts `min_pwrlevel` about every 6 s; the code writes only
  on a level change (`service.sh:331`). The code is what was ported.

## Other kernel settings of that block

| Setting | Status |
| --- | --- |
| `vm.swappiness=0` (`service.sh:140-149`) | Already set by `overlay/defaults` (`docs/defaults.md`); not written twice. |
| `workqueue.power_efficient=N` (`service.sh:137-138`) | Not ported, nothing to do. The built kernel has `# CONFIG_WQ_POWER_EFFICIENT_DEFAULT is not set` (`out/target/product/odin2thor/obj/KERNEL_OBJ/.config:570`) and the board command line does not set it, so the value is already N. The parameter is also read-only at run time (`kernel/ayn/qcs8550/kernel/workqueue.c:314`, mode 0444). |

The workqueue row depends on the kernel configuration: if a later kernel enables
`CONFIG_WQ_POWER_EFFICIENT_DEFAULT`, the lever is `workqueue.power_efficient=n`
on the kernel command line.

## Service and policy

- `overlay/performance/astraloid-perfd.rc` starts the daemon on
  `sys.boot_completed=1` once `kernel-post-boot` has stopped
  (`vendor/ayn/qcs8550-common/proprietary/vendor/etc/init/hw/init.qti.kernel.rc:153`),
  because the vendor post-boot script sets governors itself
  (`vendor/.../bin/init.kernel.post_boot-kalama_3_2_1.sh:108`).
- It runs as root because the nodes are owned by root, with an empty
  `capabilities` line: no Linux capability.
- It is a vendor binary with vendor policy
  (`overlay/sepolicy/vendor/`, added through `BOARD_VENDOR_SEPOLICY_DIRS`):
  `vendor_sysfs_kgsl` and `vendor_sysfs_msm_perf` are vendor types
  (`device/qcom/sepolicy_vndr/sm8550/generic/vendor/common/file.te:77,86`).
- The `astraloid_perfd` domain writes only `sysfs_devices_system_cpu`,
  `vendor_sysfs_kgsl` and `vendor_sysfs_msm_perf` files and reads `proc_stat`.
  The first two types are wider than the nodes used (they cover every file of
  the CPU and GPU subtrees).

## Checks

`bash tests/test.sh` runs `tests/performance/test.sh`: the control loop on a fake
sysfs, then the packaging contract.

With the tools of the synced tree: the expanded policy compiles with
`checkpolicy`, links with `secilc` against the built platform, system_ext,
product and vendor policies with neverallow checks on, `checkfc` accepts the file
context, `host_init_verifier` accepts the rc file, and `governor.c` and
`main.c` compile with the tree clang for `aarch64-linux-android35` under
`-Wall -Wextra -Werror`.

## Unverified on device

No ROM was built and no console was used.

- Soong build of `astraloid-perfd` and its link with `liblog`.
- Service start, domain transition and absence of SELinux denials, in particular
  the labels of the GPU nodes behind the `/sys/class/kgsl` links.
- That `msm_performance` is loaded: the module is built, but it is not listed in
  `vendor_dlkm/lib/modules/modules.load`. Without it there is no request list to
  clear and the daemon logs the two missing nodes.
- That the `walt` governor is available, and the content of
  `gpu_available_frequencies`, `related_cpus` and `cpu/present` on the Thor.
- Whether another service (perf-hal, power HAL, thermal engine) overwrites the
  floors, and how often.
- Performance, temperature and battery effect.

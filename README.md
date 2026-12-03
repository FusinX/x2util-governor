# x2util-governor

`x2util` is a scheduler-driven CPUFreq governor for Qualcomm SM8150 devices,
including the Snapdragon 855+ Realme X2 Pro. It is forked from the Linux 4.14
CAF `schedutil` implementation and includes a small kernel wiring patch and an
integration helper.

**Kernel requirement:** `x2util` requires a Qualcomm CAF/WALT-based Linux 4.14
kernel tree, such as an SM8150 vendor kernel. It directly uses CAF/WALT
scheduler structures, functions, and tracepoints, so it is not a drop-in build
for vanilla mainline Linux 4.14.

## Changes & Improvements vs. Stock `schedutil`

| Area | Stock `schedutil` | `x2util` |
| --- | --- | --- |
| Utilization margin | Uses the fixed 1.25x (`util + util/4`) headroom. | Replaces it with per-policy `margin_pct` (100–200%), allowing different margins per cluster. |
| Asymmetric rate limiting | CAF versions may expose separate up/down delays; behavior and initialization vary by tree. | Exposes independent per-policy `up_rate_limit_us` and `down_rate_limit_us`; initializes `min_rate_limit_ns` at start, clears `cached_raw_freq` when rate-limited, and lets forced updates bypass down-move rate limiting. |
| I/O-wait boost | Can let the boost component scale toward `policy->cpuinfo.max_freq`. | When `hispeed_freq` is nonzero, clamps the boost utilization to that frequency while keeping `iowait_boost_max` intact. |
| WALT and hispeed | WALT behavior depends on the CAF kernel version and its scheduler configuration. | Retains CAF/WALT cycle tracking, `hispeed_freq`, and `hispeed_load`; computes hispeed utilization using `margin_pct` and supports optional predictive-load (`pl`) adjustment. |
| OSM fast switch | Uses the generic CPUFreq fast-switch API when supported, with a slow-switch worker otherwise. | Retains that scheduler-context fast-switch path for drivers such as Qualcomm `qcom-cpufreq-hw`; falls back to a bound `SCHED_FIFO` kthread when fast switch is unavailable. |

These are implementation differences, not a guarantee of higher benchmark
scores. Driver capabilities, scheduler configuration, thermal limits, and
frequency tables all affect the result.

## Sysfs Tunables

Tunables are exposed per policy, typically under
`/sys/devices/system/cpu/cpufreq/policyN/x2util/`.

| Tunable | Range | Default | Description |
| --- | --- | --- | --- |
| `up_rate_limit_us` | 0–1000000 | Policy transition delay | Minimum interval between upward frequency changes, in microseconds; values above 1 second are rejected. |
| `down_rate_limit_us` | 0–1000000 | Policy transition delay | Minimum interval between downward frequency changes, in microseconds; values above 1 second are rejected. |
| `margin_pct` | 100–200 | 125 | Utilization headroom multiplier; 100 applies no extra margin. |
| `hispeed_freq` | 0 or greater | 0 (disabled) | Hispeed frequency in kHz; also caps iowait-boost utilization when nonzero. |
| `hispeed_load` | 0–100 | 90 | Load threshold used for the WALT hispeed adjustment. |
| `iowait_boost_enable` | 0 or 1 | 1 | Enables or disables scheduler iowait boost. |
| `pl` | 0 or 1 | 0 | Enables or disables WALT predictive load (PL) utilization adjustment. |

Invalid `margin_pct` and `hispeed_load` values are rejected. The `pl` setting
only affects the WALT predictive-load adjustment when the kernel's WALT
utilization path is active.

The effective hispeed utilization is
`max * hispeed_freq * 100 / (cpuinfo_max_freq * margin_pct)`, preserving the
hispeed request across margin changes. I/O-wait boost is clamped in utilization
space to `hispeed_freq`; with a margin multiplier, the resulting effective
ceiling can be `hispeed_freq * margin_pct / 100`.

## How to Install

### Prerequisites

- A CAF/WALT-based Linux 4.14 kernel tree; SM8150 is the primary target.
- A working ARM64 Clang or GCC toolchain and the normal build dependencies for
  the target kernel.
- Root access or an AnyKernel3-style ramdisk installer is optional and only
  needed to install/apply boot-time tunables on the device.

### Step 1 — Integrate into the kernel tree

From this repository, the automated helper supports both Git kernel trees and
plain kernel source tarballs:

```sh
./scripts/integrate.sh /path/to/kernel/source
```

The helper also supports:

```sh
./scripts/integrate.sh --dry-run /path/to/kernel/source
./scripts/integrate.sh --strict /path/to/kernel/source
./scripts/integrate.sh --verify-config /path/to/out \
  /path/to/kernel/source
```

It detects already-integrated trees and applies the patch with zero-fuzz
matching. Patch failures leave the tree unchanged. `--strict` makes missing
preflight CAF/WALT symbols fatal, and `--verify-config` requires both
`CONFIG_CPU_FREQ_GOV_X2UTIL=y` and
`CONFIG_CPU_FREQ_DEFAULT_GOV_X2UTIL=y` in `OUT_DIR/.config`.

For manual integration, copy the governor source and apply the wiring patch:

```sh
cp /path/to/x2util-governor/kernel/sched/cpufreq_x2util.c \
  /path/to/kernel/source/kernel/sched/
cd /path/to/kernel/source
patch -p1 -F0 \
  -i /path/to/x2util-governor/patches/0001-cpufreq-wire-x2util-governor.patch
```

Review the patch output and resolve any context differences before building.

### Step 2 — Enable it in the kernel configuration

Merge the supplied fragment from the kernel tree:

```sh
cd /path/to/kernel/source
scripts/kconfig/merge_config.sh -m .config \
  /path/to/x2util-governor/configs/x2util.config
make olddefconfig
```

For an out-of-tree build, use:

```sh
scripts/kconfig/merge_config.sh -O out -m out/.config \
  /path/to/x2util-governor/configs/x2util.config
make O=out olddefconfig
```

The persistent route for a release build is to add the two
`CONFIG_CPU_FREQ_GOV_X2UTIL=y` and
`CONFIG_CPU_FREQ_DEFAULT_GOV_X2UTIL=y` options to the device defconfig.

Alternatively, enable `CONFIG_CPU_FREQ_GOV_X2UTIL=y` and
`CONFIG_CPU_FREQ_DEFAULT_GOV_X2UTIL=y` in `menuconfig` or the device defconfig.
The fragment disables `CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL`; the selected
default governor must remain consistent with the kernel's Kconfig choice.

### Step 3 — Build and flash

Build the kernel using the target tree's normal ARM64 build instructions and
toolchain configuration. Package the resulting boot image with AnyKernel3 or
the device's usual boot-image process, then flash it using the established
device workflow. Keep a recoverable boot image available.

### Step 4 — Apply SM8150 boot tunables (optional)

The supplied Android init fragment applies the example values after boot. Add
`init/init.x2util.rc` to the vendor init import path, for example as
`/vendor/etc/init/init.x2util.rc`, or port its `write` commands into an
AnyKernel3 ramdisk script. Confirm the target ROM imports the file and that
the policy numbers and frequencies match the device before installing it.

### Step 5 — Verify on the device

After boot, use ADB to check the governor on all three example policies:

```sh
adb shell 'for p in 0 4 7; do
  printf "policy%s: " "$p"
  cat "/sys/devices/system/cpu/cpufreq/policy${p}/scaling_governor"
done'
```

Read the governor tunables to confirm that sysfs is available and the init
values were applied:

```sh
adb shell cat /sys/devices/system/cpu/cpufreq/policy0/x2util/margin_pct
adb shell cat /sys/devices/system/cpu/cpufreq/policy4/x2util/hispeed_freq
adb shell cat /sys/devices/system/cpu/cpufreq/policy7/x2util/iowait_boost_enable
```

The expected governor name is `x2util`. If a policy path or tunable is missing,
check the kernel config, driver policy layout, and init logs.

**Before you rely on this:** vendor post-boot scripts or the performance HAL
can rewrite the scaling governor or tunables after `sys.boot_completed`. HAL
writes to `schedutil/` nodes will not find the tunables under `x2util/`; confirm
the target ROM's startup scripts do not override the governor. Diff the target
tree's `cpufreq_schedutil.c` against this governor to identify OEM hooks that
must be ported or deliberately omitted. Confirm the target
`cpufreq_driver_fast_switch()` implementation records CPUFreq transition
statistics where required.

## Performance & Efficiency on the Realme X2 Pro

The values in `init/init.x2util.rc` are a balanced starting profile for the
Realme X2 Pro's 90 Hz display and SM8150 4+3+1 topology: four Silver cores
(`policy0`), three Gold cores (`policy4`), and one Prime core (`policy7`, up to
2.96 GHz). A 90 Hz display has about 11.1 ms per refresh, so short upward
delays can help the governor respond within a frame interval; they do not
guarantee that every frequency transition completes within that interval.

<!-- x2util-profile:start -->
| Cluster / policy | Up / down delay | Margin | Hispeed frequency / load | I/O-wait boost |
| --- | --- | --- | --- | --- |
| Silver / `policy0` | 500 / 20000 µs | 112% | 1209600 kHz / 90% | Enabled |
| Gold / `policy4` | 500 / 10000 µs | 122% | 1612800 kHz / 85% | Enabled |
| Prime / `policy7` | 1000 / 5000 µs | 125% | 1804800 kHz / 90% | Disabled |
<!-- x2util-profile:end -->

The short Silver and Gold upward delays are intended to improve responsiveness
during scrolling and app launches, while their longer downward delays can avoid
rapid frequency drop-offs between bursts. The lower Silver margin is intended
to avoid unnecessary headroom on lighter work; Gold and Prime retain larger
margins for heavier foreground loads.

The X2 Pro's UFS 3.0 storage can generate I/O-wait boosts during storage-heavy
work. Capping the boost component at `hispeed_freq`, and disabling that boost
on `policy7`, can limit boost-driven frequency requests on the Prime policy.
It is not a hard frequency cap: ordinary utilization can still request higher
frequencies, and actual thermal or power behavior depends on the device's
driver, scheduler, and thermal controls.

These settings are starting points, not measured performance or power
guarantees. Tune them for battery-first or gaming-first use and evaluate with
repeatable workloads, frame-time measurements, power data, and sustained
thermal behavior.

## Measurement Tools

Phase 3 provides read-only measurement and profile generation tools:

- `tools/diff-vs-schedutil.sh <target-tree>` normalizes and diffs target
  `cpufreq_schedutil.c` against `kernel/sched/cpufreq_x2util.c`.
- `tools/x2util-dump.sh` collects device, policy, WALT, thermal, devfreq,
  process, and stune state through ADB; unavailable nodes are reported.
- `tools/gen-init.sh [profiles/balanced.conf]` regenerates
  `init/init.x2util.rc` and the README profile table from one profile.
- `tools/ab-capture.sh [--repetitions N] [--package PKG] <label> <workload> \
  <out-dir>` captures CPUFreq, thermal, battery, and optional gfxinfo data.
- `tools/analyze.py <A-dir> <B-dir> <out-dir>` produces CSV and Markdown
  summaries with per-policy OPP residency, mean frequency, frame percentiles,
  jank percentage, and a battery-side `V*I` energy proxy.

The capture and analysis tools do not declare either configuration better or
worse unless a bootstrap 95% confidence interval excludes zero. They make no
tuning recommendation and do not change the balanced profile.

## Tests and Development

Run the host arithmetic and integration suites from the repository:

```sh
make -C tests test
bash tests/integration/test_integrate.sh
bash -n scripts/integrate.sh
git diff --check
```

The arithmetic suite checks the pure 64-bit kernel expressions against golden
inline calculations, hispeed/margin identity, forced-update rate limiting,
overflow behavior, and the iowait ceiling. The integration suite covers clean,
rerun/idempotent, mismatched-context, strict-symbol, Git, tarball, and config
verification cases.

GitHub Actions CI runs the math suite, integration suite, shell syntax, and
Python shell syntax checks. Kernel compilation and device capture are not
performed in CI and require the target ARM64 toolchain and hardware.

## License

Distributed under the GNU General Public License version 2. See [LICENSE](LICENSE).

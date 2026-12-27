# Device Configuration for Xiaomi Mi Pad 1 (`mocha`) · LineageOS 14 → 16

## Device Picture

![Xiaomi Mi Pad 1](images/mocha-poster.png)

> Device configuration for the **Xiaomi Mi Pad 1** (2014, codename `mocha`, board `TN8`).
> Carried forward from Android 14 to Android 16, with native **HWC2 hardware
> composition**, deep 3.10 kernel compatibility, 79 platform patches and an
> optional opt-in watchdogs (all automatic reboots disabled by default). The current stable build is **LineageOS 23.2
> (Android 16)**, `lineage-23.2-20261227-UNOFFICIAL-mocha`.

*Device picture from [arttttt/android_device_xiaomi_mocha1 (lineage-15.1)](https://github.com/arttttt/android_device_xiaomi_mocha1/blob/lineage-15.1/README.md).*

---

## Spec Sheet

| Feature | Specification |
| :------ | :------------ |
| Device | Xiaomi Mi Pad 1 (MI PAD), codename `mocha`, board `TN8` |
| Release Date | July 29, 2014; shipped with Android 4.4.2 |
| CPU | NVIDIA® Tegra K1 T124, quad-core Cortex-A15 @ 2.2 GHz, 32-bit ARM |
| GPU | NVIDIA® GK20A (Kepler, 192 cores), 343.00 GL / GLES 3.1 |
| Memory | 2 GB LPDDR3 (low-RAM device) |
| Storage | 16 / 32 / 64 GB eMMC, microSD up to 128 GB |
| Display | 7.9-inch IPS, 1536 × 2048 (4:3), ~326 ppi |
| Battery | 5197 mAh |
| Dimensions | 221 × 126 × 9.2 mm |
| Other | Front/rear cameras, FM radio (V4L2), BCM4354 Wi-Fi/BT, Marvell sd8897 combo |

---

## Android 14 → 15 → 16 Support

All three Android generations share this device tree repository and switch
branches for the device, kernel and vendor repos. Every branch is pushed to
`github.com/380583067`.

| Android | LineageOS | Device Tree Branch | Kernel Branch | Vendor Branch | Status & Highlights |
| :------ | :-------- | :----------------- | :------------ | :------------ | :------------------ |
| 14 | 21.0 | `lineageos-21-test` / `lineageos-21-hwc2` | `lineageos-21-test` / `lineageos-21-hwc2` | `lineageos-21-test` | Stable; full camera bring-up (AF regions, 720p recording, AWB/EXIF), HWC2 bring-up, exFAT/microSD, tmpfs shader JIT cache, `v21.0-20261126c` final |
| 15 | 22.2 | `lineageos-22-test` | `lineageos-22-test` | `lineageos-22-test` | Stable; YUV→RGB fix for red/shifted video, cgroup v1 process groups, exFAT/NTFS microSD R/W, performance tile & floating ball, `v22.2-20261204` |
| **16** | **23.2** | **`lineageos-23-hwc2`** (current stable) | `lineageos-23-hwc2` | `lineageos-23-hwc2` | **Actively maintained**; stable HWC2 hardware composition, vsync shutdown guard, safe GPU scaling, opt-in watchdogs (auto-reboot off by default), 79 active platform patches |

> `lineageos-23-test` is used for experimental changes; `lineageos-2x-ebpf`
> branches are legacy. Use `lineageos-23-hwc2` with its matching Release.

### Local manifest fragment (Android 16)

```xml
<project name="380583067/Device-Xiaomi-Mocha-Nexus9EGL-U"
         path="device/xiaomi/mocha" revision="lineageos-23-hwc2" />
<project name="380583067/mocha-R21.8"
         path="kernel/xiaomi/mocha" revision="lineageos-23-hwc2" />
<project name="380583067/vendor_xiaomi_mocha-nexus9EGL"
         path="vendor/xiaomi/mocha" revision="lineageos-23-hwc2" />
```

---

## Android 16 (LineageOS 23.2) Features & Optimizations

### HWC2 Hardware Composition

The board ships a proprietary HWC1 module. Through AOSP's HWC1→HWC2 adapter it
leaks or double-closes fences on every composed frame, exhausting file
descriptors and killing SurfaceFlinger. `hwc2/` in this tree is a **native HWC2
implementation** that drives the Tegra display controller directly through the
`tegra_dc_ext` / `TEGRA_DC_EXT_FLIP4` ioctl, with no DRM/KMS dependency.

- Supports hardware composition with GPU fallback (`persist.sf.force_gpu_composition`).
- Kernel-side `tegra_dc_vsync_enable/disable` guards and a `dc->holding` refcount
  (kernel commit `ec3ff915`) fix the `BUG_ON(!nvhost_module_powered_ext())` at
  `dc_priv.h:61` panic triggered by `SET_VBLANK(0)` on screen-off.
- Removed the 15-minute debug reboot; the device now runs stably for long periods.

### GPU & Display

- `initfiles/mocha_gpu_setup.sh`: keeps the `nvhost_podgov` governor and uses
  `user=1` + `freq_request=852000000` to settle the GPU at ~756 MHz. It **never
  switches to `performance`**, which raced with `nvhost_pod_exit()` and caused a
  NULL-pointer kernel panic.
- `persist.tegra.compression=0` / `decompression=disabled`: disables Tegra FBC
  compression to avoid composer corruption.
- RenderEngine / Skia Ganesh: YUV planes are uploaded as `GL_R8` and converted
  to RGB on the GPU (`frameworks/native/0014`, `external/skia/0001`), fixing
  red/black software-decoded video.
- `frameworks/base/0016`: falls back to `F_SEAL_WRITE` on kernels without
  `F_SEAL_FUTURE_WRITE`, fixing the VLC MediaSession bitmap crash.
- `BLASTBufferQueue` falls back from `epoll_pwait2` to `epoll_wait` (3.10 has no
  5.11+ syscall).

### 3.10 Legacy Kernel Compatibility

The device stays on the 3.10.108 kernel (`Dargons10_V5.10`). The platform patch
series systematically handles modern Android's assumptions about the kernel:

- **No BPF maps**: the kernel keeps `CONFIG_BPF_SYSCALL` but routes it to
  `sys_ni_syscall` (32-bit ARM `bpf()` corrupts kernel memory on this board);
  the `bpf` category patches let netd / Connectivity / NetworkStack /
  DnsResolver / system_server boot without eBPF.
- **No `memfd_create` / `F_SEAL_FUTURE_WRITE` / `SCHED_FIFO` / `epoll_pwait2`**:
  handled by ART, libhwui, Bluetooth A2DP and BLASTBufferQueue compat patches.
- **cgroup v1**: `cpuset_v2_mode` backported; per-uid accounting and lmkd
  targeting now work.
- **2 GB low RAM**: `product.prop` sets `ro.config.low_ram=true`,
  `heapgrowthlimit=128m`, `heapsize=384m` (non-ro properties only load from
  `product.prop`, not `system/build.prop`) to stop swap thrashing when Wi-Fi
  turns on.
- **zygote allowlist**: passes Tegra nvhost/nvmap device fds; `adbd` falls back
  to blocking endpoint I/O without functionfs AIO; ART allows RWX JIT pages;
  libcrypto keeps `CBS_init` exported for old vendor blobs.
- **No vendor partition**: all vendor-side `persist.*` properties are set via
  `setprop` in init rc `on late-start`.

### Multimedia / Bluetooth / Wi-Fi / Storage

- **Video**: Codec2 YV12/padded-gralloc plane geometry fix
  (`frameworks/av/0001`), dead BufferPool connection cleanup (`0002`),
  2014 NVIDIA OMX AVC decoder enabled (`0003/0004`), hardware-first
  `MediaCodecList` sorting (`0006`), libavc ARM32 NEON paths disabled
  (`external/libavc/0001/0002`).
- **Bluetooth (fixed & stable)**: A16 gd stack + BCM4354 char-mode `libbt`
  ported from A15 (`hardware/broadcom/libbt/0002`) + A2DP real-time scheduling
  downgrade and 80 ms buffer; verified stable `state=ON`. Do **not** port A15's
  Fluoride prebuilt Bluetooth to A16 — the vendor blobs are identical but the
  stacks are incompatible.
- **Wi-Fi**: restored bcmdhd HIDL service and software PNO; thermal calls
  stubbed (vendor ships broadcom `libwifi-hal` while the chip is Marvell sd8897).
- **microSD**: exFAT / NTFS read-write since 22.2; cards over 32 GiB format as
  exFAT automatically to avoid the FAT32 4 GB single-file limit.
- **System partition**: `mmcblk0p26` expanded from the stock 640 MB to **2.8 GB**
  (`BOARD_SYSTEMIMAGE_PARTITION_SIZE := 3001024512`). The bootloader still
  hardcodes the original size and rejects large images via `fastboot flash
  system`, so **flash the OTA package from TWRP**.
- **Extras**: performance QS tile, draggable floating ball, live charging
  voltage/current readout, charging LED, tmpfs GL shader JIT cache to stop
  short-video apps crashing during long playback, PackageManager parse cache
  invalidated on build change.

### Watchdogs (Disabled by Default)

**No automatic reboot happens during normal use.** `kernel.panic=0`, neither
watchdog service is started, and both scripts exit unless explicitly enabled.
This guarantees the tablet never restarts on its own while the user is using it.

Two optional watchdogs are shipped for supervised / unattended diagnostics and
can be enabled on demand:

| Script | Coverage (when enabled) |
| :----- | :---------------------- |
| `mocha_boot_watchdog.sh` | Boot phase; waits for `sys.boot_completed=1`, reboots after 15 min, goes to recovery after 4 consecutive failed boots |
| `mocha_hang_watchdog.sh` / `.rc` | Runtime: probes `system_server` and `SurfaceFlinger` every 8 s (8 s timeout each); 3 consecutive failures = wedged; captures state to `/data/mocha_hang/freeze_<ts>/` (logcat, dmesg, meminfo, pressure, ps, ANR stacks), soft-reboots, then forces a reboot via `echo b > /proc/sysrq-trigger` after 15 s |

Opt in (only while supervising the device):

```bash
setprop persist.mocha.hangwatchdog 1; setprop ctl.start mocha_hang_watchdog
setprop persist.mocha.bootwatchdog 1; setprop ctl.start mocha_boot_watchdog
touch /data/mocha_hang/selftest      # run the full capture + reboot chain once
cat /data/mocha_hang/watchdog.log    # view the log
```

To disable again: `setprop persist.mocha.hangwatchdog 0` /
`setprop persist.mocha.bootwatchdog 0`.

#### Early-Boot Stall Probe

`mocha_boot_stall.sh` is a pure diagnostic that never reboots. It starts at
`post-fs-data` and exits as soon as `sys.boot_completed=1` arrives (normally
well under 60 s). If a boot is still stuck on the boot logo 90 s later, it
writes `ps`, per-process kernel stacks and `dmesg` to
`/data/mocha_hang/boot_stall_<ts>_<n>.log`, and asks the kernel for blocked-task
and stack dumps (`sysrq w/t/m`), which land in ramoops and can be read from
TWRP as `/proc/last_kmsg` after a power cycle. Disable with
`setprop persist.mocha.bootstall 0`.

---

## Patch Series & Usage

LineageOS platform sources cannot live in this repository, so every change
**outside** `device/`, `kernel/` and `vendor/` is carried as
`patches/<repo path>/NNNN-<slug>.patch` and managed by the helper scripts.
Changes **inside** `kernel/xiaomi/mocha`, `device/xiaomi/mocha` and
`vendor/xiaomi/mocha` are ordinary Git commits and come in with `repo sync`.

The Android 16 series has **79 active patches, all APPLIED, 0 CONFLICT**; 20
`.patch.pending` (written for 22.2, need reworking on 23.2) and 35 `.patch.ref`
(legacy-device references; enabling all of them stops at the bootloader) are
parked. Six active patches already live in project history and are skipped by
`uninstall.sh`.

Categories from `patches/categories`: `bpf`, `display`, `wifi`, `bluetooth`,
`av`, `codec`, `fm`, `runtime`, `build`, `usb`, `memory`, `sepolicy`.

```bash
# Validate the whole series without modifying any worktree (APPLIED / READY / COVERED / CONFLICT)
device/xiaomi/mocha/patches/check.sh

# List / validate by category
device/xiaomi/mocha/patches/check.sh --list
device/xiaomi/mocha/patches/check.sh --category display

# Apply / revert
device/xiaomi/mocha/patches/install.sh
device/xiaomi/mocha/patches/uninstall.sh
device/xiaomi/mocha/patches/install.sh --category bpf
```

See [`patches/README`](patches/README) for the naming scheme and dropped
patches. New patches can be generated from project commits with
`patches/lib/gen-patches.py`.

### Common Debug Properties

| Property | Purpose |
| :------- | :------ |
| `persist.sf.force_gpu_composition` | `false` = HWC2 hardware composition (default), `true` = full GPU |
| `persist.mocha.gpu.governor=off` | skip `mocha_gpu_setup.sh` scaling (debugging; do not change governor arbitrarily) |
| `persist.mocha.hangwatchdog` | `1` enables the runtime watchdog (default `0` = off) |
| `persist.mocha.bootwatchdog` | `1` enables the boot watchdog (default `0` = off) |
| `persist.tegra.compression` | `0` disables FBC compression (avoids corruption) |
| `vendor.hwc.log` | set to `1` before composer start for `drmhwc` / `hwc-dc-head` logs |
| `debug.re.yuv_*` | RenderEngine YUV upload debugging |

On-demand debug modules (not in `PRODUCT_PACKAGES`):

| Module | Build with | Purpose |
| :----- | :--------- | :------ |
| `camera_shim_test` | `m camera_shim_test` | verify camera ABI shims resolve every vendor blob symbol |
| `gralloc-yuv-probe` | `m gralloc-yuv-probe` | query YUV/encoder formats accepted by gralloc |
| `i2cprobe` | `m i2cprobe` | scan the camera I2C bus |
| `fmtest` | `m fmtest` | talk V4L2 ioctls directly to `/dev/radio0` |

---

## Build & Install

### Build Environment

- LineageOS 23.2 (Android 16) source, 32-bit ARM `armeabi-v7a`.
- Lunch target: **`lineage_mocha-bp4a-userdebug`** (must be bp4a — device
  fingerprint is `BP4A.251205.006`; bp2a/ap4a produce inconsistent
  `services.jar`).
- `OUT_DIR` must be exported **before** `lunch`; `vendorsetup.sh` in this tree
  sets `OUT_DIR=/run/media/root/feifei/out-mocha-23.2` automatically when
  `/run/media/root/feifei` exists.

```bash
export OUT_DIR=/run/media/root/feifei/out-mocha-23.2   # before lunch
source build/make/envsetup.sh
lunch lineage_mocha-bp4a-userdebug
m bacon -j13
```

Output: `out/target/product/mocha/lineage-23.2-YYYYMMDD-UNOFFICIAL-mocha.zip` (~781 MiB).

### Flash & Upgrade

1. Boot to TWRP (`adb reboot recovery`) and back up `boot` / `data`.
2. Upgrading from Android 14 / 15 to 16 needs **no data wipe** (a full backup is
   still recommended); for other ROMs, wipe system / data / cache.
3. Install `lineage-23.2-20261227-UNOFFICIAL-mocha.zip` from TWRP.
4. **Do not use `fastboot flash system`** — the bootloader hardcodes the stock
   640 MB partition size and rejects large images.
5. First boot takes ~1–2 minutes; the first boot after a flash can take up to
   ~4 minutes while odsign re-signs the system artifacts. No automatic reboot is
   configured; if the device ever hangs, recover manually via TWRP and capture
   `/proc/last_kmsg` and `/data/mocha_hang/boot_stall_*.log`.

Current stable build:

| Field | Value |
| :---- | :---- |
| File | `lineage-23.2-20261227-UNOFFICIAL-mocha.zip` |
| Size | 818,023,686 bytes (781 MiB) |
| SHA256 | `68f576cba54d31700540ef4341486d93d69cb8e927f16c11562fc6680409e847` |

See [Releases](https://github.com/380583067/Device-Xiaomi-Mocha-Nexus9EGL-U/releases)
and [`CHANGELOG.md`](CHANGELOG.md).

---

## Known Issues

1. **Red-tinted video in some Flutter / ES3 external-texture apps (e.g. Zhuiju Daren, com.okbyrk.zjdr.darena)**:
   the 343.00 GL stack lacks `GL_OES_EGL_image_external_essl3`, and the 361.00
   GL stack belongs to a different NVIDIA driver generation (it aborts with
   `stack corruption detected` on the Dargons10 kernel). A layered ABI backport
   is in progress — layer 1 (`nvhost_gpu_characteristics` 56 B → 192 B) is
   committed in kernel `8deaf5fc` but not yet flashed in this stable build.
2. **10-bit HEVC (Main 10 / HDR10) cannot decode**: `c2.android.hevc.decoder`
   reports `err 0xe/14 (ENOMEM)`; gralloc lacks P010 / 10-bit allocation.
   Convert to 8-bit H.264/HEVC to play. H.264 4:2:2 / 4:4:4 also fails.
3. **Files app cannot load internal storage**: `ExternalStorageProvider` fails
   to stat `/storage/emulated/0`; ADB and apps using direct paths are unaffected.
4. **Occasional vendor composer SIGABRT** (`NvGrUnregisterBuffer`, duplicate
   `pthread_mutex_destroy`), usually at the end of the boot animation; it
   recovers automatically.

---

## Copyright

```
#
# Copyright (C) 2015 The CyanogenMod Project
# Copyright (C) 2017 HighwayStar
# Copyright (C) 2017-2018 Artyom Bambalov <artem-bambalov@yandex.ru>
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#
```

Device picture from [arttttt/android_device_xiaomi_mocha1 (lineage-15.1)](https://github.com/arttttt/android_device_xiaomi_mocha1/blob/lineage-15.1/README.md).
Parts of the HWC2 implementation are adapted from
[drm-hwcomposer](https://gitlab.freedesktop.org/drm-hwcomposer/drm-hwcomposer),
which retains its original copyright headers (Apache 2.0).

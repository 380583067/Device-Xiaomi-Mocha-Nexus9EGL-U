# 小米平板 1（mocha）设备树 · LineageOS 14 → 16 适配

![小米平板 1 / mocha · LineageOS 23.2 海报](images/mocha-poster.png)

> **Xiaomi Mi Pad 1（2014，codename `mocha` / 板型 `TN8`）** 的社区 LineageOS 设备配置。
> 从 Android 14 一路适配到 Android 16，包含原生 **HWC2 硬件合成**、3.10 老内核深度兼容、
> 79 项平台补丁与无人值守看门狗。当前稳定版为 **LineageOS 23.2（Android 16）**，
> 编译代号 `lineage-23.2-20261221-UNOFFICIAL-mocha`。

*海报与下方设备图片中的小米平板 1 产品图参考自 [arttttt/android_device_xiaomi_mocha1（lineage-15.1）](https://github.com/arttttt/android_device_xiaomi_mocha1/blob/lineage-15.1/README.md)。*

---

## 硬件规格

| 项目 | 参数 |
| :--- | :--- |
| 机型 | 小米平板 1 / Xiaomi Mi Pad 1（MI PAD），代号 `mocha`，主板 `TN8` |
| 上市时间 | 2014 年 7 月 29 日，出厂 Android 4.4.2 |
| SoC | NVIDIA® Tegra K1 T124，4 × Cortex-A15 @ 2.2 GHz，32 位 ARM |
| GPU | NVIDIA® GK20A（Kepler，192 核），343.00 GL / GLES 3.1 |
| 内存 | 2 GB LPDDR3（低内存设备） |
| 存储 | 16 / 32 / 64 GB eMMC，microSD 最大 128 GB |
| 屏幕 | 7.9 英寸 IPS，1536 × 2048（4:3），约 326 ppi |
| 电池 | 5197 mAh |
| 尺寸 | 221 × 126 × 9.2 mm |
| 其它 | 前后摄像头、FM 收音机（V4L2）、BCM4354 Wi-Fi / 蓝牙、Marvell sd8897 组合 |

## Device Picture

![小米平板 1 正反面产品图](images/mi-pad-1-official.jpg)

---

## Android 14 → 15 → 16 版本支持

三个 Android 大版本共用同一套设备树仓库，靠**分支**区分；内核与 vendor 也随之切换到对应分支。
所有分支均已推送到 `github.com/380583067`。

| Android | LineageOS | 设备树分支 | 内核分支 | vendor 分支 | 状态与重点 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| 14 | 21.0 | `lineageos-21-test` / `lineageos-21-hwc2` | `lineageos-21-test` / `lineageos-21-hwc2` | `lineageos-21-test` | 稳定可用；相机完整适配（AF 区域、720p 录影、白平衡/EXIF）、HWC2 起步、exFAT/TF、shader JIT 缓存 tmpfs、`v21.0-20261126c` 终版 |
| 15 | 22.2 | `lineageos-22-test` | `lineageos-22-test` | `lineageos-22-test` | 稳定可用；YUV→RGB 修复视频红/偏色、cgroup v1 进程组、microSD exFAT/NTFS 读写、性能磁贴与浮动球、`v22.2-20261204` |
| **16** | **23.2** | **`lineageos-23-hwc2`**（当前稳定） | `lineageos-23-hwc2` | `lineageos-23-hwc2` | **当前维护分支**；HWC2 硬件合成稳定运行、内核息屏 vsync 守卫、GPU 安全调频、运行时看门狗、A16 平台 79 项补丁 |

> 另有 `lineageos-23-test` 分支用于实验性改动；`lineageos-2x-ebpf` 为历史遗留分支。
> 推荐始终使用 `lineageos-23-hwc2` 分支与对应 Release 包。

### 源码清单片段（Android 16）

```xml
<project name="380583067/Device-Xiaomi-Mocha-Nexus9EGL-U"
         path="device/xiaomi/mocha" revision="lineageos-23-hwc2" />
<project name="380583067/mocha-R21.8"
         path="kernel/xiaomi/mocha" revision="lineageos-23-hwc2" />
<project name="380583067/vendor_xiaomi_mocha-nexus9EGL"
         path="vendor/xiaomi/mocha" revision="lineageos-23-hwc2" />
```

---

## Android 16（LineageOS 23.2）主要功能与优化

### HWC2 硬件合成

设备自带 HWC1 模块，经 AOSP 的 HWC1→HWC2 适配层使用时会在每帧泄漏/重复关闭 fence，
最终耗尽文件描述符并拖垮 SurfaceFlinger。设备树内 `hwc2/` 是**原生 HWC2 实现**，
通过 `tegra_dc_ext` 的 `TEGRA_DC_EXT_FLIP4` ioctl 直接驱动 Tegra 显示控制器，
不依赖 DRM/KMS，彻底绕开适配层的 fence 所有权问题。

- 支持硬件合成与 GPU 合成回退（`persist.sf.force_gpu_composition` 可切换）。
- 内核侧 `tegra_dc_vsync_enable/disable` 守卫与 `dc->holding` 引用计数（内核 commit `ec3ff915`），
  修复息屏时 `SET_VBLANK(0)` 触发 `BUG_ON(!nvhost_module_powered_ext())` at `dc_priv.h:61` 的 kernel panic。
- 内核删除了调试用的 15 分钟强制重启，恢复长时间稳定运行。

### GPU 与显示

- `initfiles/mocha_gpu_setup.sh`：保持 `nvhost_podgov` 调频器，用 `user=1` +
  `freq_request=852000000` 把 GPU 稳定在约 756 MHz。**不再切到 `performance`** ——
  切出 podgov 会与 `nvhost_pod_exit()` 竞态导致空指针内核 panic。
- `persist.tegra.compression=0` / `decompression=disabled`：关闭 Tegra FBC 压缩，避免 composer 花屏。
- RenderEngine / Skia Ganesh：YUV 平面以 `GL_R8` 上传并在 GPU 侧转为 RGB
  （`frameworks/native/0014`、`external/skia/0001`），修复软件解码视频偏红/黑屏。
- `frameworks/base/0016`：3.10 内核无 `F_SEAL_FUTURE_WRITE` 时回退 `F_SEAL_WRITE`，
  修复 VLC MediaSession 位图崩溃。
- `BLASTBufferQueue` 增加 `epoll_pwait2` 回退到 `epoll_wait`（3.10 无 5.11+  syscall）。

### 3.10 老内核兼容

本设备停留在 3.10.108 内核（`Dargons10_V5.10`），平台补丁系统性处理了现代 Android 对老内核的假设：

- **无 BPF map**：内核保留 `CONFIG_BPF_SYSCALL` 但转发至 `sys_ni_syscall`（32 位 ARM 的 bpf() 会破坏内核内存）；
  `bpf` 分类补丁让 netd / Connectivity / NetworkStack / DnsResolver / system_server 在无 eBPF 下正常启动。
- **无 `memfd_create` / 无 `F_SEAL_FUTURE_WRITE` / 无 `SCHED_FIFO` / 无 `epoll_pwait2`**：分别由 ART、libhwui、
  Bluetooth A2DP、BLASTBufferQueue 的兼容补丁处理。
- **cgroup v1**：已 backport `cpuset_v2_mode`，进程组与 lmkd 按 uid 记账生效。
- **2 GB 低内存**：`product.prop` 中设置 `ro.config.low_ram=true`、`heapgrowthlimit=128m`、`heapsize=384m`
  （非 ro 属性必须放 `product.prop`，system/build.prop 不加载），避免开 WiFi 后 swap 抖动。
- **zygote allowlist**：放行 Tegra nvhost/nvmap 设备 fd；`adbd` 在无 functionfs AIO 时回退阻塞 I/O；
  ART 允许 RWX JIT 页回退；libcrypto 保留旧 blob 需要的 `CBS_init` 符号。
- **无 vendor 分区**：所有 vendor 侧 `persist.*` 属性在 init rc 的 `on late-start` 中 `setprop`。

### 多媒体 / 蓝牙 / Wi-Fi / 存储

- **视频解码**：Codec2 YV12/padded gralloc 平面几何修复（`frameworks/av/0001`）、
  失效 BufferPool 连接清理（`0002`）、统一启用 2014 NVIDIA OMX AVC 解码器（`0003/0004`）、
  `MediaCodecList` 硬件优先（`0006`）、libavc ARM32 NEON 路径关闭（`external/libavc/0001/0002`）。
- **蓝牙**：适用于 A16 的 gd 栈 + 从 A15 移植的 BCM4354 char-mode `libbt`（`hardware/broadcom/libbt/0002`）
  + A2DP 实时调度降级与 80 ms 缓冲；实测 state=ON 稳定。
  ⚠️ 不能把 A15 的 Fluoride 预编译蓝牙搬到 A16，两版 vendor blob 相同但协议栈不兼容。
- **Wi-Fi**：恢复 bcmdhd HIDL 服务与软件 PNO；thermal 调用 stub（vendor 装的是 broadcom `libwifi-hal`，
  实际芯片是 Marvell sd8897）。
- **microSD**：从 22.2 起支持 exFAT / NTFS 读写，大于 32 GiB 自动格式化为 exFAT（避免 FAT32 单文件 4 GB 限制）。
- **系统分区**：`mmcblk0p26` 从原厂 640 MB 扩容至 **2.8 GB**（`BOARD_SYSTEMIMAGE_PARTITION_SIZE := 3001024512`）。
  引导程序仍硬编码原分区大小，会拒绝大镜像的 `fastboot flash system`，**请用 TWRP 刷 OTA 包**。
- **实用功能**：性能模式磁贴、可拖拽浮动球、充电电压/电流实时显示、充电 LED 与电量提醒、
  GL shader JIT 缓存 tmpfs（防止短视频 App 长时间播放崩溃）、PackageManager 解析缓存随构建号失效。

### 无人值守看门狗

面向长期无人值守运行，两级守护：

| 脚本 | 覆盖范围 |
| :--- | :--- |
| `mocha_boot_watchdog.sh` | 开机阶段，等待 `sys.boot_completed=1`，超时重启 |
| `mocha_hang_watchdog.sh` / `.rc` | 运行阶段：每 8 s 探测 `system_server` 与 `SurfaceFlinger`（各 8 s 超时），连续 3 次失败即判定卡死；先抓取现场到 `/data/mocha_hang/freeze_<ts>/`（logcat、dmesg、meminfo、pressure、ps、关键进程 ANR 栈），再软重启，15 s 无效则 `echo b > /proc/sysrq-trigger` 强制重启 |

支持每次启动留档 `boot_last.log` / `boot_dmesg.txt`，未完成的启动另存 `boot_failed_<ts>.log`。
自检：

```bash
touch /data/mocha_hang/selftest      # 走一遍完整抓现场 + 重启链路
setprop persist.mocha.hangwatchdog 0 # 关闭运行看门狗（调试用）
cat /data/mocha_hang/watchdog.log    # 查看日志
```

---

## 补丁体系与用法

LineageOS 平台源码不能放进本设备树，因此所有 `device/`、`kernel/`、`vendor/` **之外**的改动
以补丁形式存放在 `patches/<源码工程路径>/NNNN-<slug>.patch`，由脚本统一校验、应用或回退。
`kernel/xiaomi/mocha`、`device/xiaomi/mocha`、`vendor/xiaomi/mocha` 三个仓库自身的改动是普通 Git commit，
`repo sync` 即带入，无需补丁。

当前 Android 16 系列：**79 个活跃补丁全部 APPLIED，0 CONFLICT**；另有 20 个 `.patch.pending`
（针对 22.2 编写，待在 23.2 上重做）和 35 个 `.patch.ref`（legacy-device 参考补丁，暂未启用，
直接启用会导致停在 bootloader），其中 6 个活跃补丁已合入工程历史，卸载脚本会自动跳过。

按 `patches/categories` 分类：`bpf`、`display`、`wifi`、`bluetooth`、`av`、`codec`、
`fm`、`runtime`、`build`、`usb`、`memory`、`sepolicy`。

```bash
# 校验全部补丁（不改动任何源码工作树；输出 APPLIED / READY / COVERED / CONFLICT）
device/xiaomi/mocha/patches/check.sh

# 按分类查看 / 校验
device/xiaomi/mocha/patches/check.sh --list
device/xiaomi/mocha/patches/check.sh --category display

# 应用 / 回退补丁
device/xiaomi/mocha/patches/install.sh
device/xiaomi/mocha/patches/uninstall.sh
device/xiaomi/mocha/patches/install.sh --category bpf
```

补丁命名规则和已弃用补丁说明见 [`patches/README`](patches/README)。
新增补丁可用 `patches/lib/gen-patches.py` 从工程提交生成。

### 常用调试开关

| 属性 | 用途 |
| :--- | :--- |
| `persist.sf.force_gpu_composition` | `false` = HWC2 硬件合成（默认），`true` = 全 GPU 合成 |
| `persist.mocha.gpu.governor=off` | 跳过 `mocha_gpu_setup.sh` 调频（调试用，勿随意改 governor） |
| `persist.mocha.hangwatchdog` | `0` 关闭运行看门狗 |
| `persist.tegra.compression` | `0` 关闭 FBC 压缩（避免花屏） |
| `vendor.hwc.log` | 设为 `1` 并在 composer 启动前生效，输出 `drmhwc` / `hwc-dc-head` 等 tag |
| `debug.re.yuv_*` | RenderEngine YUV 上传调试 |

按需编译的调试模块（不在 `PRODUCT_PACKAGES` 中）：

| 模块 | 编译命令 | 用途 |
| :--- | :--- | :--- |
| `camera_shim_test` | `m camera_shim_test` | 校验相机 ABI shim 是否解析了所有 vendor blob 符号 |
| `gralloc-yuv-probe` | `m gralloc-yuv-probe` | 查询 gralloc 支持的 YUV / 编码格式 |
| `i2cprobe` | `m i2cprobe` | 扫描摄像头 I2C 总线 |
| `fmtest` | `m fmtest` | 直接通过 V4L2 ioctl 访问 `/dev/radio0` |

---

## 编译与刷机

### 编译环境

- 源码：LineageOS 23.2（Android 16），ARM 32 位 `armeabi-v7a`。
- `lunch` 目标：**`lineage_mocha-bp4a-userdebug`**（必须 bp4a，设备 fingerprint 为 `BP4A.251205.006`；
  误用 bp2a/ap4a 会得到行为不一致的 `services.jar`）。
- `OUT_DIR` 必须在 `lunch` **之前**导出；本设备树 `vendorsetup.sh` 会在 `/run/media/root/feifei`
  存在时自动设置 `OUT_DIR=/run/media/root/feifei/out-mocha-23.2`。

```bash
export OUT_DIR=/run/media/root/feifei/out-mocha-23.2   # 必须在 lunch 之前
source build/make/envsetup.sh
lunch lineage_mocha-bp4a-userdebug
m bacon -j13
```

产物：`out/target/product/mocha/lineage-23.2-YYYYMMDD-UNOFFICIAL-mocha.zip`（约 781 MiB）。

### 刷入与升级

1. 进入 TWRP（`adb reboot recovery`）。
2. 建议先备份 `boot` / `data`；从 Android 14 / 15 升级到 16 **无需 wipe data**，
   但跨大版本建议先做一次完整备份。
3. 直接刷入完整 OTA 包（`Install` → 选择 zip），**不要用 `fastboot flash system`**（引导程序限制原分区大小）。
4. 首次开机约 1–2 分钟；无人值守时看门狗会自动兜底异常卡死。

当前稳定包校验信息：

| 字段 | 值 |
| :--- | :--- |
| 文件 | `lineage-23.2-20261221-UNOFFICIAL-mocha.zip` |
| 大小 | 819,137,220 字节（781 MiB） |
| SHA256 | `deffe0e0a1a1e8959ea203923f495fa2f662933a6d5da38c35cee8ecb1fbcec3` |

详见 [Releases](https://github.com/380583067/Device-Xiaomi-Mocha-Nexus9EGL-U/releases)
与 [`CHANGELOG.md`](CHANGELOG.md)。

---

## 已知问题（持续修复中）

1. **部分 Flutter / ES3 外部纹理应用（如追剧达人）视频偏红**：当前 343.00 GL 缺
   `GL_OES_EGL_image_external_essl3`，与 A15 的 361.00 GL 分属两代 NVIDIA 驱动栈。
   361 用户态在 Dargons10 内核上会 `stack corruption detected` abort，需在内核做分层 ABI backport
   （第一层 `nvhost_gpu_characteristics` 56 B → 192 B 已提交内核 `8deaf5fc`，尚未随稳定包刷入）。
2. **10-bit HEVC（Main 10 / HDR10）无法解码**：`c2.android.hevc.decoder` 报 `err 0xe/14 (ENOMEM)`，
   gralloc shim 尚缺 P010 / 10-bit 缓冲分配。建议转换为 8-bit H.264/HEVC 播放。
3. **H.264 4:2:2 / 4:4:4 解码失败**。
4. **文件管理器无法加载本机存储**：`ExternalStorageProvider` 对 `/storage/emulated/0` 的 stat 失败
   （ADB / 第三方支持直路径的应用不受影响）。
5. **偶发 vendor composer SIGABRT**（`NvGrUnregisterBuffer`，pthread_mutex_destroy 重复），
   多发生于开机动画结束时刻，会自动重启恢复，暂未定位。
6. 上游 AOSP 策略对普通应用的常规 SELinux 拒绝属于预期行为。

---

## 版权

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

产品图参考自 [arttttt/android_device_xiaomi_mocha1（lineage-15.1）](https://github.com/arttttt/android_device_xiaomi_mocha1/blob/lineage-15.1/README.md)。
HWC2 实现中部分文件改编自 [drm-hwcomposer](https://gitlab.freedesktop.org/drm-hwcomposer/drm-hwcomposer)，
保留原始版权声明（Apache 2.0）。

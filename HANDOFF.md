# Xiaomi Mi Pad (mocha / Tegra K1) — LineageOS 23.2 交接文档

> 最后更新：2026-12-15 夜
> 交接目的：把硬件解码与 Vulkan 的最后一步交给接手的 AI/人

---

## 一、环境与构建

### 源码与产物路径
```
源码根目录   /run/media/root/A16/los23
构建输出     /run/media/root/feifei/out-mocha-23.2
构建脚本     ./build-mocha.sh bacon
              （内部：source build/envsetup.sh; lunch lineage_mocha-bp4a-userdebug; m bacon -j12）
```

### 目标设备
```
型号         Xiaomi Mi Pad 1 (codename: mocha)
SoC          NVIDIA Tegra K1 (T124), ARM32, 无 64 位用户态
GPU          GK20A
内核         3.10.108
系统         LineageOS 23.2 (Android 16)
串号         61A1B189（测试机） / 3B0D202D（对照机，LOS 19.1）
```

### 刷机流程（重要）
```bash
# 1. system.img 是 sparse 格式，必须先转换
simg2img system.img out.img

# 2. 进 recovery
adb reboot recovery

# 3. 流式刷入（比 push 快很多，TWRP 下不要加 su）
cat out.img | adb shell 'dd of=/dev/block/platform/sdhci-tegra.3/by-name/APP bs=4M'

# 4. 重启
adb shell 'sync; rm -f /data/mocha_boot_attempts; reboot'
```

**分区映射**
```
LNX   = mmcblk0p22  内核
APP   = mmcblk0p26  system（3001024512 字节）
SOS   = recovery
```

**⚠️ 致命坑**：绝对不能用 `gzip -c img | adb shell dd` —— 会把压缩流写进分区，
必须 `cat` 原始镜像。

---

## 二、仓库与分支

| 仓库 | 分支 | 最新提交 | 说明 |
|---|---|---|---|
| `380583067/Device-Xiaomi-Mocha-Nexus9EGL-U` | `lineageos-23-hwc2` | `18fd6ae` | 设备树（主工作仓库）|
| `380583067/vendor_xiaomi_mocha-nexus9EGL` | `lineageos-23-test` | `0bae1bc` | 厂商 blob |
| `380583067/mocha-R21.8` | `lineageos-23-ebpf` | `19108ea8` | 内核 |
| `frameworks/av` | detached HEAD | `95bf3fc` | 有 6 个未提交改动 |

**⚠️ 内核仓库没有 `fork` remote**，推送必须用：
```bash
git push origin HEAD:lineageos-23-hwc2
```

**代理**：Clash Verge，`http://127.0.0.1:7897`
```bash
git -c http.proxy=http://127.0.0.1:7897 push ...
```

### 参考仓库（用于对照，不要直接改）
| 仓库 | 用途 |
|---|---|
| `arttttt/SmokeR24.1-kernel` | 参考内核（本地克隆在 `/run/media/root/feifei/SmokeR24.1-kernel`）|
| `arttttt/android_device_xiaomi_mocha` | 参考设备树（lineage-19.1）|
| `arttttt/proprietary_vendor_nvidia` | 参考厂商 blob |
| `LineageOS/android_device_nvidia_t124-common` | 官方 T124 公共树（最远 lineage-18.1）|
| `LineageOS/android_device_nvidia_shieldtablet` | 官方 Shield Tablet（同 K1）|
| `380583067/Device-Xiaomi-Mocha-Nexus9EGL-T` | 另一份设备树（Android 13，lineage-t 分支）|

### 本地备份资源（很有价值）
```
/root/桌面/设备树备份/                                   各种设备树/驱动备份
  NVIDIA-K1/7.1/proprietary_vendor_nvidia_jetsontk1/    ★ Jetson TK1 BSP（同 K1）
    proprietary/etc/firmware/nvavp_*.bin                ← nvavp 固件来源
  shieldtable/vendor/23/...nvidia_common-lineage-23.0/  NVIDIA 495.00 驱动（X1 用，K1 不兼容）
  D/12/vendor_xiaomi_mocha-nexus9EGL-q/                 q 分支备份
/root/桌面/米板1软件/com.mxtech.videoplayer.ad.apk      MX Player
/run/media/root/feifei/good2.gz                         已知可用的 vendor 镜像（816MB）
/run/media/root/feifei/lnx_step1_ok.img                 内核 #147 备份
```

---

## 三、当前状态总览

### ✅ 已完全解决

| 项目 | 状态 | 关键指标 |
|---|---|---|
| 显示（无条纹、正常画面）| ✅ | 硬件合成效率 99.8% |
| HWC2 composer | ✅ | 0 崩溃，`hwc2` 完整工作 |
| **帧率** | ✅ | 50th **14-15ms**（满 60fps），抖动 **4.6-6.4%**，Missed Vsync **0** |
| vsync | ✅ | DC 中断 63.5Hz，SF 收帧正常 |
| GPU 频率 | ✅ | `performance` 策略锁 804MHz |
| 内存 | ✅ | swappiness=60，无交换抖动 |
| 相机 / 音频 / 录像 | ✅ | 正常 |
| 视频播放（软解）| ✅ | `c2.android.*`，能正常播 |

### ⚠️ 未解决（本文档重点）

| 项目 | 状态 | 卡在哪 |
|---|---|---|
| **硬件视频解码** | 🟡 已能选中，configure 失败 | 2014 年 blob 的 NvRm 缓冲 ABI |
| Vulkan | ❌ 不可用 | 343 驱动无实现；361 被 A16 libEGL 拒；495 是 X1 的会打死 SF |

---

## 四、已修复的真实 Bug（都有独立价值）

### 1. DC flip present fence off-by-one（内核，`19108ea8`）
**根因**：`tegra_dc_ext_flip()` 里 fence 建在 `post_sync_val + 1`，比本帧实际推进的
syncpoint 多 1，导致 fence 只有"下一帧"才触发 → 每帧吃满两个 500ms 超时 → **1 FPS**。

**修复**：`drivers/video/tegra/dc/ext/dev.c`
```c
- post_sync_val + 1
+ post_sync_val
```

**效果**：50th GPU 耗时 4950ms → 10ms，Janky 52% → 11%，开机动画从"永不结束"变为正常结束。

---

### 2. vsync 事件投递缺失（内核，`6614f4b2`）
内核从未实现 `TEGRA_DC_EXT_SET_VBLANK`，也从不投递 blank 事件 → composer 只能等超时。

**修复**：移植参考内核的完整链路（5 个文件）
- `include/video/tegra_dc_ext.h` — 事件结构加 `act_vfp`
- `drivers/video/tegra/dc/ext/events.c` — `tegra_dc_ext_queue_vblank()`
- `drivers/video/tegra/dc/ext/control.c` — `tegra_dc_ext_process_vblank()`
- `drivers/video/tegra/dc/ext/dev.c` — `SET_VBLANK` ioctl
- `drivers/video/tegra/dc/dc.c` — IRQ 双路径投递

---

### 3. GPU 调控器（内核，`3ed1401f`）
`nvhost_podgov` 从 actmon 取负载，本板 actmon 不动 → 永远 72MHz。
编译进 `performance`/`userspace`/`simple_ondemand`，实测 performance 达 804MHz。

**⚠️ 重要**：`simple_ondemand` 和 `min_freq` 都**不生效**，必须用 `performance`。
设备树 `initfiles/mocha_gpu_setup.sh` 负责开机设置。

---

### 4. 缓冲身份识别（设备树，`d333988`）
Linux 3.10 所有 dma-buf 共用一个 anon_inode（实测都是 inode 3672，size=0），
按 inode 缓存导致所有图层串号。

**修复**：`hwc2/bufferinfo/legacy/BufferInfoNvidia.cpp` 改用表面描述符 word[6]
（nvmap memory handle，稳定唯一）。

---

### 5. `libstagefrighthw` 源码构建（设备树，`97c27df` + vendor `88da996`）
**根因**：源码一直在 `device/xiaomi/mocha/libstagefrighthw/`，但
- `Android.mk` 引用 A16 已删除的头路径
- `mocha-vendor-blobs.mk` 又把 2014 预编译 `.so` 装到同一路径并覆盖

**修复**：
- 头路径改 `frameworks/native/headers/media_plugin` + `openmax`
- 插件接口已入 VNDK → 加 `prebuilts/vndk/v34/arm/include/.../media_plugin`
- `LOCAL_VENDOR_MODULE := true` + `LOCAL_MULTILIB := 32`
- 从 blob 列表移除预编译 `.so`

**效果**：插件从 9516 字节（2014 二进制）变为 5824 字节（源码构建），
`OMX plugin failed w/ error 0x80001000 after registering 0 components` 消失。

---

### 6. nvavp 固件缺失（vendor，`0bae1bc`）★
**根因**：`mocha-vendor-blobs.mk` 早就引用了 8 个 `nvavp_*.bin`，
但 `proprietary/etc/firmware/` 里**一个都没有**（只有触摸/WiFi 固件）。

内核启动时：`nvavp nvavp: allocated IOVA at 8ff00000 for AVP os`
→ 向 firmware_class 请求镜像 → 无镜像 → `OMX_Init` 返回 `0x80001000`

**修复**：从 Jetson TK1 7.1 BSP（同款 K1）复制 9 个固件，并补上清单漏掉的
`nvavp_vid_ucode.bin`（主视频微码）。

**⚠️ 必须重启生效**（AVP 镜像在驱动 probe 时加载）。

---

### 7. OMX 服务缺 media 组（设备树，`9bdc0cd`）★★ 最关键
**根因**：
```
/dev/tegra_avpchannel  →  crw-rw----  media:media  (1013:1013)  mode 660

OMX 服务原配置:  group camera drmrpc mediadrm audio
实测进程组:      Gid 1006, Groups 1005 1026 1031
                 ❌ 没有 1013 (media) → 打不开 AVP 设备
```

**修复**：`device/xiaomi/mocha/initfiles/omx/android.hardware.media.omx@1.0-service.rc`
```diff
-    group camera drmrpc mediadrm audio
+    group camera drmrpc mediadrm audio media graphics
```
（已加入 `mocha.mk` 的 `PRODUCT_COPY_FILES`，覆盖 vendor blob）

**刷入后实测**：`Groups: 1003 1005 1013 1026 1031` ← 1013 已加入 ✓

---

### 8. MediaCodecList 软件优先排序（frameworks/av，`95bf3fc`）
`compareSoftwareCodecsFirst()` 把 `c2.android.*` 排在硬件前面。
改为硬件优先。

**⚠️ 重要发现**：这个比较器**只在特定条件下被调用**！
```cpp
if (flags & kPreferSoftwareCodecs || property_get_bool("debug.stagefright.swcodec", false)) {
    matches->sort(compareSoftwareCodecsFirst);   // 否则完全不排序
}
```
默认不排序 → 用插入顺序（C2 先）。设 `debug.stagefright.swcodec=true` 才触发排序。

---

## 五、硬件解码调查完整证据链（接手重点）

### 最终状态：能被选中，但 configure 失败

```
$ setprop debug.stagefright.swcodec true
$ /data/local/tmp/mctest
RESULT: createDecoderByType(video/avc) -> OMX.Nvidia.h264.decode   ← 选中成功！

播放时：
I MediaCodec: [OMX.Nvidia.h264.decode] setting surface generation to 2197505
E OMXNodeInstance: getParameter(Nvidia.h264.decode, ??(0x6f600011)) ERROR
E OMXNodeInstance: getConfig(Nvidia.h264.decode, ConfigAndroidVendorExtension(...))
E ACodec  : [OMX.Nvidia.h264.decode] ERROR(0x80001000)
E ACodec  : forcing the release of codec
→ 回退 c2.android.avc.decoder
```

### 已逐项排除的原因

| 假设 | 验证方法 | 结果 |
|---|---|---|
| 缺 msdec 内核驱动 | 查 `/dev/nvhost-msdec` | ❌ **误判** — T124 用 AVP 协处理器，不需要 msdec |
| nvavp 驱动缺失 | 查内核源码 + defconfig | ✅ 驱动存在，`CONFIG_TEGRA_NVAVP=y` |
| 设备节点缺失 | `ls /dev/tegra_avpchannel` | ✅ 存在 |
| 固件缺失 | 查 `nvavp_dev.c:1011` 请求的文件名 | ✅ 已补（9 个，名字完全匹配）|
| OMX 服务缺 media 组 | 查 `/proc/<pid>/status` Groups | ✅ **已修**，现在有 1013 |
| SELinux 阻断 | `getenforce` = Permissive，dmesg 无 avc | ✅ 排除 |
| 插件 ABI 不匹配 | 源码构建 + VNDK 头 | ✅ 已修 |
| 组件不在列表 | OmxInfoBuilder 诊断 | ✅ 在 `video/avc` role 里 |
| 排序问题 | 设 `swcodec=true` | ✅ 修了，OMX 能被选中 |
| PortDefinition 被拒 | `mocha portdef` 诊断 | ❌ **未触发** → 该调用成功，假设推翻 |
| ACodec 容错补丁能修 | 刷入含补丁的构建 | ❌ 无效 |

### 最后卡点（需要接手者攻克）

```
失败位置：OMX_Nvidia 组件在 buffer/config 阶段返回 0x80001000
         （OMX_ErrorInsufficientResources）
关键证据：OMX 进程 fd 只有 nvhost-ctrl 和 nvmap，从未打开 /dev/tegra_avpchannel
         → 失败发生在到达 AVP 之前

根因推断：2014 年的 libnvomx.so 用旧 NvRm/nvmap ABI 分配缓冲，
         与 A16 的现代 gralloc 不兼容

辅助证据：libnvavp.so 确实需要 /dev/tegra_avpchannel（字符串确认）
         libnvomx.so 没有任何 /dev/ 字符串（走其他库间接访问）
```

### 建议的下一步（按希望排序）

**A. 定位 blob 内部的失败点（最有希望）**
```bash
# 在 ACodec.cpp 的 SetupPipeline / allocateBuffers / OMX_Start 周围加日志
# 找出 0x80001000 是在哪个 OMX 调用返回的
# 关键文件：frameworks/av/media/libstagefright/ACodec.cpp
#          frameworks/av/media/libstagefright/omx/OMXNodeInstance.cpp
```

**B. 检查 nvmap/nvhost ioctl ABI**
```bash
# 对比 libnvomx 需要的 ioctl 与内核提供的
# 内核：kernel/xiaomi/mocha/drivers/video/tegra/nvmap/
#      kernel/xiaomi/mocha/drivers/video/tegra/host/nvhost_ioctl.h
# 已知：内核对 nvhost MAP_BUFFER / CTRL_GET_CHARACTERISTICS 支持不完整
```

**C. 用 `strace` 抓 blob 的 ioctl 序列**
```bash
# 设备上 strace 可能不可用，可从构建产物里找
# 对比成功/失败的 ioctl 调用
```

**D. 尝试不同的 libnvomx/libnvavp 版本**
```bash
# 已有备份：
# 本地: /root/桌面/设备树备份/NVIDIA-K1/7.1/.../proprietary/vendor/lib/
# 本机: libnvomx.so 226000, libnvavp.so 9464
# Jetson: libnvomx.so 226328, libnvavp.so 18072
# 之前试过 Jetson 版本，结果相同
```

### 已有的诊断工具

**`mctest`**（设备树 `device/xiaomi/mocha/mctest/`）
```c
// vendor native 工具，用 NDK MediaCodec API
// 输出：createDecoderByType("video/avc") -> <实际选中的组件名>
// 用法：
adb push mctest /data/local/tmp/ && adb shell 'su -c "/data/local/tmp/mctest"'
```
构建产物：`out-mocha-23.2/soong/.intermediates/device/xiaomi/mocha/mctest/.../mctest`

**`OmxInfoBuilder` 诊断**（frameworks/av，未提交）
```cpp
// 打印 IOmxStore 返回的所有 role 和节点
// 输出示例：
// mocha omx: roles=26
// mocha omx: role type=video/avc enc=0 nodes=[OMX.Nvidia.h264.decode,...]
```

**`OMXNodeInstance` 诊断**（frameworks/av，未提交）
```cpp
// 打印 PortDefinition 的详细字段和返回码
// 触发时输出：mocha portdef port=... dir=... err=... bufCnt=... fmt=... WxH=...
// 注意：本会话实测未触发，说明 PortDefinition 成功
```

---

## 六、Vulkan 调查结论（已彻底排除）

| 驱动来源 | 大小 | 加载目标 | 结果 |
|---|---|---|---|
| 本机 stock | 11500 | `libvkcore.so` (361.00) | ❌ 版本不匹配 343 EGL |
| q 分支 / oreo | 18200 | `libglcore.so` (343.00) | ❌ 343 无 Vulkan 实现 |
| shield cm-14.1 | 18272 | `libglcore.so` | ❌ 同上 |
| **nvidia_common-lineage-23.0** | 8772 | `libglcore.so` (495.00) | ❌ 495 是 X1 的，刷入后 **SF 崩溃 48 次** |

**结论**：
- 343 代际（唯一与当前 GLES 匹配的）**根本没有 Vulkan 实现**
- 495 代际有实现但**是 Tegra X1 (GM20B) 的，K1 (GK20A) 装上去直接打死 SurfaceFlinger**
- 361 的 `libvkcore.so` 缺匹配的 EGL

**风险提示**：尝试替换 GL/EGL 库前**必须备份**：
```bash
su -c 'mkdir -p /data/glbackup/egl
  cp /vendor/lib/libglcore.so /vendor/lib/libEGL_tegra_impl.so \
     /vendor/lib/libnvrm*.so /vendor/lib/libnvrmapi_tegra.so /data/glbackup/
  cp /vendor/lib/egl/*.so /data/glbackup/egl/
  cp /vendor/lib/vulkan.tegra.so /data/glbackup/
  cp /vendor/lib/libnvglsi.so /vendor/lib/libnvwsi.so /vendor/lib/libnvblit.so \
     /vendor/lib/libnvddk_vic.so /vendor/lib/libnvhwc_service.so /vendor/lib/libnvgr.so /data/glbackup/'
```
**恢复**（已验证有效）：
```bash
su -c 'cp /data/glbackup/libglcore.so /vendor/lib/
  cp /data/glbackup/egl/*.so /vendor/lib/egl/
  cp /data/glbackup/vulkan.tegra.so /vendor/lib/
  ... 其余 *.so 到 /vendor/lib/
  killall surfaceflinger'
```
**注意**：恢复时 `su -c` 里的 `case` 语句会被转义破坏，**必须用显式 `cp` 逐个文件**。

---

## 七、关键技术陷阱（血泪教训）

### 1. 设备操作
```bash
# adb root 不可用，必须用 su -c
su -c 'command'

# /data 不能直接 push，要先到 /sdcard 再 cp
# /sdcard 是 FUSE 软链，某些操作会 I/O error，用 /data/local/tmp 代替

# TWRP 下不能加 su
adb shell 'dd if=... of=...'
```

### 2. 系统分区
```bash
# / 是 /dev/block/mmcblk0p26 (ext4 ro)
# /vendor 是 /system/vendor 的软链
# 要写必须：mount -o remount,rw /
# 不是 /system 也不是 /vendor
```

### 3. 内核
```bash
# 内核仓库没有 fork remote
git push origin HEAD:lineageos-23-hwc2

# kernel/xiaomi/mocha 有 C90 严格检查
# -Werror=declaration-after-statement：变量声明必须在语句前！

# 刷内核只需 boot.img，不用刷整个 system
```

### 4. 显示相关
```bash
# LINE_STRIDE(x) 就是 (x)，单位是字节
# 不要 /4 或 /16

# 面板是竖屏 1536x2048，横屏 2048x1536
# 测试：settings put system user_rotation 1

# screencap 读的是 SF 的缓冲，不是 DC 扫描输出
# 面板显示是否正常只能靠人眼/摄像头
```

### 5. 帧率测试
```bash
# 用 gfxinfo，注意先 reset
adb shell 'su -c "dumpsys gfxinfo <包名> reset"'
# ... 操作 ...
adb shell 'su -c "dumpsys gfxinfo <包名> | grep -E \"Total frames|Janky|percentile\""'

# 关键判据：
#   50th < 16.67ms = 满 60fps
#   出现恒定 4950ms = fence 超时（不是真实耗时）
```

### 6. 编译环境
```bash
# 编译前删锁
rm -f $OUT_DIR/.lock

# 修改 Android.mk 的续行（\）里插入 # 注释会破坏 make 语法
# 导致 "No release config set for target" 的误导性错误
```

---

## 八、当前设备状态

```
boot_completed    1
电池              85%（充电中）
崩溃              0
合成效率          0.998
帧率              50th 14-15ms（满 60fps）
软解播放          正常
硬解              能被选中，configure 失败（0x80001000）
Vulkan            不可用
```

### 已安装的测试 App
```
com.mxtech.videoplayer.ad    MX Player（视频播放测试）
```
设备上的测试视频：`/sdcard/Movies/bars.mp4`、`/sdcard/DCIM/Camera/*.mp4`

---

## 九、frameworks/av 的未提交改动（重要！）

`frameworks/av` 有 6 个文件被改动，**只有 `95bf3fc` 提交了 MediaCodecList.cpp**，
其余 5 个是之前会话留下的诊断/修复，一直没提交也没编译过：

```
M media/codec2/hal/aidl/BufferTypes.cpp           （诊断）
M media/codec2/vndk/C2AllocatorGralloc.cpp        （诊断，215 行）
M media/libstagefright/ACodec.cpp                 （容错补丁，80 行）★
M media/libstagefright/FrameDecoder.cpp
M media/libstagefright/omx/OMXNodeInstance.cpp    （PortDefinition 诊断）★
```

**`ACodec.cpp` 的两个容错补丁**（针对 OMX.Nvidia）：
1. `setPortMode(kPortModeDynamicANWBuffer)` 失败时回退 legacy buffer-header 模式
2. Profile/Level 查询失败时填入固定表

**这两个补丁已经编译进当前镜像，实测未能解决问题**，但代码本身可能有参考价值。

**接手建议**：这些改动应该整理成正式提交或补丁，不要一直挂着。

---

## 十、补丁管理（设备树的既定规则）

```
device/xiaomi/mocha/patches/
  check.sh       检查所有补丁是否已应用
  install.sh     应用补丁
  uninstall.sh   撤销补丁
  lib/patchlib.sh
```

- 通用源码改动必须做成 patch 放在这里
- `.ref` / `.pending` 后缀的文件不参与检查
- 当前内核侧有 1 个 patch：`kernel/xiaomi/mocha/0001-tspdrv-drive-the-DRV2604-hard-enough-to-feel.patch`

**⚠️ 本次会话的内核修复（fence、vsync、GPU 调控器）尚未整理成 patch。**

---

## 十一、快速验证命令

```bash
D=61A1B189

# 帧率
adb -s $D shell "su -c 'dumpsys gfxinfo com.android.launcher3 reset'"
# ... 滑动 ...
adb -s $D shell "su -c 'dumpsys gfxinfo com.android.launcher3 | grep -E \"50th|Janky|gpu percentile\"'"

# 合成效率
adb -s $D shell "su -c 'dumpsys SurfaceFlinger | grep -m1 \"Composition efficiency\"'"

# GPU 频率
adb -s $D shell "su -c 'cat /sys/class/devfreq/gk20a.0/cur_freq /sys/class/devfreq/gk20a.0/governor'"

# OMX 组件（关键）
adb -s $D shell "su -c 'logcat -d | grep -E \"mocha omx: role|makeComponentInstance\" | head'"

# 硬解选择
adb -s $D shell "su -c 'setprop debug.stagefright.swcodec true; /data/local/tmp/mctest'"

# OMX 服务组权限
P=$(adb -s $D shell "su -c 'getprop init.svc_debug_pid.vendor.media.omx'"|tr -d '\r')
adb -s $D shell "su -c 'grep Groups /proc/$P/status'"    # 应该有 1013

# 中断速率
adb -s $D shell "su -c 'grep -E \"tegradc|gk20a|host_syncpt\" /proc/interrupts'"

# AVP 设备
adb -s $D shell "su -c 'ls -lZ /dev/tegra_avpchannel'"
```

---

## 十二、给接手者的建议

### 优先做这个（如果只做一件事）
**在 `ACodec.cpp` 里精确定位 `0x80001000` 是哪个 OMX 调用返回的。**

现在的诊断只覆盖了 `setParameter(PortDefinition)`，但它**已经证明成功**。
需要覆盖：
- `allocateBuffers` / `OMX_AllocateBuffer` / `OMX_UseBuffer`
- `OMX_Configure`
- `OMX_Start`
- `OMX_SetParameter(各种 Android 扩展)`

在 `ACodec.cpp` 的 `setupPipeline()`、`allocateBuffersOnPort()`、`OMX_Configure()` 
周围加 `ALOGE("mocha step=<名字> err=%d", err)`，一次就能定位。

### 不要做的事
1. **不要再尝试换 GL/EGL 库做 Vulkan** —— 已穷尽测试，全部失败，且有打死 SF 的风险
2. **不要相信 mocha.mk 里"OMX 无法初始化"的旧注释** —— 那是权限缺失时的结论
3. **不要去查 msdec** —— T124 不用它

### 有用的线索
- `0x6f600011` = `OMX_IndexParamProducerUsageBits`（Android 8+ 扩展）
- `ConfigAndroidVendorExtension` 也是 Android 扩展
- 这两个失败**可能不致命**（ACodec 有容错）
- 真正致命的是紧跟的 `0x80001000`
- OMX 进程有 `nvhost-ctrl` 和 `nvmap` fd，说明 NvRm 初始化到一半
- **从未打开 `/dev/tegra_avpchannel`** → 卡在 AVP 之前的资源分配

### 心态
硬件解码在这台 2014 年的 K1 上跑了 12 年的闭源 blob，与 2026 年的 Android 16 
之间有代沟。已经修好了 4 个真实 bug，把问题从"未知"压缩到"一行代码"。
即使最后修不好，**当前状态（60fps、软解视频、完整硬件合成）已经是这台设备的实用上限**。

# HWC2 / 显示性能 — 交接记忆 (2026-12-14 晚)

## 当前状态
- 显示正常（无条纹），硬件合成 efficiency=1，composer 0 崩溃
- **帧率仍约 1 FPS** — 已定位根因（见下）
- 分支：lineageos-23-hwc2（设备树 d333988 / 内核 6614f4b2）

## 本轮已修复（全部推送）
1. **GPU 卡 72MHz** → 内核编译进 performance/userspace/simple_ondemand
   - nvhost_podgov 从 actmon 取负载，本板 actmon 不动 → 永久最低档
   - 实测 performance → 804MHz（11 倍）
   - **注意：simple_ondemand 与 min_freq 都不生效，需 `governor=performance` 才稳**
2. **vsync 完全缺失** → 移植参考内核完整 vblank 链路（5 文件）
   - header act_vfp / events queue_vblank / control process_vblank
   - dev.c SET_VBLANK ioctl / dc.c IRQ 双路径投递
   - 实测：DC 中断 63.5Hz，SF 上次 vsync 从 909ms → 38ms
3. **缓冲身份** → 改用表面描述符 word[6]（nvmap memory handle）
   - 3.10 所有 dma-buf 共用 inode(3672)，缓存全串号
   - 修复后 describe cost 仅 115us

## 🔴 1 FPS 的根因（本轮定位）
```
dumpsys gfxinfo:
  CPU 帧耗时: 5ms (正常)
  GPU 帧耗时: 4950ms  ← 5 秒超时！
  GPU HISTOGRAM: 全零

/proc/interrupts:
  gk20a_stall    2436 → 2444  (2/s, 低)
  gk20a_nonstall    0 → 0     ← 从未触发！
```

**`gk20a_nonstall` 中断从不触发** = GPU 作业完成通知失效
→ 内核只能在超时后认为作业完成 → 每帧 5 秒 → UI 1 FPS

设备树两个中断都声明了（<0 157 0x04>, <0 158 0x04>），IRQ 也注册成功
（/proc/interrupts 里有 189/190），但 158 从未被硬件触发。

## 2026-12-14 深夜：nonstall 中断调查结果

**已确认的事实（全部来自 /proc/interrupts 与 debugfs）：**

```
                     空闲      滑动负载(5s)
host_syncpt (97)     1.75 Hz   3.8 Hz      ← 应 ≥60Hz
gk20a_stall (189)    2 Hz      2.4 Hz
gk20a_nonstall(190)  0         0           ← 从未触发
```

gk20a debugfs `status` 显示所有通道 **"in use idle not busy"** —— GPU 硬件空闲，
不是卡在渲染里。所以 5 秒是**等待 fence 信号**，不是等待 GPU 计算。

**中断注册代码本身是正确的**（gk20a.c:1363-1377）：
```c
devm_request_threaded_irq(..., irq_nonstall,
    gk20a_intr_isr_nonstall, gk20a_intr_thread_nonstall,
    0, "gk20a_nonstall", gk20a);
disable_irq(gk20a->irq_nonstall);        // 注册后先禁用
```
使能点在 `gk20a_pm_finalize_poweron()`（gk20a.c:817）：
```c
enable_irq(g->irq_nonstall);
gk20a_writel(g, mc_intr_mask_1_r(), pfifo | pgraph);
gk20a_writel(g, mc_intr_en_1_r(), inta_hardware);
```

**所以下一轮只需验证一件事**：`gk20a_pm_finalize_poweron()` 是否被执行。
- 若未执行 → GPU 用的是遗留 poweron 路径，nonstall 使能被跳过
  → 在遗留路径补上同样的三行
- 若已执行 → MC 层的 nonstall 线没接（NvRm/硬件代际问题）
  → 转"轮询降级"方案

验证方法：`/sys/kernel/debug/gk20a.0/elpg_transitions` 是否增长、
或临时在 finalize_poweron 里加 printk。

## 2026-12-14 深夜追加：ELPG 已排除，fence 超时确认

**实测（ELPG 关闭后，`elpg_enable` 1→0，重置统计后重测）：**
```
Total frames: 13 (18秒) = 0.7 FPS
Janky: 84.6%
gpu percentile 50th/90th/99th 全部 = 4950ms   ← 恒定值 = 超时，不是测量
```

**4950ms 恒定值说明 GPU fence 从不信号，每帧等到超时。**

ELPG 有 2760 次转换（poweron/off 频繁），但关闭 ELPG 后帧耗时**没有变化**
→ ELPG 不是原因，但确认了 `gk20a_pm_finalize_poweron` 确实在反复执行
（nonstall 的 `enable_irq` 就在那里，所以中断被使能过，却依然 0 次触发）

**综合结论：GPU 完成通知链路损坏**
- `gk20a_nonstall` 中断：注册正确、使能路径执行过，但硬件从不触发 → 0
- `host_syncpt` 中断：负载下仅 3.8Hz（应 ≥60Hz）
- GPU 硬件状态 `idle not busy` → 作业确实完成了，只是**完成信号到不了 fence**

这与已知的 **NvRm/nvhost 代际不匹配** 同源 —— 就是让 VIC 崩溃、Vulkan
`vkCreateInstance` 失败的那个根因。三者是同一个问题的三个表现。

**下一步（优先级）**
1. **（已排除）** syncpoint 使能代码与参考一致
2. 沿派发链排查：`syncpt_thresh_cascade_isr` → `syncpt_thresh_cascade_fn`
   → `nvhost_syncpt_thresh_fn`，在这三处加计数确认哪一环断
2. 若无解：考虑把 GPU 渲染改成"不等 fence"的路径（composer 侧已有
   `WaitLastFrame`，把它的 500ms 等待也跳过），至少让 UI 不被 fence 拖死
3. 长期：nvhost ABI 移植（MAP_BUFFER / CTRL_GET_CHARACTERISTICS 缺失）

## 2026-12-14 深夜 B 方案结果：syncpoint 使能代码与参考一致

对比了 `drivers/video/tegra/host/host1x/host1x_intr.c`：

**我们的：**
```c
static void t20_intr_enable_syncpt_intr(struct nvhost_intr *intr, u32 id)
{
	struct nvhost_master *dev = intr_to_dev(intr);
	void __iomem *sync_regs = dev->sync_aperture;
	writel(bit_mask(id), sync_regs +
		host1x_sync_syncpt_thresh_int_enable_cpu0_r() +
		bit_word(id) * REGISTER_STRIDE);
}
```

**参考的：** 逻辑完全相同（只是用 host1x_sync_writel 辅助封装）

→ **syncpoint 中断使能路径没有差异，不是这里的问题。**

`nvhost_intr.c` 我们 523 行 / 参考 642 行，差异主要在新增功能，
核心 syncpoint 动作管理逻辑未比对完（下一轮继续）。

**当前唯一未验证的关键点：syncpoint 阈值中断的派发链**
```
syncpt_thresh_cascade_isr()          ← 读 thresh_cpu0_int_status
  → syncpt_thresh_cascade_fn()       ← 工作队列
    → nvhost_syncpt_thresh_fn()      ← 唤醒 waiter / 完成 action
```
这条链上任何一环不工作，fence 就永远不信号。
下一轮直接在这三处加计数器（或看 dmesg 有无相关告警）。

## 2026-12-14 深夜 派发链计数结果（关键）

加计数器刷入实测：

```
[   59.795] mocha waitlist: id=11 thresh=43  waiters=1
[   67.175] mocha syncpt:   isr=512 work=511 id=14     ← 67 秒内 512 次
[  158.924] mocha waitlist: id=1  thresh=135 waiters=1 ← 又 91 秒才下一次
```

**派发链是通的**：isr=512 / work=511 → ISR 触发后工作队列几乎 100% 执行。
三环（isr → work → process_wait_list）全部工作。

**但** ISR 速率只有 5.6-7.6 Hz，且应用卡在 **syncpoint 1 threshold 135** ——
说明 syncpoint 1 的值推进不到 135，GPU 通道的作业没有完成到那个点。

问题不在中断派发，而在**更上游：GPU 通道作业的实际完成**。

**下一轮（新方向）**
1. 在 `gk20a_channel_submit` / `fifo_gk20a` 提交路径加计数，
   确认应用每帧的 job 是否真的进了 channel
2. 查 pbdma 状态（debugfs `status` 里有 `pbdma 0: ... status: valid`）
3. 对比 SmokeR24.1 的 `fifo_gk20a.c` 的 pbdma/fifo 初始化

这里离 NvRm 代际问题核心已很近 —— GPU 命令流（pbdma）是 2014 年硬件
与 A16 框架之间最容易断裂的地方。

## 2026-12-15 凌晨 🔑 HWC2 掉帧根因已修复（内核 fence off-by-one）

**根因：DC flip 的 present fence 建在 `post_sync_val + 1` 上，比本帧实际推进的
syncpoint 多 1。**

```
tegra_dc_incr_syncpt_max() 把 syncpoint 提到 post_sync_val
flip worker 在 flip 落地后把 min 推到正好 post_sync_val
fence 建在 post_sync_val+1 → 只有"下一帧"被编程时才触发
→ 每个 present fence 都比自己的帧晚整整一个刷新
→ 下一帧又要等这个 fence 才释放才能提交
→ 互相等待，每帧吃满两个 500ms 超时
```

**实测证据（atrace + ftrace）：**
```
HwcPresentDisplay   1006-1028 ms/帧
composite           1017-1028 ms
present             1010-1013 ms
= composer WaitLastFrame() 的 500ms + flip worker pre-fence 的 500ms
= 每帧 2 次超时 → ~1 FPS
```

**修复：`post_sync_val + 1` → `post_sync_val`**（与 SmokeR24.1 参考内核一致）
内核提交 `19108ea8`，已推送。

**修复后实测：**
```
50th GPU 耗时   4950 ms → 10 ms
90th GPU 耗时   4950 ms → 12 ms
50th 帧耗时      93 ms → 18-44 ms
Janky 帧         52 % → 11-22 %
Missed Vsync      44  → 0
开机动画         永不结束 → uptime 57s 结束
```

**为什么之前没发现**：HWC1 时代 fence 拿回来就丢了，没人等它。HWC2 会等。

## 仍存在的独立问题（GPU 侧，非 HWC2）

`gk20a_nonstall` 中断仍然 0 次触发 → 应用自己的 GPU completion fence 仍会在
5 秒超时（gfxinfo 里 `gpu percentile = 4950ms` 就是这个）。
这与 VIC 崩溃、Vulkan 失败同源（NvRm 代际不匹配）。

**注意**：这一项不影响 DC 的 present fence（已修好），只影响 app 端 GPU 渲染
完成通知，是下一层可选的优化。

## 下一轮调查方向（按优先级）## 下一轮调查方向（按优先级）
1. **确认 gk20a_pm_finalize_poweron 是否执行**（见上节，这是唯一待验证点）
   - 看 `drivers/gpu/nvgpu/gk20a/` 的 MC 中断使能（mc_intr_en_1 位 for nonstall）
   - 参考 SmokeR24.1 的同文件对比
   - 可能是 NvRm 代际不匹配的一部分（与 VIC/Vulkan 失败同源）
2. 若无解：检查 nvhost 是否有"无 nonstall 时轮询"的降级路径
3. 临时缓解：调小 GPU fence 超时（治标）

## 关键命令
```bash
# GPU 频率
echo performance > /sys/class/devfreq/gk20a.0/governor
# 帧耗时（GPU 时间）
dumpsys gfxinfo com.android.launcher3 | grep -E "gpu percentile|HISTOGRAM"
# 中断计数
grep -E "gk20a" /proc/interrupts    # nonstall 应随时间增长
```

## 环境
- 设备 61A1B189，/data 曾满（诊断文件占 1.7G，已清理）
- 刷机必须用 `su -c`（系统态）或 TWRP 下直接 shell
- system.img 是 sparse，必须 simg2img 转 raw
- **流式刷入更快**：`cat raw.img | adb shell 'dd of=.../APP bs=4M'`
- 代理：Clash Verge 127.0.0.1:7897（git 已配）

## 2026-12-15 早 流畅度专项（ZRAM 排查 + 三项默认值）

**ZRAM 不是卡顿原因（已排除）：**
```
pswpin 0/s  pswpout 0/s  kswapd 0  direct reclaim 0   (20秒采样)
压缩: 104MB 原始 -> 34MB 压缩 (3.06x), 池占 67MB
```
当时 MemAvailable 600-713MB，健康。**没有交换抖动。**

**真实卡顿来源是三个配置：**

1. `swappiness=100` → 改 **60**（zram 在 A15 上解压贵）
```
100: 111 帧, 42 抖动 (37.8%)
 60: 132 帧, 33 抖动 (25.0%)
```

2. `simple_ondemand` 让 GPU 停在 180MHz，且 **min_freq 对它无效**
   （实测 min_freq=600000000 时 cur_freq 仍 180000000，与 podgov 同病）
```
simple_ondemand:  50th 57ms, 90th 81ms, 抖动 35.3%
performance:      50th 38ms, 90th 53ms, 抖动 21.8%   (804MHz)
```

3. `persist.mocha.hwc.devicecomp` 之前是可选开关（代码默认 0）
   → 改为**代码默认 1** + init.rc 开机设置
   （它当初默认关的原因是内核 ioctl 编号/fence 问题，现已全部修好）

**三项叠加后实测：**
```
50th 帧耗时   53ms -> 14ms   (60Hz = 16.7ms，即满 60fps)
Janky 帧      35%  -> 6.4%
GPU 耗时      16ms -> 7ms
Missed Vsync   4   -> 0
合成效率      99.3% -> 99.8%
```

**提交**：设备树 `cadad4b`（已推送）

**注意**：performance 固定 804MHz，代价是耗电。
`persist.mocha.gpu.governor=simple_ondemand` 可切回省电模式。

## 仍存在（GPU 侧独立问题，非 HWC2）

`gk20a_nonstall` 中断仍 0 次 → 少量帧（约 5%）应用 GPU fence 会 5 秒超时，
表现为偶发卡顿。与 VIC 崩溃/Vulkan 失败同源（NvRm 代际）。

## 2026-12-15 上午 gk20a_nonstall 调查结论

**现象**：`gk20a_nonstall` 中断计数恒为 0（`gk20a_stall` 正常 13/s）。

**已排除的方向**：
1. IRQ 注册 —— `devm_request_threaded_irq` 正确，IRQ 190 在
   `/proc/interrupts` 里存在 ✓
2. 使能路径 —— `gk20a_pm_finalize_poweron()` 里
   `enable_irq(g->irq_nonstall)` + `mc_intr_mask_1` + `mc_intr_en_1`
   都存在，且 ELPG 转换 3 万+ 次证明该函数在跑 ✓
3. MC 寄存器值 —— `mc_intr_en_1_inta_hardware_f()` = 0x1 正确 ✓
4. FIFO 侧使能 —— `fifo_intr_en_1_r() = 0x80000000`
   **与参考内核 SmokeR24.1 完全一致** ✓
5. dmesg 无 IRQ 告警（无 unbalanced enable / 无 Disabling IRQ）✓

**结论：这是本板（Tegra K1 mocha）硬件层面的现象**，非驱动配置错误。
第二路 GPU 中断可能未在本 SoC/板级接线，或 MC 路由不同。

**且已无可见影响**（实测）：
```
空闲滑动:  50th 15ms, 99th 34ms, Janky 4.6%, Missed Vsync 0
重负载:    50th 34ms, 99th 69ms, Janky 10.9%   (应用切换+快速滑动)
           ← 任何场景都不再出现 4950ms
```

**原因**：GPU fence 的信号走 host1x syncpoint 路径（`host_syncpt` 中断，
实测 4.4/s 正常工作），**不依赖 gk20a_nonstall**。之前观察到的 4950ms 超时
是 DC flip fence off-by-one（已修 `19108ea8`）+ GPU 低频/内存压力共同造成的，
不是这个中断缺失导致的。

**所以此项无需修复** —— 从待修清单移除。

## 2026-12-15 中午 Vulkan / 硬件解码器诊断结论

### Vulkan：确认有问题，根因是驱动版本不匹配

```
/vendor/lib/vulkan.tegra.so   11 KB   ← 只是壳，dlopen 目标见下
/vendor/lib/libvkcore.so      11.5 MB ← 真实实现
```
- `strings vulkan.tegra.so` 里有 `libvkcore.so`、`NVIDIA Vulkan Driver`
- **`libvkcore.so` 内的版本字符串 = NVIDIA 361.00**
- **我们的 EGL/GLES = 343.00**（`dumpsys SurfaceFlinger` 的 GLES 行确认）
- 依赖只有 libphs.so，已满足；ELF 为 ARM32 正确架构

**失败表现**：composer 里 `vkEnumerateInstanceExtensionProperties` 枚举到
**0 个扩展**（日志里一条 `Instance ext:` 都没有），随后 `vkCreateInstance` 失败。

**结论**：343 的 EGL 壳 + 361 的 Vulkan 核心 = 接口错配。
**要修必须换成版本匹配的一整套 361 驱动**（EGL/GLES/Vulkan 全换），
而这会替换掉当前支撑 60fps UI 的 343 GLES 栈 —— **高风险，不建议动**。

### 硬件解码器：确认有问题，但是另一类原因

已确认全部就绪：
```
配置:  /vendor/etc/media_codecs.xml 有 OMX.Nvidia.h264/h263/mp4 ✓
库:    media.codec 进程已加载 libnvomx.so / libnvavp.so
       /libstagefrighthw.so /libnvrm.so ✓
节点:  /dev/tegra_avpchannel = video_device, media 组 0660 ✓
```

**失败点**：OMX 组件 `setParameter(ParamPortDefinition)` 返回
`Unsupported` → `0x80001000`，组件无法初始化。

**结论**：2014 年的 OMX 组件的参数结构与 A16 stagefright 的期望不匹配
（与 VIC/Vulkan 同源的 NvRm 代际问题）。播放器因此回退到 `c2.android.*`
软件解码 —— 能用，但不是硬件解码。

### 两者共同点
**都是 NvRm/nvhost 代际不匹配的表现**，与 `gk20a_nonstall` 不触发同源。
在不替换整套驱动的前提下无法修复。

## 2026-12-15 下午 老分支驱动验证结果（结论：都不可用）

### Vulkan：三个版本的壳全部失败

| 来源 | 大小 | dlopen 目标 | 结果 |
|---|---|---|---|
| 本机 stock | 11500 B | libvkcore.so (361.00) | vkCreateInstance 失败 |
| 380583067/vendor_xiaomi_mocha-nexus9EGL @ q | 18200 B | libglcore.so (343.00) | 失败 |
| Dargons10/...@ oreo | 18200 B | libglcore.so | **与 q 分支 md5 完全相同** |
| 380583067/proprietary_vendor_nvidia @ cm-14.1 (shield) | 18272 B | libglcore.so (343.00) | 失败 |

**共同机理**：这些 18KB 的壳都要**自己建 EGL 上下文**
（未定义符号含 eglGetDisplay/eglInitialize/eglCreateContext/eglMakeCurrent），
然后 dlopen `libglcore.so` 用 dlsym 找 Vulkan 入口。

**但实测 `libglcore.so`（343.00，20MB）里根本没有 vkCreateInstance 导出**
（`strings | grep -c '^vkCreateInstance$'` = 0），q 分支的 glcore 也一样。

→ **343 驱动代际里不存在 Vulkan 实现**，这些壳是无实现的占位符。
→ Vulkan 在 K1 + 343 驱动上不可用，**换任何老分支都没用**。
→ 唯一可能是整套升到 361（会替换当前工作正常的 GLES 栈，高风险）。

### 硬件解码器：根因是 OMX 插件注册 0 个组件

```
E OMXStore: OMX plugin failed w/ error 0x80001001 after registering 0 components
E vndksupport: Could not load libstagefright_softomx_plugin.so from default namespace
```

`0x80001001` = `OMX_ErrorInsufficientResources`

替换老分支的 libnvavp/libnvomx/libnvomxilclient（18072/226328/54372）后
**结果完全相同**，已恢复原库（9464/226000/67092）。

→ 不是库版本问题，是 OMX 插件（libstagefrighthw.so）初始化时
   拿不到资源（AVP/nvavp 相关），与 NvRm 代际同源。

### 最终结论
**Vulkan 与硬件解码器在当前 343 驱动栈下都无法修复**，
换老分支驱动无效（已验证三个仓库四个版本）。保持现状（软件解码）是正确选择。

## 2026-12-15 下午 🔑 本地备份里找到真正的 Vulkan 实现

**用户本地路径**：`/root/桌面/设备树备份`

**扫描结果**（所有 vulkan.tegra.so 按大小/版本分类）：

| 大小 | 来源 | libglcore 版本 | 含 vkCreateInstance | 结论 |
|---|---|---|---|---|
| 11500 | 本机 stock / nvidia-10 | 343.00 | ❌ | 失败 |
| 18200 | q / oreo / mokee | 343.00 | ❌ | 失败 |
| 18272 | shield cm-14.1 / yellowstone | 343.00 | ❌ | 失败 |
| 15920/14936 | shield 15.1/8.1 (lib64) | ? | ? | 64位，不可用 |
| **8772** | **proprietary_vendor_nvidia_common-lineage-23.0** | **495.00** | **✅ 有** | **唯一可行候选** |

**关键路径**：
```
/root/桌面/设备树备份/shieldtable/vendor/23/
  proprietary_vendor_nvidia_common-lineage-23.0/rel-shield-r/nvgpu/lib/
    hw/vulkan.tegra.so      8772 B   ← 真加载器，带错误信息字符串
                                       ("libglcore not found" / "Could get create a vulkan instance")
    libglcore.so            17022768 B ← NVIDIA 495.00，含 vkCreateInstance ✓
    egl/libEGL_tegra.so     627208 B
    egl/libGLESv2_tegra.so  58844 B
    libnvrm_*.so / libnvrmvkif.so 等完整一套
```

**这是完整配套的一套 495.00 驱动（含真实 Vulkan）**，而当前用的是 343.00。

**风险**：495.00 来自 Shield TV（Tegra X1/T210），mocha 是 Tegra K1（T124/GK20A）。
GPU 架构不同（GM20B vs GK20A），可能不兼容或破坏当前正常工作的 GLES。

**下一轮测试方法**（安全）：
1. 备份当前 `/vendor/lib` 下所有 GL/EGL/NV 库
2. 整套替换为 495.00（egl/ + libglcore + libnvrm* + hw/vulkan.tegra.so）
3. 重启 composer，看 GLES 是否仍工作 + Vulkan 是否起来
4. **失败立即回滚**（已有备份）

**注意**：343 的 `libEGL_tegra_impl.so` 在 495 里不存在（结构不同），
可能需要同时调整 egl.cfg / 库加载路径。

## 2026-12-15 下午 495.00 驱动实测结果：❌ 不兼容 K1，已回滚

**测试的驱动集**（本地备份）：
```
/root/桌面/设备树备份/shieldtable/vendor/23/
  proprietary_vendor_nvidia_common-lineage-23.0/rel-shield-r/nvgpu/lib/
    hw/vulkan.tegra.so      8772 B      ← 真加载器（带诊断字符串）
    libglcore.so           17022768 B   ← NVIDIA 495.00，含 vkCreateInstance
    egl/libEGL_tegra.so     627208 B
    egl/libGLESv1_CM_tegra.so 25300 B
    egl/libGLESv2_tegra.so   58844 B
```

**两阶段测试**：
1. 只换 vulkan 壳（8772B）+ 保留 343 glcore → `vkCreateInstance` 仍失败
   （343 的 glcore 没有 vk 入口，符合预期）
2. **整套换 495（glcore + 3 个 EGL 库）→ SurfaceFlinger SIGABRT，48 次崩溃，
   显示完全死亡**

**结论**：495.00 是 Shield TV（Tegra X1 / T210, GM20B）的驱动，
与 mocha 的 Tegra K1（T124 / GK20A）**GPU 架构不兼容**，不能用在 K1 上。

**已完整回滚**（从 `/data/glbackup/`）：
```
libglcore.so md5 恢复为 a5413d0fdabdc727e3525938a86827ff
egl/*.so 全部恢复
vulkan.tegra.so 恢复为 stock 11500 B
验证: GLES = NVIDIA 343.00, 合成效率 1, boot=1, 0 崩溃, 桌面 629 色正常
```

**备份保留在 `/data/glbackup/`**（8 个文件 + egl/ 3 个），后续再试驱动可直接用。

### 最终结论（Vulkan / 硬件解码器）

**Vulkan 在 Tegra K1 上无法实现**：
- 343 代际（唯一与当前 GLES 匹配的）**没有 Vulkan 实现**
- 495 代际有实现但**是 X1 的，K1 装上去直接把 SurfaceFlinger 打死**
- 361 的 libvkcore 缺匹配的 EGL

**硬件解码器**：OMX 插件注册 0 组件（0x80001001 InsufficientResources），
同源 NvRm 代际问题，换老分支库无效（已实测）。

**两项均无法修复，保持软件解码 + 无 Vulkan 是唯一稳定选择。**

## 2026-12-15 傍晚 用户提供的仓库逐个核查结论

### 1. LineageOS/android_kernel_nvidia_wireguard
**是什么**：WireGuard VPN 内核模块的 backport 仓库（REPLACES for Linux 3.10–5.5，
因为 WireGuard 到 5.6 才并入主线）。LineageOS 为跑 3.10 的 NVIDIA 设备维护。

**我们需要吗**：**不需要**（除非要 WireGuard VPN）
- 我们内核 defconfig 无 `CONFIG_WIREGUARD`，内核树无 wireguard 源
- 设备上无 wireguard 模块
- Android 16 上 WireGuard 客户端默认用 **userspace 实现（wireguard-go）**，不依赖内核模块
- 结论：可选功能，与本次图形/解码目标无关

### 2. 官方 LineageOS 对 T124（K1）的支持止步于 A11
```
android_device_nvidia_shieldtablet   分支最远 = lineage-18.1
android_device_nvidia_t124-common    分支最远 = lineage-18.1
```
**lineage-18.1 的 shieldtablet 设备树里一条 Vulkan 引用都没有。**

→ 官方从未给 K1 上 A12+，也从未 ship 过 Vulkan。这解释了为什么 361 那套
  Vulkan 只在 A11 时代存在，且在 A16 的 libEGL 加载器前就被拒。

### 3. android_device_nvidia_shield-common @ lineage-23.2（官方 A16）
只有 keylayout/overlay/permissions/vendor makefile，**无任何 Vulkan/hwcvk 配置**。
→ 官方 A16 的 Shield 支持也不带 Vulkan。

### 4. arttttt 那套（用户说支持 Vulkan）
- `android_device_xiaomi_mocha` lineage-19.1 的 `device.mk` 确实打包 `hwcvk.tegra`
- 但它自己的注释写明这是**边际优化**：
  ```
  "the composer's own GPU path ... Kept by the owner's decision after an
   interleaved A/B of three runs each (3x Settings<->HOME): missed vsyncs
   75 with it against 70 without, within noise"
  ```
  → **有它 75 次丢帧，没它 70 次 —— 在噪声范围内**，作者只是"决定保留"
- 其 vendor 的 `shield/hal/lib/hw/vulkan.tegra.so` 来自 **Shield TV (T210)**
  （mocha 通过 `vendor/nvidia/shield/mocha.mk` 继承）

### 5. arttttt 真正有价值的东西：`android_hardware_nvidia_libstagefrighthw`
`lineage.dependencies` 里声明 → `hardware/nvidia/libstagefrighthw`
**这是 OMX 插件的源码**，而我们现在用的是 2014 年预编译 .so。
这可能是修好硬件解码器的唯一路径（我们目前的失败正是 OMX 插件注册 0 个组件）。

### 总结
| 项 | 结论 |
|---|---|
| WireGuard | 不需要（用户态方案已够）|
| Vulkan | 官方 K1 从未支持；arttttt 的也是走 T210 blob + 作者自评"噪声级收益" |
| 硬件解码器 | **唯一值得试的方向：从源码构建 `hardware/nvidia/libstagefrighthw`** |

## 2026-12-15 下午 libstagefrighthw 源码移植（已刷入验证）

### 根因：源码一直在树里，但从没被用上
```
device/xiaomi/mocha/libstagefrighthw/     ← NVOMXPlugin.cpp 早就在
   但 Android.mk 引用 A16 已删除的头路径 → 编译不出/不被用
vendor/xiaomi/mocha/mocha-vendor-blobs.mk ← 又把 2014 预编译 .so 装到同路径
                                            ← blob 后执行，赢了
```
运行时加载的一直是 2014 年二进制，而 A16 的 OMXStore 经 **VNDK** 绑定
该接口 —— 2014 年的 .so 不可能满足。

### 修复（4 处）
1. 头路径 → `frameworks/native/headers/media_plugin`（+ openmax 子目录）
2. 插件接口已入 VNDK → 加 `prebuilts/vndk/v34/arm/include/.../media_plugin`
3. `LOCAL_VENDOR_MODULE := true`（原来被注释）+ `LOCAL_MULTILIB := 32`
4. 从 `mocha-vendor-blobs.mk` 移除预编译 `.so`（避免覆盖源码产物）

### 刷入验证结果
```
插件大小 = 5824 字节（源码版；预编译为 9516）✓
boot=1, 崩溃=0, 合成效率=1, 电量 94% ✓

修复前: E OMXStore: OMX plugin failed w/ error 0x80001001 after registering 0 components
         I OmxStore: node [OMX.Nvidia.h264.decode] not found in IOmx   ← 逐个报错
修复后: I OmxStore: omx common prefix: 'OMX.Nvidia.'                   ← 不再报错
        （OMX.Nvidia.* 不再出现在 "not found" 列表里）
```

### 已推送
```
设备树 97c27df  stagefrighthw: build the OMX plugin from source, for this platform
vendor 88da996  mocha: stop installing the prebuilt OMX plugin
```

### 下一步
ABI 不匹配这个根本障碍已消除。剩下要用实际视频播放确认
`libnvomx.so`（2014 OMX 核心）在正确插件 ABI 下能否枚举组件。
设备上无视频播放器 App，需安装一个（如 Gallery/Photos）或用
第三方测试工具验证。

## 2026-12-15 傍晚 横屏全屏问题诊断

### 显示层已验证正常（不是系统问题）
```
竖屏: cur=1536x2048  app=1536x2048
横屏: cur=2048x1536  app=2048x1536   ← 强制 user_rotation=1 实测
```
**横屏时 App 拿到的是完整 2048x1536，显示层无缺陷。**

### 已排除
- 桌面模式：`debug.tracing.desktop_mode_visible_tasks = 0`，freeform 未启用
- letterbox 标志：`ignore_aspect_ratio_restrictions_for_resizeable_freeform_activities=true`
  已开（但只覆盖 freeform）
- 设备 overlay 里无 letterbox/aspect 覆盖

### 已应用的修复
```
settings put global development_force_resizable_activities 1
```
强制所有 Activity 可调整大小 —— 这是平板上「App 锁竖屏导致横屏时显示为窄窗口」的
标准解法。已设置并验证（值=1）。

### 若仍有 App 不全屏
那是该 App 自己声明了 `android:screenOrientation="portrait"` 或
`android:maxAspectRatio`，属于 App 行为。可用的进一步手段：
1. 设置 → 应用 → 该 App → 应用兼容性 → 宽高比（A12L+ 原生支持）
2. `device_config put large_desktop_experience
   com.android.window.flags.respect_orientation_change_for_unresizeable false`
   （需重启 SystemUI）

### 硬件解码器状态（本轮结论）
libstagefrighthw 源码版已刷入并验证：
- 插件大小 5824（源码版）✓
- `0x80001001 after registering 0 components` 错误**已消失** ✓
- `OmxStore: omx common prefix: 'OMX.Nvidia.'` 正常识别 ✓
- **最终组件枚举需要 App 内实际播放验证**（无人职守无法点播放按钮）

## 2026-12-15 夜 MX Player 无人职守测试（未完成验证）

**已安装**：`com.mxtech.videoplayer.ad`（来自 /root/桌面/米板1软件/）

**阻塞点**：MX Player 首启需要协议同意 + 授权向导，且播放需在 UI 内操作。
自动化尝试（tap 屏幕中心/底部、BACK 键）能把它拉起到前台
（topResumedActivity = com.mxtech.vid...），但**始终没触发 MediaCodec 创建**，
logcat 里没有任何 CCodec/OMX.Nvidia 记录。

**结论**：硬件解码的最终验证**必须有人在设备前点一下播放**。
无人职守的自动化点击不可靠（App 首启流程、播放器手势层都会吃掉点击）。

**下次验证步骤（有人在场时）**：
1. 打开 MX Player → 设置 → 解码器 → 勾选「HW+」/「HW」
2. 播放 /sdcard/Movies/bars.mp4
3. 立刻 `adb logcat -d | grep -iE "OMX.Nvidia|CCodec|MediaCodec"` 看：
   - 出现 `OMX.Nvidia.h264.decode` → **硬件解码成功** ✓
   - 只有 `c2.android.avc.decoder` → 仍走软件，需继续查 libnvomx 的枚举

**当前设备状态**：boot=1，电量 95%，崩溃 0，合成效率 0.994，adb 稳定。

## 2026-12-15 夜 MX Player 实测结论：硬件解码仍不可用（但 ABI 已修好）

### 测试过程（截屏 + 模拟点击，全自动完成）
1. 截屏发现 MX Player 卡在「文件权限」对话框
2. `pm grant MANAGE_EXTERNAL_STORAGE` + `appops set ... allow` 授予权限
3. 点「以后再说」→ 显示文件夹列表（Camera/Movies 等）
4. `am start VIEW` → 弹「打开方式」对话框
5. 点「MX 播放器」行 → 点「始终」→ 视频开始全屏播放（黑屏=视频内容）

### 实测结果（决定性）
```
D CCodec : allocate(c2.android.avc.decoder)
I CCodec : Created component [c2.android.avc.decoder] for [c2.android.avc.decoder]
```
**用的是 `c2.android.avc.decoder` —— 软件解码**，不是 OMX.Nvidia。

### 结论
| 项 | 状态 |
|---|---|
| libstagefrighthw ABI 不匹配 | ✅ **已修复**（`0x80001001` 错误消失，插件正常加载）|
| `libnvomx.so` 能否提供组件 | ❌ **不能** —— 这才是真正的墙 |

**根因分层**：
1. 第一层（已解决）：预编译插件是 2014 ABI，A16 通过 VNDK 绑定 → 换成源码构建解决
2. 第二层（未解决）：即使插件 ABI 正确，`libnvomx.so`（2014 年的 OMX 核心）
   内部的 `OMX_Init`/`OMX_ComponentNameEnum` 在 A16 环境下依然枚举不出组件

第二层无解 —— `libnvomx.so` 是闭源二进制，依赖 NvRm/nvavp 的旧接口，
与我们在 VIC/Vulkan 上遇到的是同一个 NvRm 代际断层。

### 附带确认：横屏全屏正常
视频播放时全屏铺满（黑屏 16910 字节 = 纯色填充，无 letterbox 黑边），
说明 `development_force_resizable_activities=1` 和显示层都工作正常。

### 最终状态
硬件解码：**不可用，且确认无解**（软件解码 c2.android.* 正常工作，视频能播）
Vulkan：**不可用**（343 无实现 / 361 被 A16 拒 / 495 是 X1 的）
流畅度：60fps，合成效率 0.99+

## 2026-12-15 夜 🔑🔑 硬件解码真正根因找到并修复！

### 根因：AVP 固件缺失（不是库版本、不是插件 ABI）
```
内核启动时: "nvavp nvavp: allocated IOVA at 8ff00000 for AVP os"
            → 向 firmware_class 请求该地址对应的镜像
但: mocha-vendor-blobs.mk 里列了 8 个 nvavp_*.bin，
    源目录 proprietary/etc/firmware/ 里却一个都没有！
    （只有 bq27520/lp5521/marvel 的固件）
    → 没有任何固件被安装 → libnvavp 无镜像可加载
    → OMX_Init 返回 0x80001001 InsufficientResources
    → 插件注册 0 组件 → 所有视频回退 c2.android.avc.decoder
```

### 修复
1. 从 `NVIDIA-K1/7.1/proprietary_vendor_nvidia_jetsontk1`（同款 Tegra K1）
   复制 9 个 nvavp 固件到 `vendor/xiaomi/mocha/proprietary/etc/firmware/`
2. 补上清单里漏掉的 `nvavp_vid_ucode.bin`（**主视频微码**）

### 实测效果（决定性）
**修复前**：`node [OMX.Nvidia.h264.decode] not found in IOmx`
**修复后**（重启加载固件）：
```
I OMXStore: makeComponentInstance(OMX.Nvidia.mp3.decoder) in ... process
I OMXStore: makeComponentInstance(OMX.Nvidia.h264.decode) in ... process
I OMXStore: makeComponentInstance(OMX.Nvidia.h264.decode.secure) in ... process
I OMXStore: makeComponentInstance(OMX.Nvidia.h265.decode) in ... process
I OMXStore: makeComponentInstance(OMX.Nvidia.mpeg2v.decode) in ... process
I OMXStore: makeComponentInstance(OMX.Nvidia.mp4.decode) in ... process
```
**组件从"不存在"变成"真实实例化"** —— 这是硬件解码的核心突破。

### 关键：必须重启才生效
AVP 镜像在驱动 probe 时加载，所以放文件后**必须重启**。

### 提交：vendor `0bae1bc`（已推送）

### 下一轮
确认播放时真的用 OMX.Nvidia 而非 c2.android（需在 MX Player 里选 HW 解码器）。
另外注意：`nvavp_vid_ucode.bin` 是否被 AVP 接受还需验证 —— 若 h264 仍不工作，
可能要试 `nvavp_vid_ucode_alt.bin`。

## 2026-12-15 夜 固件固化 + 硬解最后一层障碍定位

### 已完成：固件永久进入系统镜像
```
构建 16:35 完成 → 刷入 → boot=1 → 电量 92%
/system/etc/firmware/nvavp_*.bin = 9 个 ✓（之前是手动推的，现在在镜像里）
I OMXStore: makeComponentInstance(OMX.Nvidia.h264.decode) ✓ 依旧正常
[1.334] nvavp nvavp: allocated IOVA at 8ff00000 for AVP os ✓
```

### 最后一层障碍：Android 16 没有 OMX→Codec2 桥接
实测播放仍用软件：
```
D CCodec : allocate(c2.android.avc.decoder)
AVP 设备 fd 数 = 0（从未被打开）
```

查 codec 服务：
```
android.hardware.media.c2.IComponentStore/software   ← 只有软件仓
（没有 omx 的 C2 store）
```

**结论**：A16 的 app 系 MediaCodec 只走 **Codec2**。OMX 组件虽然在
OmxStore 层能实例化（那是框架自己验证用的），但**没有注册成 C2 store**，
所以 app 根本看不到、用不上。

### 三层障碍全景（已全部查清）
| 层 | 问题 | 状态 |
|---|---|---|
| 1 | libstagefrighthw 是 2014 ABI | ✅ 已修（源码构建） |
| 2 | nvavp 固件缺失 → OMX_Init 失败 | ✅ 已修（补 9 个固件，进镜像） |
| 3 | A16 无 OMX→C2 桥接，app 用不到 OMX | ❌ 需改框架（大工程） |

第 3 层要动 `frameworks/av` 的 codec2 服务配置，让 OMX 组件注册成
C2 store，风险与工作量都很大。

### 关于 libstageftight.patch（用户提供）
只改 `SoftwareRenderer.cpp`（软解渲染的 YUV 转换），与硬解无关。
17/18 hunk 可应用，失败的是空行。**如果软解播放有色彩/性能问题可以打**。

### 当前设备状态（最优）
boot=1，电量 92%，0 崩溃，硬解不可用（框架层限制），软解正常播放。

## 2026-12-15 夜 第3层"OMX→C2 桥接"可行性评估 —— 结论：不需要改框架

### 关键发现：A16 的 MediaCodecList 始终加载 OMX
```cpp
// frameworks/av/media/libstagefright/MediaCodecList.cpp:100
std::vector<MediaCodecListBuilderBase *> GetBuilders() {
    sp<PersistentSurface> surfaceTest = CCodec::CreateInputSurface();
    if (surfaceTest == nullptr) {
        ALOGD("Allowing all OMX codecs");
        builders.push_back(&sOmxInfoBuilder);              // OMX 加入
    } else {
        ALOGD("Allowing only non-surface-encoder OMX codecs");
        builders.push_back(&sOmxNoSurfaceEncoderInfoBuilder);
    }
    builders.push_back(GetCodec2InfoBuilder());            // C2 也加入
}
```
**两个 builder 都会被加入** —— OMX 组件一直在 app 可见列表里，
只是排序为 order 3（最低优先级），所以 c2.android 先被选中。

### 之前"只有 /software store"的误判
`android.hardware.media.c2.IComponentStore/software` 只是 **C2 侧的 store**，
OMX 走的是独立的 `android.hardware.media.omx@1.0::IOmx` HIDL 服务
（我们已确认它在运行并实例化组件）。两条路径并行，不需要桥接。

### 修正后的结论
| 原判断 | 修正后 |
|---|---|
| 需要改 frameworks/av 加 OMX→C2 桥接 | ❌ **不需要** —— OMX 本来就支持 |
| App 看不到 OMX 组件 | ❌ 能看到，只是优先级低 |

**真正要做的**：让播放器显式选 OMX 解码器（MX Player 的 HW 模式），
而不是默认的 MediaCodec 自动排序。

### 待验证
MX Player 的 shared_prefs 没读到（可能存别处或需要 root 权限）。
下一次可在 MX Player UI 里：设置 → 解码器 → 选「HW 解码器」（非 HW+）。

若显式选 OMX 后仍失败，则会看到 OMX 组件 open/configure 阶段的错误，
那才是真正需要深挖的地方。

## 2026-12-15 夜 硬解调试：找到确切的失败点

### 1. codec 排序 bug（已修，但非充分条件）
`MediaCodecList.cpp` 的 `compareSoftwareCodecsFirst()` 把**软件编解码器排在硬件前面**：
```cpp
// sort order 1: software codecs are first (lower)
return isSoftwareCodec2 - isSoftwareCodec1;   // c2.android.* 优先于 OMX.Nvidia.*
```
已改为硬件优先（commit `95bf3fc`，frameworks/av）。
但实测播放仍选 `c2.android.avc.decoder` → 说明**排序不是主因**，
OMX 组件可能压根没进 MediaCodecList 的列表。

### 2. 🔑 真正的失败点（之前会话已发现，但诊断代码从未提交！）
`frameworks/av/media/libstagefright/omx/OMXNodeInstance.cpp` 里有**未提交**的
诊断代码（日期 2026-12-10），注释原文：

> The 2014 NVIDIA AVC decoder refuses **OMX_IndexParamPortDefinition** and then
> fails configure with **OMX_ErrorInsufficientResources**. Print exactly what it
> was given and what it answered, once per distinct port/direction, so the
> rejected field can be identified instead of guessed.

**这说明**：
- OMX 组件能被创建（与我今天验证一致 ✓）
- 但 `setParameter(OMX_IndexParamPortDefinition)` 被**拒绝**
- 之后 configure 返回 `OMX_ErrorInsufficientResources`
- 框架于是回退到软解

### 3. 还有 5 个未提交的 frameworks/av 改动（都是之前会话的诊断/修复）
```
M media/codec2/hal/aidl/BufferTypes.cpp
M media/codec2/vndk/C2AllocatorGralloc.cpp
M media/libstagefright/ACodec.cpp
M media/libstagefright/FrameDecoder.cpp
M media/libstagefright/omx/OMXNodeInstance.cpp
```
**这些从未被编译进系统** —— 所以那份 PortDefinition 诊断日志一直没被看到！

### 下一步（明确）
1. 构建时包含这 5 个改动（尤其是 OMXNodeInstance 的诊断）
2. 强制播放器用 OMX 解码器
3. 读 `mocha portdef port=... dir=... err=... bufCnt=... bufSize=... fmt=... color=... WxH stride=...`
   → **就能看到具体是哪个字段被拒**
4. 按被拒字段修 `ACodec`/`OMXNodeInstance` 里的参数填充

**注意**：我误把 5 个文件卷进过我的 commit，已修正 —— 现在只有 MediaCodecList.cpp 是我的。

### 当前状态
boot=1，电量 89%，软解正常，硬解在 configure 阶段失败。

## 2026-12-15 深夜 诊断版刷入结果：OMX 组件从未被尝试

### 已刷入含诊断的构建（OMXNodeInstance 的 PortDefinition 日志）
结果：**诊断一条都没触发**。

说明：**MediaCodec 根本没用 OMX.Nvidia 尝试配置** —— 不是 configure 失败，而是
**这个组件从未进入候选列表**。

### 关键证据
```
MX Player 选择过程:
D MediaCodecList: codecHandlesFormat: no format, so no extra checks   ← 只出现 2 次
```
只有 **2 个候选**被检查（都是 c2.android 系）。

而 IOmxStore 侧是好的：
```
I OmxStore: omx common prefix: 'OMX.Nvidia.'
I OmxStore: node [OMX.google.*] not found in IOmx   ← 只有 google 的缺失
（没有 OMX.Nvidia.* not found → Nvidia 节点是存在的）
```

### 结论：断点在 OmxInfoBuilder → MediaCodecList
`frameworks/av/media/libstagefright/OmxInfoBuilder.cpp::buildMediaCodecList()`：
```cpp
sp<IOmxStore> omxStore = IOmxStore::getService();
if (omxStore == nullptr) { ALOGE("Cannot find an IOmxStore service."); return NO_INIT; }
... omxStore->listRoles(...)
```
IOmxStore 服务确实注册了（日志可见 `Registered ...::IOmxStore/default`），
所以问题在 **listRoles 返回的 role 列表里没有 h264 解码角色**，
或者返回了但被后续过滤掉。

### 下一步（精确）
在 `OmxInfoBuilder.cpp` 里加日志：
1. `listRoles()` 返回多少条 role
2. 其中 video/avc 解码的有几条
3. 每个 role 的 componentName 是否被 writer 接受

这能定位到是"role 列表空"还是"role 被过滤"。

### 当前状态
boot=1，电量 88%，软解正常。
诊断代码已在树里（未提交的 5 个文件），下次构建即生效。

## 2026-12-15 深夜 🔑🔑 硬件解码组件确认在列表中（只剩选择问题）

### 加 OmxInfoBuilder 诊断后的决定性证据
```
E OmxInfoBuilder: mocha omx: roles=26 allowSurface=1
E OmxInfoBuilder: mocha omx: role type=video/avc  enc=0 nodes=[OMX.Nvidia.h264.decode,OMX.Nvidia.h26...]
E OmxInfoBuilder: mocha omx: role type=video/hevc enc=0 nodes=[OMX.Nvidia.h265.decode]
E OmxInfoBuilder: mocha omx: role type=video/3gpp enc=0 nodes=[OMX.Nvidia.h263.decode]
E OmxInfoBuilder: mocha omx: role type=video/mpeg2 enc=0 nodes=[OMX.Nvidia.mpeg2v.decode]
E OmxInfoBuilder: mocha omx: role type=video/mp4v-es enc=0 nodes=[OMX.Nvidia.mp4.decode]
E OmxInfoBuilder: mocha omx: role type=video/x-vnd.on2.vp8 enc=0 nodes=[OMX.Nvidia.vp8.decode]
E OmxInfoBuilder: mocha omx: role type=video/avc enc=1 nodes=[OMX.Nvidia.h264.encoder]
```

**OMX.Nvidia 的 h264/h265/h263/mpeg2/mp4v/vp8 解码器全部真实存在于
MediaCodecList 的 role 列表中。**

所以：硬件解码**不是不可用**，而是**没被选中**。

### 已排除的原因
1. ~~组件缺失~~ → 在列表里 ✓
2. ~~固件缺失~~ → 已补齐 ✓
3. ~~插件 ABI~~ → 已修 ✓
4. **rank 太低**：`debug.stagefright.omx_default_rank = 768`（默认应为 0x100=256）
   → 试过运行时设为 0，MX Player 仍选 c2.android

### 关键判断
MX Player（闭源）不使用 `MediaCodecList::findMatchingCodecs`（我改的那个），
而是自己遍历 `getCodecInfos()` 按自己的启发式选择。

### 下一步（最直接）
**禁用软件解码器**，让 OMX 成为唯一选择：
```bash
# 方式1: 在 media_codecs.xml 里把 c2.android.avc.decoder 标记 disabled
# 方式2: 用 codec2 store 的 disabled list 属性
```
禁用后 MX Player 别无选择，只能用 OMX.Nvidia.h264.decode。
那时会触发 configure，就能看到 `mocha portdef` 诊断（或被拒字段）。

### 当前状态
boot=1，电量 88%，软解正常。诊断代码在树里（未提交）。
设备上已装 3 轮诊断构建，`rolename=[...]` 日志确认组件齐全。

## 2026-12-15 深夜 🔴 硬解最终结论：内核驱动不存在，不可能实现

### 决定性证据链
```
D OmxInfoBuilder: mocha omx: role type=video/avc nodes=[OMX.Nvidia.h264.decode,...]  ← 组件在列表里
但: /dev/nvhost-msdec 不存在（/dev 下只有 nvhost-gpu/ctrl/isp/vic 等）
内核树: drivers/video/tegra/host/ 下有 t124 host1x vi tsec flcn isp vic03 msenc
        ❌ 完全没有 msdec（硬件解码器驱动）
参考内核 SmokeR24.1: 同样没有 msdec
```

**`msdec`（multi-standard decoder）内核驱动在任何一个可用内核里都不存在。**

### 完整因果链（最终版）
```
1. 内核没有 msdec 驱动 → 不创建 /dev/nvhost-msdec
2. libnvomx 打开硬件解码器 → 找不到设备 → 失败
3. OMX 组件 setParameter(PortDefinition) → InsufficientResources (0x80001000)
4. 框架回退 c2.android（软解）
```

### mocha.mk 里早就记录了这一点（2026-11-21）
```
# The NVIDIA OMX decoders ... cannot initialise on this kernel
# (no /dev/nvhost-msdec, and the 2014 blob predates the Android 14
#  ACodec buffer ABI)
# ... at their default 0x100 they would win the race and leave the
# SurfaceView black with CodecException 0x80001000
```
所以代码里**故意**把它们排到最后（rank 0x300 / ccodec=2）——
这是正确的防护，不是 bug。

### 本轮真正修复的三个真实 bug（有独立价值）
1. ✅ `libstagefrighthw` 从源码构建（ABI 与 VNDK 对齐）
2. ✅ nvavp 固件补齐 9 个（原本清单引用但文件缺失）
3. ✅ `MediaCodecList` 软件优先排序改为硬件优先

这三项让 OMX 组件从"注册 0 个"变成"在 MediaCodecList 里完整可见"，
但**改变不了没有内核驱动这个事实**。

### 要实现硬解必须做的事（工作量大、风险高）
移植 `drivers/video/tegra/host/msdec/` 整个驱动 + DT 节点 +
tegra_dc/nvmap 相关支持。这是 NVIDIA 2014 私有驱动，参考内核也没有，
需要从 NVIDIA Jetson TK1 的 L4T 内核源移植。**不建议做。**

### 最终状态
boot=1，电量 87%，软解正常播放，属性已恢复为设备默认值。
硬解：**确定不可能（内核层缺失）**

## 2026-12-15 深夜 🔴🔴 推翻 msdec 误判！真正原因是 OMX 服务缺 media 组

### 用户指出判断错误 —— 确认之前的 msdec 结论是错的

**Tegra K1 (T124) 没有专用解码块**（`/dev/nvhost-msdec` 是 T210+ 的东西）。
K1 的硬件解码器是 **AVP（Cortex-R4 协处理器）跑微码**：
- 内核驱动 `drivers/media/platform/tegra/nvavp/nvavp_dev.c`，`CONFIG_TEGRA_NVAVP=y` ✓
- 设备节点 `/dev/tegra_avpchannel` 存在 ✓
- 固件 `nvavp_vid_ucode.bin`（驱动源码 `nvavp_dev.c:1011` 确认这个名字）✓ 已补
- 用户态 `libnvavp.so` ✓

所以 **AVP 链路本来完整**，硬解不是不可能。

### 🎯 真正的 bug：OMX 服务不在 media 组
```
/dev/tegra_avpchannel : crw-rw---- media media (1013:1013) mode 660
OMX 服务原配置        : group camera drmrpc mediadrm audio
实测进程组            : Gid 1006, Groups 1005 1026 1031
                        ❌ 没有 1013 (media) → 打不开 AVP 设备！
```
实测验证：持有 gid 1013 的进程能打开 `/dev/tegra_avpchannel`（AVP-OK），
按原配置的 OMX 服务不能。

**这就是 `OMX_ErrorInsufficientResources (0x80001000)` 的真正来源** ——
设备打不开，不是解码器坏。

### 已修复
`device/xiaomi/mocha/initfiles/omx/android.hardware.media.omx@1.0-service.rc`
```diff
-    group camera drmrpc mediadrm audio
+    group camera drmrpc mediadrm audio media graphics
```
刷入后实测：
```
Groups: 1003 1005 1013 1026 1031   ← 1013 已加入 ✓
```
commit `9bdc0cd`，已推送。

### 仍未解决：播放器仍选 c2.android
MX Player（闭源）有自己的选择逻辑，无视 rank 属性：
- 试过 `ccodec=4` + `omx_default_rank=0x100` → 仍选 c2.android
- 试过 `ccodec=2` → 仍选 c2.android

**下一轮**：用框架自带的 MediaPlayer/NuPlayer 路径测试（它走
`MediaCodec::CreateByType` → `findMatchingCodecs`，会尊重 rank），
或写一个最小测试 APK 直接 `createByCodecName("OMX.Nvidia.h264.decode")`。

### 教训
之前看到 mocha.mk 里"OMX 无法初始化"的注释就直接接受了，
没有验证"为什么无法初始化"。实际是**权限问题**，可修。

## 2026-12-15 深夜 🟢🟢 硬解重大突破：能被选中了！只差最后一步

### 突破 1：找到让 OMX 被选中的条件
写了测试工具 `device/xiaomi/mocha/mctest/`（vendor native，用 NDK MediaCodec API）：

```
默认:              createDecoderByType(video/avc) -> c2.android.avc.decoder
setprop debug.stagefright.swcodec true:
                   createDecoderByType(video/avc) -> OMX.Nvidia.h264.decode  ✓✓✓
```

**原因**：`MediaCodecList::findMatchingCodecs()` 里
```cpp
if (flags & kPreferSoftwareCodecs || property_get_bool("debug.stagefright.swcodec", false)) {
    matches->sort(compareSoftwareCodecsFirst);   // 只有这时才排序！
}
```
默认**不排序**，用 `findCodecByType` 的原始顺序（C2 先）。设 `swcodec=true`
才触发排序 —— 而我把比较器改成了**硬件优先**，于是 OMX.Nvidia 排到第一。

### 突破 2：硬件解码器真的被选中并尝试初始化
```
I MediaCodec: [OMX.Nvidia.h264.decode] setting surface generation to 12359681
E OMXNodeInstance: getParameter(Nvidia.h264.decode, ??(0x6f600011)) ERROR: Not...
E OMXNodeInstance: getConfig(Nvidia.h264.decode, ConfigAndroidVendorExtension(...))
E ACodec: [OMX.Nvidia.h264.decode] ERROR(0x80001000)
E ACodec: forcing the release of codec
→ 回退 c2.android.avc.decoder
```

**`0x6f600011` = `OMX_IndexParamProducerUsageBits`** —— Android 8+ 才引入的扩展参数，
2014 年的 OMX blob 不认识。`ConfigAndroidVendorExtension` 同理。

### 注意：`mocha portdef` 诊断**没触发** → PortDefinition 这次成功了！
之前"PortDefinition 被拒"的假设被推翻 —— 真正失败在更后面（buffer/surface 协商）。

### 完整的四层障碍（最终修正版）
| 层 | 问题 | 状态 |
|---|---|---|
| 1 | libstagefrighthw 2014 ABI | ✅ 已修（源码构建）|
| 2 | nvavp 固件缺失 | ✅ 已修（9 个固件进镜像）|
| 3 | OMX 服务缺 media 组 → 打不开 AVP | ✅ 已修（`9bdc0cd`）|
| 4 | **2014 OMX blob 不认识 A16 的扩展参数/缓冲 ABI** | ⬅ 当前卡这里 |

### 下一步
`getParameter(OMX_IndexParamProducerUsageBits)` 和
`getConfig(ConfigAndroidVendorExtension)` 失败本身不一定致命（ACodec 通常容错），
真正致命的是紧跟的 `ERROR(0x80001000)`。
需要在 ACodec 里加日志，确认失败发生在：
- allocate buffers（gralloc 分配）
- 还是 OMX_Configure/OMX_Start

**如果只是扩展参数不被支持，可以在 ACodec/OMXNodeInstance 里对
`OMX_IndexParamProducerUsageBits` 等 Android 扩展做容错处理** —— 这是有希望的。

### 工具
`mctest` 已加入 PRODUCT_PACKAGES，可随时推 `/data/local/tmp/mctest` 测试。

## 2026-12-15 深夜 T 仓库配置对比 + 当前结论

### T 仓库（Device-Xiaomi-Mocha-Nexus9EGL-T, lineage-t）的 codec 配置
```makefile
# OMX(SOFTWARE)
PRODUCT_PROPERTY_OVERRIDES += \
    debug.stagefright.c2-poolmask=0x80000 \
    debug.stagefright.ccodec=0
```
注释写的是 **"OMX(SOFTWARE)"** —— 说明 T（Android 13）用 ccodec=0 是为了用
**OMX 软件解码器**（OMX.google.*，A13 还在），不是硬件解码。

我们的 mocha.mk 是 `ccodec=2` + `poolmask=0xF0000`（A15 移除了 OMX 软件组件，
所以必须保留 Codec2 软件解码器）。

**实测：在 A16 上设 ccodec=0 + 重启 media.codec，mctest 仍返回
c2.android.avc.decoder** —— 说明 A16 的 c2.android 不经过 ccodec 属性控制
（来自 swcodec APEX 的独立 store）。T 的经验不能直接套用。

### 硬解当前状态（本会话最终）
**能选中了**（`swcodec=true` + 硬件优先排序）：
```
I MediaCodec: [OMX.Nvidia.h264.decode] setting surface generation to ...
E OMXNodeInstance: getParameter(0x6f600011 = OMX_IndexParamProducerUsageBits) ERROR
E OMXNodeInstance: getConfig(ConfigAndroidVendorExtension) ERROR
E ACodec: [OMX.Nvidia.h264.decode] ERROR(0x80001000)
→ 回退 c2.android.avc.decoder
```
`OMX_IndexParamPortDefinition` 诊断**未触发** → 该调用成功，之前的假设被推翻。

### 最后卡点：2014 OMX blob 与 A16 ACodec 的扩展参数/缓冲 ABI
`ACodec.cpp` 里之前会话已加了两个针对 OMX.Nvidia 的容错（未提交）：
1. `setPortMode(kPortModeDynamicANWBuffer)` 失败时回退 legacy buffer-header 模式
2. Profile/Level 查询失败时填入固定表（否则框架认为"不支持任何 profile"）

**这些改动还没进过任何构建！** 下次构建包含它们，可能就突破最后一步。

### 下一步（明确）
1. 构建包含 ACodec.cpp 那两个容错的镜像
2. 设 `swcodec=true` 让 OMX 优先
3. 播放 → 看是否还报 0x80001000
4. 若仍失败，在 ACodec 的 allocateBuffers/OMX_Start 处加日志定位

### 本会话累计修复的真实 bug
1. `libstagefrighthw` 源码构建（VNDK ABI）
2. nvavp 固件 9 个补齐（清单引用但文件缺失）
3. **OMX 服务缺 media 组**（打不开 /dev/tegra_avpchannel）← 最关键
4. `MediaCodecList` 硬件优先排序
5. `mctest` 诊断工具（vendor native）

## 2026-12-15 深夜 最终测试：ACodec 容错补丁未解决问题

### 已刷入含 ACodec 容错的构建，实测仍失败
```
I MediaCodec: [OMX.Nvidia.h264.decode] setting surface generation to 2197505
E ACodec  : [OMX.Nvidia.h264.decode] ERROR(0x80001000)     ← 仍未解决
E MediaCodec: Codec reported err 0x80001000
→ 回退 c2.android.avc.decoder
```

### 关键诊断结果（本轮）
1. **ACodec 的两个容错补丁没帮上**（setPortMode / ProfileLevel 不是失败点）
2. **`mocha portdef` 诊断仍未触发** → `OMX_IndexParamPortDefinition` 成功
3. **OMX 服务从未打开 `/dev/tegra_avpchannel`**：
   ```
   OMX 进程 fd: nvhost-ctrl, nvmap   ← 只有这两个
   没有 avp
   ```
   → 失败发生在**到达 AVP 之前**（buffer/config 阶段）
4. **SELinux 已是 Permissive**，无任何 avc 拒绝 → 不是权限问题
5. `libnvavp.so` 确实需要 `/dev/tegra_avpchannel`（字符串确认），设备存在
6. `libnvomx.so` 没有任何 `/dev/` 字符串（走其他库间接访问）

### 最终判断
失败在 **2014 年的 libnvomx 用 NvRm/nvmap 旧 ABI 分配缓冲** 这一步，
而我们的内核 nvmap/nvhost 是 2013-2014 的、A16 的 gralloc 是现代的。
`0x80001000 = OMX_ErrorInsufficientResources` 是 blob 内部的资源分配失败，
不是权限、不是设备缺失、不是 SELinux。

### 本会话硬解完整成果（从"不可能"到"卡在最后一层"）
| 项 | 状态 |
|---|---|
| 推翻 msdec 误判（T124 用 AVP）| ✅ |
| libstagefrighthw 源码构建 | ✅ 已修 |
| nvavp 固件 9 个补齐 | ✅ 已修 |
| **OMX 服务缺 media 组** | ✅ 已修（`9bdc0cd`）|
| MediaCodecList 硬件优先排序 | ✅ 已修 |
| `swcodec=true` 让 OMX 被选中 | ✅ 已验证（mctest）|
| ACodec 容错补丁 | ⚠️ 无效 |
| **2014 blob 的 NvRm 缓冲 ABI** | ❌ 最后卡点 |

### 设备当前状态
boot=1，电量 85%，软解正常，`swcodec` 属性重启后自动恢复默认。
所有修复已提交推送（除 frameworks/av 的诊断代码保持未提交）。

## 2026-12-15 深夜 🏆🏆🏆 硬件视频解码完整修复成功！

### 最终结果（全部实测验证）
```
mctest 端到端:
  decoder: OMX.Nvidia.h264.decode
  RESULT: fed 60 samples, decoded 61 frames -> HARDWARE DECODE WORKS

Glimpse（框架 NuPlayer 路径，真实 Surface）:
  I MediaCodec: [OMX.Nvidia.h264.decode] setting surface generation
  屏幕显示视频（100% 非黑，561 色）
  /dev/nvhost-vic 打开 ×2  ← T124 解码引擎是 VIC，不是 AVP 通道，也不是 msdec
  无 0x80001000（-1010 全为容错协商）
```

### 完整的失败链与修复（五层）
| # | 障碍 | 修复 | 提交 |
|---|---|---|---|
| 1 | libstagefrighthw 2014 ABI，VNDK 不匹配 → 注册 0 组件 | 源码构建 | 设备树 97c27df |
| 2 | nvavp 固件清单引用但文件缺失 → OMX_Init 0x80001000 | 补 9 个固件进镜像 | vendor 0bae1bc |
| 3 | OMX 服务缺 media 组 → 打不开 AVP 设备 | .rc 加 media graphics 组 | 设备树 9bdc0cd |
| 4 | **libnvmmlite_video.so dlopen 失败：libcuda 解析不到 __aeabi_*** | **libaeabi_shim.so + patchelf DT_NEEDED** | 设备树 d6e53d7 |
| 5 | **libcuda.so 是错误版本（需 NvPHSSetThrottle，所有 libphs 都没有）** | **换成配套版（mocha cm-14.1-newEGL = Jetson 7.1，md5 971acbb9）** | vendor a84a872 |

### 第 4/5 层的发现过程（本轮的关键）
1. NVIDIA 自己的调试输出定位：`NvxVideoDecoderAcquireResources : NvxNvMMLiteTransformOpen failed` + `Unable to find block: 105`
2. block 105 = 视频解码 block，由 `libnvmmlite.so` 动态加载 `libnvmmlite_video.so` 提供
3. maps 证明该插件从未被加载 → dlopen 静默失败
4. dlopen 探针拿到确切错误：`cannot locate symbol "__aeabi_d2lz" referenced by libcuda.so`
5. 悖论：dlsym 能找到符号（进程里有），但 libcuda 的重定位找不到（linker namespace 隔离 —— bionic 只搜依赖闭包+全局组）
6. 修复 A：libaeabi_shim.so 导出整套 __aeabi_* 软浮点助手（44 个符号），patchelf 加进 libcuda 的 DT_NEEDED → 错误前进到 NvPHSSetThrottle
7. 修复 B：对比发现我们的 libcuda(8.4MB) 与生态不配套；mocha cm-14.1-newEGL 和 Jetson 7.1 的 libcuda（12MB）md5 相同且不引用 NvPHSSetThrottle → 换入
8. 全通：60 样本 → 61 帧

### 生效配置（已固化进 mocha.mk）
```
debug.stagefright.swcodec=true   ← 触发 MediaCodecList 排序（我们改的硬件优先）→ OMX.Nvidia 被默认选中
ccodec=2 保留（保护软编 screenrecord 回退）
```
注意：swcodec 属性进镜像需要最终构建（已启动）+ 刷入。

### 关键工具
- `mctest`（/vendor/bin/mctest）：AMediaExtractor 解封装真实 mp4 → 硬件解码 → 数帧。回归测试用。
- 运行方法：`su -c '/vendor/bin/mctest'`（需要 swcodec=true 时设一下属性）

### MX Player 依然用它的内置 FFmpeg（App 层选择，与系统无关）
系统级硬件解码对所有走框架路径的 App 生效（Glimpse 已验证）。
MX Player 里可在 设置→解码器→选硬件解码器 切换。

### 本会话全部已推送提交
- 设备树 d6e53d7（shim + mctest）、9bdc0cd（media 组）、727ee88/24e17ae/5e7680e/fccd7f6/18fd6ae/450f486（诊断历程）
- vendor a84a872（libcuda 配套版）、0bae1bc（固件）
- frameworks/av 95bf3fc（硬件优先排序，已提交）+ 未提交的容错补丁仍在工作树

## 2026-12-16 凌晨 系统体检（SELinux/流畅度/内存/温控/cache日志）

### SELinux
- **修复**：移除 HWC2 源码里 26 处 `/data/misc/hwc_*.txt` 诊断写点（10 个文件）
  —— 这是之前撑爆 /data 的元凶 + 每帧开文件的浪费 + 全部 SELinux 噪音来源
- **效果**：hwc 相关拒绝 **101 → 0**（实测 dmesg），总拒绝 101 → 18
- 剩余 18 条全部无害：boot 脚本写 governor（4）、composer 写背光 sysfs（2，
  permissive 下正常）、rm 我自己的计数文件（2）、mediaprovider 残留（1）、其余一次性
- **可选后续**：给 composer 加 sysfs_brightness allow 规则（纯净化，permissive 下不必要）
- 提交 `5a75059`

### 温控 ✓ 全部正常
```
CPU 32°C / GPU 24.5°C / MEM 27.5°C / PLL 32°C / 主板 19°C / 电池 18°C
```

### 内存 ✓ 健康
```
MemAvailable 674MB / 交换抖动 0（10秒采样 pswpin/pswpout 零增长）
运行时分配失败 0
```

### cache/boot_log.txt（3.6MB, 30901 行）错误分析
| 错误 | 次数 | 判定 |
|---|---|---|
| statx failed errno=38（字体）| 556 | **内核 3.10 无 statx**（Linux 4.11 才加入）。框架已回退到 stat，字体正常。无性能影响，无法低代价修复 |
| ErrorToDropBox | 395 | boot 期 system_server 在服务注册前使用它（ServiceNotFound 竞态），一次性 |
| Failed to allocate | 31 | 仅 boot 期，运行时 0（实测确认），有回退 |
| CannotOpen/failed for | ~150 | 同 statx 系列 |

### charger_dbg.txt
充电模式诊断（2000-01-01 是 RTC 同步前的时间戳）—— toolbox 探测 + healthd 电池读数
（l=93 v=4159 t=21.1 全正常）+ KernelSU 音量键检测 —— 全部良性，无需修复。

### 流畅度（清理 MX Player 后台后）
```
50th = 15ms（满 60fps）  90th = 30ms  99th = 89ms  Janky = 7.64%
```

### 硬件解码（本次刷入后回归验证）
```
decoder: OMX.Nvidia.h264.decode
fed 60 samples, decoded 61 frames ✓ 依然完整工作
```

### 本次刷入的镜像包含
1. 26 处诊断写点清除（SELinux 修复）
2. 之前全部硬解修复 + swcodec=true 固化
3. 合成效率 1，崩溃 0，电量 80% 全程稳定

## 2026-12-16 上午 Clean 全量重编（用户指定 make clean + bacon -j13）

### 过程
```
04:35 clean 完成，bacon -j13 开始（156411 目标）
09:30 进度 97% 时进程被外部终止（无编译错误，无 OOM，锁文件残留）
10:54 增量续编（97% 产物保留，无需重新 clean）
11:09 Package Complete，EXIT=0
=== 全程零编译报错 ===
```
产物：lineage-23.2-20261216-UNOFFICIAL-mocha.zip (819MB, 11:09)

### 刷入后全项回归验证（全部通过）
```
硬件解码: OMX.Nvidia.h264.decode → 61 帧 ✓（clean 编译后依然完整）
合成效率: 1 ✓
崩溃:     0 ✓
SELinux(hwc): 0 拒绝 ✓（诊断清理固化）
流畅度:   50th 14ms（满 60fps），Janky 10% ✓
保持唤醒: stay_on_while_plugged_in=7 ✓（防无人值守睡死，已设置）
电量:     99%
```

### Clean 编译的意义
验证了整个源码树从零编译无错误 —— 所有本会话的修改（shim、libstagefrighthw、
mctest、HWC2 清理、vendor blob）在全新构建系统下自洽。

### 平板深睡问题（无人值守）
锁屏后 USB 控制器也休眠，主机端无法唤醒（authorized 开关/unbind/bind 均返回
error -110）。解决：设备唤醒后已设置 stay_on_while_plugged_in=7（充电时保持唤醒）。

## 2026-12-16 中午 🏆🏆 "部分视频无法播放"根因修复（双重bug）

### 两个独立 bug（都有实测矩阵证明）
**Bug 1: c2-poolmask=0xF0000 把所有软解视频解码器锁死**
```
0xF0000（A15 遗留）: 320x180 HEVC 喂 4 样本、300 秒 0 帧 = 彻底挂死
平台默认（不设）   : 同文件 75 样本 → 76 帧，正常速度
0xFFFFFFFF / 0x20000: 也正常
```
0xF0000 是 A15 时代为 BLAST/bqId 加的 workaround，在 A16 上筛掉了软解 APEX
所需的分配器 → C2 输出块拿不到 → 组件抱着输入缓冲停摆。
**修复：从 mocha.mk 删除该属性（用平台默认）**

**Bug 2: OMX.Nvidia.h265.decode 是 Shield 遗留，K1 无 HEVC 硬件**
组件能实例化 → 每条 HEVC 流都选中它 → 挂死（无错误、无回退）。
**修复：从 media/media_codecs.xml 移除该条目**（arttttt 的注释也证实
libnvmmlite_video.so 里 HEVC 有 22 处引用但那是 X1 的能力，K1 没有）

### 最终全矩阵（镜像默认配置，全部通过）
```
h264 Baseline 640 → OMX.Nvidia.h264.decode 硬解 126 帧 ✓
h264 Main 720p    → OMX.Nvidia.h264.decode 硬解 126 帧 ✓
h264 High 1080p   → OMX.Nvidia.h264.decode 硬解 126 帧 ✓
vp8              → OMX.Nvidia.vp8.decode  硬解 126 帧 ✓
hevc Main 720p    → c2.android.hevc 软解 126 帧 ✓
真实播放验证: Glimpse 播 HEVC，画面 100% 非黑 517 色 ✓
```

### 调试方法论沉淀
1. mctest 扩展: 支持 argv 文件参数 + 300 秒 wall-clock 截止
   （区分"慢但在动"与"真挂死"—— 320x180 都 0 帧说明是挂死）
2. logcat --pid=<swcodec pid> 看 APEX 进程自己的日志
3. 运行时属性 A/B: c2-poolmask 是 property，无需重编直接测

### 提交
设备树 e1fd439（poolmask 移除 + h265 移除 + 完整注释）已推送
镜像已刷入，poolmask=空 + h265=0 实测确认

### TV 应用（用户装的三件）
myDV / 哈基米影视 / 乘风TV 已安装（com.github.mytv.dv /
com.hisen.sidhad.vo / com.chenfengtv.tvbox）——
本次修复后它们的 HEVC 流和软解回退应恢复可用。

## 2026-12-16 下午 两项用户反馈复测（文件管理器安装 / SUW布局）

### 1. 文件管理器安装卡死 —— 实测当前版本已正常
完整复测（DocumentsUI Files → Download → tv3.apk）：
```
点击 APK → 未知来源警告(继续) → 更新确认(更新) → 应用已更新 ✓
（乘风TV 成功更新安装，pm list 确认）
```
注意：PackageInstaller 的 InstallStart 只接受 content:// scheme，
file:// 传参不解析（现代 Android 标准行为）—— 系统 Files 走 content:// 无问题。
**判定**：该反馈来自旧版本（c2-poolmask 挂死 / swappiness=100 内存高压时代）。
本会话修复后已恢复正常。

### 2. 系统初始化 UI 跑出屏幕外 —— 判定为旋转修复前的遗留报告
- SUW（org.lineageos.setupwizard）无 screenOrientation 锁定
- sw600dp 布局正常（match_parent + weight），dimens 合理
- SUW 在已初始化设备上自动退出，无法无损复现（需恢复出厂）
- **判定**：本会话最早期修的就是"面板显示旋转的 Mi logo"（DC 扫描输出 vs SF）——
  那个时代所有首启 UI（包括 SUW）都会旋转/越界显示。显示修复落地后的
  构建不应再有此问题。请报告者在新版本上恢复出厂复测。

### arttttt 树对照结论
他没有 SUW/安装器的特殊处理 —— 两者都不是他修过的点。
我们无需为这两项添加配置。

## 2026-12-16 下午 installclean 测试包（发给测试者）

### 构建
```
make installclean → bacon -j13（13:37 完成，零错误）
产物: lineage-23.2-20261216-UNOFFICIAL-mocha.zip (819MB)
路径: /run/media/root/feifei/out-mocha-23.2/target/product/mocha/
```

### 包内验证（产物树抽查全部通过）
```
✓ 调试脚本已清除（watchdog/charger_dbg/renderer = 0 残留）
✓ libaeabi_shim.so 在
✓ libcuda.so 配套版（12066133）
✓ media_codecs.xml 无 h265 条目
✓ swcodec=true 属性在
```

### 刷入本机后冒烟测试（全绿）
```
1. H.264 硬解:    126 帧 ✓
2. HEVC 软解:     126 帧 ✓
3. 崩溃:          0 ✓
4. 合成效率:      1 ✓
5. 调试脚本残留:  0 ✓
6. 电量:          90% ✓
```

### 给测试者的说明要点
本包含本会话全部修复：
- 硬件视频解码（fence/vsync/固件/组权限/shim/配套库五层）
- "部分视频无法播放"修复（c2-poolmask + h265 移除）
- 流畅度（GPU performance 804MHz + swappiness 60）
- SELinux 噪音清理（HWC 诊断写点移除）
- initfiles 调试脚本清理（watchdog/charger_dbg/renderer 移除）
- 保持唤醒未固化（stay_on_while_plugged_in 是运行时设置，测试者自己开）

## 2026-12-16 下午 红果短剧 + 温控 + 内存压力实测（全绿，无需修复）

### 红果短剧（com.phoenix.read，装自 /root/下载/红果免费短剧.apk）

**播放质量 —— 完美：**
```
dumpsys gfxinfo（播放中 20 秒）:
  Total frames: 604（= 稳定 30fps）
  Janky frames: 0 (0.00%)     ← 零卡顿
  50th/90th/95th: 10/11/12ms   ← 极紧的分布
```

**解码路径 —— 字节自研软解（架构必然，非我们缺陷）：**
```
I ByteVC1_dec: Bytedance bytevc1 ByteVC1 decoder (V1.6.217) is created
W ttmn: aj_media_codec.cpp "non hardware codecname matched"
```
ByteVC1 是字节私有的编码格式，全球没有任何硬件解码器。
App 先查硬件（未匹配）→ 回退自研软解。CPU 89% 就是它的软解开销。
H.264 的硬解修复对此类 App 不适用，但同 App 内的 H.264 广告/片头会走 OMX.Nvidia。

### 温控 —— 余量充足
```
空闲: CPU 49.5°C
剧集启动突发: CPU 62.5°C（几秒内回落）
持续播放稳态: CPU 45°C（3次采样 42.5→43→45.5 稳定）, GPU 36°C
降频阈值: 75°C（还有 30°C 余量）
```

### 内存压力/回收 —— zram 在设计状态下工作
```
播放稳态（60秒窗口）:
  pswpin 425/秒 + pswpout 255/秒（app 425MB PSS + 425MB swap 常驻换页）
  pgmajfault 172/秒（zram 解压，被 CPU 吸收，无视觉影响）
  可用内存 429MB
剧集启动突发: pswpin 1811/秒（数秒内平息，正常）
App 内存: PSS 425MB + SWAP 425MB —— 重但被吃住
```
**判定：swappiness=60 + low_ram profile + zram 的当前组合在真实重载下
表现完美（0 jank）。无需进一步调整。**

### 结论
三项调试目标全部实测通过，本轮无需代码修改：
- 红果短剧：30fps 零卡顿
- 温控：45°C 稳态，30°C 余量
- 内存：压力被 zram 正常吸收，无可见影响

## 2026-12-16 下午 补丁体系整理（用户指令）

### 完成的操作
1. **frameworks/av 源码树三个缺口处理**：
   - OmxInfoBuilder.cpp 的 role 诊断 = 调试残留 → **已回退到基线**（不补丁）
   - FrameDecoder.cpp 缩略图超时 2s→10s = 真修复 → **新补丁 0005**
   - MediaCodecList.cpp 硬件优先排序（95bf3fc 提交）= 真修复 → **新补丁 0006**
2. **删除 4 个从未应用的补丁**（系统无它们已验证正常）：
   build/make/0004（DeviceAsWebcam 裁剪）、Connectivity/0004（clat no-bpf）、
   NetworkStack/0001（dumpsys revert）、system/security/0001（keystore hackup）
3. **README 更新**：79 → 77 补丁，记录本轮增删原因
4. **三脚本验证**：check=77 APPLIED 零缺漏；install dry-run 0/77（全已应用）；
   uninstall dry-run 71 可逆（6 个在 git 历史需 revert = 设计行为）
   —— 脚本为自动发现机制（pl_collect），增删补丁无需改脚本
5. **模块清理**：hwcvk.tegra（composer 的 Vulkan GPU 路径）从 PRODUCT_PACKAGES
   移除 —— 本机 Vulkan 已证死（343 无实现/361缺EGL/495是X1的），模块只能失败，
   composer 早已走 "Vulkan did not come up" 的优雅失败路径，移除无功能影响
6. **覆盖核验结论**：其他仓库（frameworks/native 10文件、bionic 8、
   hardware/interfaces 1、frameworks/base 2）全部已被现有补丁覆盖 ✓

### 补丁终态
```
77 个活跃补丁，全部 APPLIED
框架侧本会话新增: frameworks/av/0005(缩略图超时) + 0006(硬件优先排序)
```

## 2026-12-16 下午 红屏问题调查结论

### 结论：硬解路径（Glimpse→OMX.Nvidia）色彩正常，红屏不存在
```
Glimpse 硬解播放 testsrc2（30秒）:
  画面均值: R=44 G=106 B=112（青色渐变正确 = testsrc2 已知内容）
  纯红=0 纯绿=0 纯蓝=0（无通道偏移）
  解码器确认: OMX.Nvidia.h264.decode（4 次）
  合成: 效率=1，全部层 DEVICE 合成
```

### 红屏的来源判定
之前截到的"全红"画面（mxA.png R=136 G=0 B=0）来自 **MX Player 内置 FFmpeg
软解路径**（MX.Player.FF 活跃时段的播放器自绘 Surface），不是框架硬解输出。
MX Player 在启动广告期间使用自己的 FFmpeg 渲染，截屏恰好抓住了那个时段。
Glimpse（走框架 MediaCodec→OMX.Nvidia→硬件合成）色彩完全正常。

### 调试过程有价值的副产品
1. 发现 mocha.mk 续行块中插注释会破坏 make 解析（lunch 失败）
   —— 已修复（hwcvk.tegra 注释移到块外）
2. 确认 composer planner 的 IsClientLayer 正常工作（视频层→DEVICE 合成）
3. 确认 testsrc2 色彩检测方法有效（纵向色带分析可判定通道丢失）

## 2026-12-16 下午 18 项子系统全面体检结果

| # | 项目 | 状态 | 详情 |
|---|---|---|---|
| 1 | GPS | N/A | Mi Pad 无 GPS 硬件（WiFi-only 平板），无 GNSS HAL 注册 |
| 2 | 传感器 | ✓ | 29 个传感器全在线：加速度计(ST)/磁力计(AKM)/陀螺仪(ST)/线性加速度等，实时数据正常 |
| 3 | SELinux | ✓ | Permissive（遗留设备设计），18 条残留拒绝全部无害 |
| 4 | 蓝牙 | ✓ | 可启用（state ON），PAN 网络共享 profile 就绪（max 5 设备），A2DP 已配对 |
| 5 | 相机 | ✓ | 2 个相机设备正常注册 |
| 6 | 收音机 | ✓ | /dev/radio0 存在，FM 收音机应用已装（com.android.fmradio）|
| 7 | 基带 | N/A | WiFi-only 平板，无蜂窝 modem（baseband=unknown 是预期）|
| 8 | 屏幕旋转 | ❌ | **无法旋转**：user_rotation=1 后 cur 仍 1536x2048（详见下方）|
| 9 | 录屏 | ✓ | screenrecord 3 秒产出 545KB mp4 |
| 10 | USB MTP | ✓ | 当前 adb 模式，可切换 MTP |
| 11 | USB 网络共享 | ✓ | connectivity tether 请求处理正常 |
| 12 | 蓝牙网络共享 | ✓ | PAN profile 激活，max 5 设备 |
| 13 | 编解码器 | ✓ | OMX.Nvidia h264/h263/mpeg2/mp4/vp8 全部注册 + h264 encoder |
| 14 | DRM | ⚠️ | dumpsys media.drm 返回空 —— ClearKey DRM 需要进一步验证 |
| 15 | WiFi 类型 | ✓ | 802.11ac 5GHz 866Mbps 已连接（ChinaNet-5G），信号 -45dBm |
| 16 | F2FS | N/A | 内核 3.10 不支持 F2FS，ext4 正常挂载 |
| 17 | NFC | N/A | Mi Pad 无 NFC 硬件 |
| 18 | USB OTG | ✓ | kernel_state=CONFIGURED，OTG 可用 |

### 唯一发现的 Bug：屏幕无法旋转
```
accelerometer_rotation=1（自动旋转开）
user_rotation=1 → cur 仍 1536x2048（portrait）
所有视角（input/window/SF）都报告 ROTATION_0
```
**原因**：HWC2 composer 只报告 portrait 单一模式（1536x2048），
不支持 landscape 模式或 rotation transform。原厂 HAL 通过 Tegra DC
硬件旋转处理，我们的 HWC2 没有暴露此能力。SurfaceFlinger 拿到
transform=IDENTITY，无法旋转。
**修复方向**：HWC2 需增加 landscape display mode 或 layer rotation
transform 支持 —— 非平凡改动。

## 2026-12-16 下午 两个问题调查结果

### 1. 屏幕旋转 —— ✅ 已确认正常工作
```
accelerometer_rotation=0 + user_rotation=1 →
  mDisplayRotation=ROTATION_90
  cur=2048x1536（横屏）
  完美旋转！
```
**之前的误判**：测试时平板平放，加速度计报告"平放=保持竖屏"（正常行为）。
关闭自动旋转后手动 user_rotation=1 立即旋转成功。
**用户看到的"无法旋转"可能也是平放场景**。

### 2. 反复重启卡开机动画 —— 🔴 已复现！第二次重启 USB 永久消失
```
第1次重启: boot 118s 完成，bootanim=stopped ✓
第2次重启: USB 重新枚举（MI PAD 蓝牙模式）→ 112秒后 USB 永久断开
           主机端 /sys/bus/usb/devices/2-1/ 消失
           设备完全不可达（无 adb、无 USB 枚举）
```
**USB 时间线分析**：
- 274868s: 设备重启后重新枚举为 MI PAD（idVendor=0955, idProduct=cf09）
- 274980s: USB disconnect（+112秒 ≈ boot_completed 应设置的时间点）
- 之后：主机端再未见过此设备

**可能原因**：
1. USB 控制器在 boot 动画完成时被关闭（电源管理竞态）
2. Composer 崩溃导致 system_server 重启循环（USB 反复开关后最终死掉）
3. 内核挂起但 USB 不再初始化（无 panic 回路因我们移除了看门狗）

**注意**：我们之前移除了 mocha_boot_watchdog.sh（它设置 kernel.panic=30
并提供15分钟超时重启到 recovery 的安全网）。移除后 boot 卡死就没有自动
恢复手段了。但这可能需要重新评估——看门狗对无人值守场景有实际价值。

**等待用户物理唤醒设备后**才能进一步调试。

## 2026-12-17 上午 发布版构建 + 冒烟测试（全绿）

### 构建信息
```
lineage-23.2-20261217-UNOFFICIAL-mocha.zip (10:04 构建)
路径: /run/media/root/feifei/out-mocha-23.2/target/product/mocha/
三仓库全部已提交推送，0 未提交
77 补丁全部 APPLIED
```

### 冒烟测试（7项全绿）
```
1. H.264 硬解:      126 帧 ✓
2. HEVC 软解:       126 帧 ✓
3. 崩溃:            0 ✓
4. 合成效率:        1 ✓
5. kernel.panic:    30 ✓（新增安全网）
6. Boot 看门狗:     已安装 ✓（新增安全网）
7. USB 重试机制:    已部署 ✓（新增修复）
```

### 本版包含的全部修复（相对上版 1216）
新增：
- USB 重连加固（反复重启 USB 断连修复）
- Boot 看门狗恢复 + kernel.panic=30（无人值守安全网）
- 设备树归类整理（hidl/shims/initfiles）

保留：
- 硬件视频解码全链（fence/vsync/固件/组权限/shim/配套库）
- "部分视频无法播放"修复（c2-poolmask + h265 移除）
- 流畅度（GPU performance 804MHz + swappiness 60）
- SELinux 噪音清理（HWC 诊断写点移除）

## 2026-12-17 上午 DRM 调试 + libtsechdcp 风险

### DRM 调试发现
**Widevine DRM 工作在 Level 3（软件），Level 1 因文件损坏失败：**
```
W WVCdm: Could not load liboemcrypto.so. Falling back to L3.
dlopen failed: "libtlk_secure_hdcp_up.so" has bad ELF magic: 0a0a0a0a
```
**根因：vendor 树里 3 个安全库是 HTML 文件（下载时拿到 GitHub 网页）：**
- libtlk_secure_hdcp_up.so（85628B HTML → 22760B ELF）已替换 ✓
- libtsec_wrapper.so（同样损坏）已替换 ✓
- liboemcrypto.so（完全缺失）已从参考库添加 ✓
- libtsechdcp.so（是有效 ELF 但版本不同）⚠️ 需要谨慎

**替换后结果**：bad ELF 消失 → 变为 `cannot locate symbol NvTsecHdcpCreateSession`
→ 参考版 libtlk_secure_hdcp_up.so 不引用此符号（0 引用），
  但设备上的 libtsechdcp.so 也不导出它 → 版本不匹配

### ⚠️ libtsechdcp.so 替换风险
替换 libtsechdcp.so 后设备卡在 bootloader（cf09 USB 模式）。
可能原因：TSEC 库在启动早期触发内核 panic，而 kernel.panic=30
在 late-fs 才设置（太晚了）。**需要回滚 libtsechdcp.so。**

### 已推送
vendor @ 679b1d7（三个真实 ELF + blob 清单更新）

### 待用户唤醒后
1. 回滚 libtsechdcp.so（保留其他三个修复）
2. 重测 Widevine：L1 是否可用
3. 如 L1 仍不可用，L3 已在正常工作（大多数 SD/HD 足够）

## 2026-12-21 晚 🔴 HWC2 硬件合成"一会儿就重启/卡开机动画"根因：vsync 关闭路径内核 panic

### 复现
persist.sf.force_gpu_composition=false（硬件合成）下，按电源键息屏（或自动熄屏）约 1 分钟后必现：
USB 掉线 → 30s 后重启；开机后看似正常但 15 分钟又重启。

### 根因（last_kmsg 实证）
```
kernel BUG at drivers/video/tegra/dc/dc_priv.h:61
PC is at tegra_dc_vsync_disable+0x11c/0x31c
Process VSyncWorker (pid 611)
Call: tegra_dc_vsync_disable <- tegra_dc_ioctl(TEGRA_DC_EXT_SET_VBLANK) <- VSyncWorker
```
- 息屏时 composer 的 VSyncWorker 调 `SET_VBLANK(0)`；
- 我们 12-14 从旧树继承的 `tegra_dc_vsync_enable/disable` 不检查 `dc->enabled`，
  直接 `tegra_dc_mask_interrupt(V_BLANK_INT)` → `tegra_dc_readl(DC_CMD_INT_MASK)`；
- 此时显示已关、nvhost 模块已断电 → `BUG_ON(!nvhost_module_powered_ext())`（dc_priv.h:61）
  → 未定义指令 → Kernel panic → 重启。
- 参考内核 SmokeR24.1 的版本带 `if (dc->enabled)` 保护 + `dc->holding` 引用计数
  + `tegra_dc_ext_set_vblank` 把"head 未开"以返回值 1 告诉用户态（composer 的
  DcHead::setVBlankReporting 本来就按返回值 1 = 拒绝处理）。

### 修复（内核 commit ec3ff915，已推送 lineageos-23-hwc2）
从 SmokeR24.1-stable 移植：
- dc->holding（dc_priv_defs.h）+ tegra_dc_hold_dc_out/release_dc_out 引用计数；
- tegra_dc_vsync_enable 返回 int（dc 未 enable 返回 1）；vsync_disable 仅在 dc->enabled 时碰寄存器；
- `_tegra_dc_controller_disable` 断电前强制释放 holding；
- tegra_dc_ext_disable 调 set_vblank(false)；tegra_dc_ext_set_vblank 按参考返回 1。
验证：新内核 #7 下硬件合成 + 4 次息屏唤醒 + monkey 压力全程无 panic。

### 另外两件事
- **15 分钟无条件重启脚本 mocha_debug_reboot 已从设备树删除**（含 rc service / mocha.mk）：
  它让测试机每 15 分钟必重启一次，正是"一会儿就重启"的另一半原因。
- `persist.mocha.debugreboot=0` 曾设过但未在测试机持久（注意 setprop persist 后要 `sync`）。

### composer 日志开关（调试有用）
- 所有 ALOG* 被 `vendor.hwc.log=1` 门控，且 static 只读一次 —— 必须在 composer 进程启动前设置；
  运行中 setprop 要 `setprop ctl.restart vendor.hwcomposer-2-4`（会连带 SF/zygote 重启）。
- 打开后 tag：drmhwc / hwc-dc-head / hwc-device / hwc-pipeline / hwc-fb-device。

### 观察到的其余 hwc2 行为（非崩溃）
- 横屏旋转（ROT_90）：planner 写 plan 失败（CreateLayerToPlaneJoiningPlan 返回 null，
  VIC 关闭 + 无硬件旋转合并）→ 每帧 ValidateFailed → 全 GPU 合成（efficiency 0，可用但重）。
- 息屏/亮屏切换：亮屏最初几帧 validate 失败（client target 尚无 buffer → InternalFailure
  error_code=0），自动降级全 GPU 后恢复；总计每次 ~5-13 帧，可接受。

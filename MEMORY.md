# HWC2 修复战役 — 交接记忆 (2026-12-14)

## 当前状态: ✅ 硬件合成达成
- 面板显示桌面, Composition efficiency = 1
- composer@2.4-service (源码 HWC2) 稳定运行, 0 崩溃
- 内核 #164, lineageos-23-hwc2 分支

## 关键提交
- fa22fd84  tegra-smmu: AUXDATA 设备 dma_mask 修复 (黑屏根因)
- 9d6f6a35  probe 时序分析
- 48eced8d  面板被 DC 驱动的验证
- 3ba856f   stride 单位修正 (字节, 非 16字节单位)
- bb5628a   SetLayerBuffer nullptr 守卫
- 63fab59   会话收尾

## 关键技术事实 (勿再踩坑)
1. **tegradc.0 无 dma_mask** → IOMMU 不映射 → 黑屏
   - AUXDATA 创建的 platform device 默认无 mask
   - 修复: notifier 里 `dev->dma_mask = &dev->coherent_dma_mask`
2. **DC_WIN_LINE_STRIDE 单位 = 字节** (非 16字节)
   - 1536 宽 RGBA8888 → stride = 6144 直接发
3. **块线性缓冲不能直接给 DC 窗口** → 斜条纹
   - 修复: gralloc shim 强制线性 (HW_COMPOSER usage)
4. **VSyncWorker 需 SET_VBLANK ioctl** → 内核未实现, 会 ENOTTY
   - composer 已用 TARGET_HWC_NO_VIC 绕开
5. **SElinux permissive 模式下运行** (init.tegra.rc)

## 分支状态
- lineageos-23-hwc2: 源码 HWC2 (composer@2.4-service) ✓ 完整
- lineageos-23-test: vendor blob composer (稳定交付版)
- 内核 #164 = lineageos-23-hwc2 构建

## 下一轮目标
1. 验证长期稳定性 (待机/视频/多任务)
2. 性能调优 (DC 窗口并发, SF 层数限制)
3. 录像路径 (灰帧兜底已就位, 需验证)
4. 可选: 启用 SMMU 完整驱动 (给 GPU 也挂 IOMMU)

## 关键文件
- device/xiaomi/mocha/hwc2/hwc/HwcDisplay.cpp  (Init, SetConfig)
- device/xiaomi/mocha/hwc2/tegra/DcHead.cpp    (flip, 窗口管理)
- device/xiaomi/mocha/gralloc/gralloc_tegra.cpp (线性强制)
- kernel/xiaomi/mocha/drivers/iommu/tegra-smmu.c (mask 修复)
- kernel/xiaomi/mocha/drivers/video/tegra/dc/dc.c (DC 驱动)

## 参考
- LineageOS android_kernel_nvidia_kernel (lineage-20_3.10)
- SmokeR24.1-kernel (git: arttttt)
- GitHub: 380583067 (user), mocha-R21.8 (kernel)
- 代理: Clash Verge, 127.0.0.1:7897

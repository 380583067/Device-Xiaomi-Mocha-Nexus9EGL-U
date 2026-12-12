#
# Copyright (C) 2014 The CyanogenMod Project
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

# Path
LOCAL_PATH := device/xiaomi/mocha
# [mocha 2026-12-11] The source composer must not touch VIC.
#
# libnvddk_vic.so SIGSEGVs inside NvDdkVicCreateSession on this board - it
# writes through a NULL pointer before it can return an error, the same NvRm
# generation break that makes Vulkan unusable. Opening a VIC session takes the
# composer down with it:
#
#   #00 libnvddk_vic.so (NvDdkVicCreateSession+172)
#   #03 hwcomposer.tegra.so (TegraDisplayPipeline::...)
#
# HWC_TEGRA_NO_VIC makes the composer skip the plane merger and capture and
# compose through window planes instead. The reference build does not need this
# because its libnvddk_vic works; ours crashed 600+ times in one boot without it.
#
# [mocha 2026-12-12] This is also why the source composer cannot bring a display
# up, and the end of a long chain:
#
#   TegraAtomicStateManager::Execute refuses a frame with merge layers when
#   vic_ == nullptr || scratch_ == nullptr, with "a frame was planned for an
#   engine this display has not got", returning -EINVAL. HwcDisplay::SetConfig
#   turns that into kConfigFailed, HwcDisplay::Init returns false, SetPipeline
#   falls back to headless - and every HWC2 entry point that calls GetPipe(),
#   which is *pipeline_, then dereferences null: RequestHdcpNegotiation,
#   SetLayerBuffer, SetClientTarget, one after another.
#
# So the crash chain is downstream of this switch, and removing the switch is
# not the answer either: with VIC enabled libnvddk_vic SIGSEGVs in
# NvDdkVicCreateSession, and the GPU path that would merge instead cannot start
# because vkCreateInstance fails. Both of those are the same root - this kernel's
# nvhost/nvmap does not match what the 2014 vendor libraries were built against
# (NVHOST_IOCTL_CHANNEL_MAP_BUFFER and CTRL_GET_CHARACTERISTICS are absent here,
# CHANNEL_GET_CLK_RATE has a different direction bit).
#
# Until that gap is closed the source composer has no composition engine to plan
# to. The vendor composer blob does its own merging through the DC and is
# unaffected, which is why lineageos-23-test ships it.
TARGET_HWC_NO_VIC := true

BOARD_VENDOR := Xiaomi

# apex
USE_CXX_STL := libc++_shared
TARGET_USES_LEGACY_ICU := true

# Allow duplicate rules to override them
BUILD_BROKEN_DUP_RULES := true

# Audio
USE_XML_AUDIO_POLICY_CONF:= 1
USE_CUSTOM_AUDIO_POLICY  := 1
BOARD_USES_GENERIC_AUDIO := false
BOARD_USES_ALSA_AUDIO    := true
BOARD_USES_TINYHAL_AUDIO := true

# Architecture
TARGET_CPU_ABI := armeabi-v7a
TARGET_CPU_ABI2 := armeabi
TARGET_ARCH := arm
TARGET_ARCH_VARIANT := armv7-a-neon
TARGET_CPU_VARIANT := cortex-a15
TARGET_CPU_SMP := true
TARGET_NOT_USE_GZIP_RECOVERY_RAMDISK := true

# Bluetooth
BOARD_HAVE_BLUETOOTH := true
BOARD_HAVE_BLUETOOTH_BCM := true
BCM_BLUETOOTH_MANTA_BUG := true
BOARD_BLUETOOTH_BDROID_BUILDCFG_INCLUDE_DIR := $(LOCAL_PATH)/bluetooth
BOARD_BLUETOOTH_HIDL_GD := false

# Board
TARGET_BOARD_PLATFORM := tegra
TARGET_NO_BOOTLOADER := true
TARGET_NO_RADIOIMAGE := true

# Boot animation
TARGET_SCREEN_HEIGHT := 2048
TARGET_SCREEN_WIDTH := 1536
TARGET_BOOTANIMATION_HALF_RES := true

# Camera
#TARGET_HAS_LEGACY_CAMERA_HAL1 := true
#TARGET_NEEDS_PLATFORM_TEXT_RELOCATIONS := true

# Dexpreopt
WITH_DEXPREOPT := true
WITH_DEXPREOPT_BOOT_IMG_AND_SYSTEM_SERVER_ONLY := false

# ELF
BUILD_BROKEN_ELF_PREBUILT_PRODUCT_COPY_FILES := true
BUILD_BROKEN_PREBUILT_ELF_FILES := true

# FM
# The Mi Pad 1 (mocha) uses a Broadcom BCM4354 combo chip (WiFi/BT/FM shared).
# FM runs over the Bluetooth chip's HCI channel plus a V4L2 driver
# (kernel: drivers/bluetooth/broadcom/v4l2_fm_driver, node /dev/radio0), so no
# extra FM hardware is needed.
#
# [2026-11-16, FM now works] The key point is **not letting LineageOS reference
# hardware/broadcom/fm**: that is where upstream keeps the Broadcom FM sources,
# while this device tree keeps them in device/xiaomi/mocha/fm.
# The libfmjni namespace choice in vendor/lineage/config/BoardConfigSoong.mk is:
#     BOARD_HAVE_QCOM_FM -> vendor/qcom/opensource/libfmjni
#     BOARD_HAVE_BCM_FM  -> hardware/broadcom/fm          <-- does not exist here
#     BOARD_HAVE_SLSI_FM -> hardware/samsung_slsi/fm
#     otherwise (BOARD_HAVE_MTK_FM=true) -> no namespace at all
# FMRadio's jni_libs: ["libfmjni"] must resolve to our Broadcom build, which is
# already a Soong module in the root namespace
# (device/xiaomi/mocha/fm/libfmjni/Android.bp), so no namespace is needed.
#
# BOARD_HAVE_MTK_FM := true is required as well: it **excludes**
# packages/apps/FMRadio/jni/fmr (the MTK libfmjni, same name, wrong chip). With
# all three switches false the MTK namespace is added and the two collide.
BOARD_HAVE_BCM_FM := false
BOARD_HAVE_MTK_FM := true
# [mocha FM fix 2026-12-01] The BCM4354 FM radio is exposed by the kernel as a
# V4L2 device (/dev/radio0, driver brcm_fmdrv); there is no /dev/fm. Upper FMRadio
# defaults libfmjni to the Broadcom fm_lib that opens /dev/fm, so openDev() fails
# (-1007) and powerUp() never runs. Select the device's V4L2 JNI sources instead.
$(call soong_config_set,libfmjni,vendor,bcm)
# sysfs directory of bcm_ldisc.
# Verified on device (2026-11-16, adb shell under TWRP):
#     /sys/bus/platform/drivers/bcm_ldisc/ only holds bind/uevent/unbind and a
#     bcm_ldisc symlink to ../../../../devices/platform/bcm_ldisc
#     /sys/devices/platform/bcm_ldisc/ is the real node directory:
#         bdaddr  bt_err  fm_err  fw_patchfile  install  snoop_enable  vendor_params
# brcm-uim-sysfs/Android.mk defaults to
# /sys/bus/platform/drivers/bcm_ldisc/bcmbt_ldisc.93/, the Sony convention (the
# ldisc is an instance sub-device bcmbt_ldisc.NN). This kernel
# (drivers/bluetooth/broadcom/line_discipline_driver) is a platform driver with
# no instances, so override it to /sys/devices/platform/bcm_ldisc/.
# Otherwise uim fails to open(".../bcmbt_ldisc.93/install") on every start, logs
# "unable to open ... install", exits and is restarted by init every 5 s, never
# switching the BCM4354 into FM mode.
BOARD_HAVE_BCM_FM_SYSFS := "/sys/devices/platform/bcm_ldisc/"

# ==== N_BRCM_HCI line discipline number (FM, measured on device 2026-11-16) ====
#
# It must be set to 26 explicitly to match the kernel.
#
# Kernel side: drivers/bluetooth/broadcom/line_discipline_driver/brcm_hci_uart.h
#     #ifndef N_BRCM_HCI
#     #define N_BRCM_HCI  26
#     #endif
# and brcm_sh_ldisc.c registers it at 26 through
# tty_register_ldisc(N_BRCM_HCI, &hci_uart_ldisc).
#
# User space: brcm-uim-sysfs/include/uim.h
#     #ifdef BOARD_BRCM_HCI_NUM
#     #define N_BRCM_HCI BOARD_BRCM_HCI_NUM
#     #else
#     #define N_BRCM_HCI 25          <-- upstream default
#     #endif
#
# Without this definition uim issues
#     ioctl(dev_fd, TIOCSETD, &ldisc)   // ldisc = 25
# and 25 is a different ldisc in this kernel (N_GSM0710MUX). TIOCSETD **succeeds**
# because that number is registered, but the wrong ldisc is installed, so the next
#     ioctl(dev_fd, HCIUARTSETPROTO, HCI_UART_H4)
# hits the wrong ldisc ioctl and fails. Measured:
#     I brcm-uim: baud rate set to 3000000
#     I brcm-uim: fw_patchfile_name = BCM4350C0.hcd
#     E brcm-uim: ERR Can't set hci protocol
#     E brcm-uim: ERR st_uart_config failed
# Meanwhile the kernel still waits for the ldisc completion and logs:
#     (brcmldisc)ERR:brcm_sh_ldisc_stop timed out waiting for ldisc to be un-installed
#     (v4l2fmdrv):fmc_prepare (fmdrv): Failed to get shared ldisc write func pointer
#     (fmdrv): Unable to prepare FM CORE
# so open("/dev/radio0") finally returns -EAGAIN and FM cannot start.
BOARD_BRCM_HCI_NUM := 26

# FS
BOARD_CACHEIMAGE_FILE_SYSTEM_TYPE := ext4
BOARD_USERDATAIMAGE_FILE_SYSTEM_TYPE := ext4
TARGET_EXFAT_DRIVER := sdfat
TARGET_USERIMAGES_USE_EXT4 := true
TARGET_USES_MKE2FS := true

# Graphics display
TARGET_SCREEN_DENSITY := 320

# Graphics
NUM_FRAMEBUFFER_SURFACE_BUFFERS := 3
SF_VSYNC_EVENT_PHASE_OFFSET_NS := 5000000
VSYNC_EVENT_PHASE_OFFSET_NS := 7500000

# Gralloc
#TARGET_ADDITIONAL_GRALLOC_10_USAGE_BITS := 0x2000U | 0x02000000U

# HIDL Manifest
PRODUCT_ENFORCE_VINTF_MANIFEST_OVERRIDE := true
DEVICE_MANIFEST_FILE := $(LOCAL_PATH)/manifest.xml
DEVICE_MATRIX_FILE := $(LOCAL_PATH)/compatibility_matrix.xml
# LOS 23.2 no longer ships vendor/lineage/config/device_framework_matrix.xml;
# only the device-tree-local matrix files are used.
DEVICE_FRAMEWORK_COMPATIBILITY_MATRIX_FILE := \
    $(LOCAL_PATH)/framework_compatibility_matrix.xml

# IPv6
BOARD_DISABLE_IPV6 := true

# Include
TARGET_SPECIFIC_HEADER_PATH := $(LOCAL_PATH)/include

# Include an expanded selection of fonts
EXTENDED_FONT_FOOTPRINT := true

# Init
TARGET_INIT_VENDOR_LIB := libinit_mocha
TARGET_RECOVERY_DEVICE_MODULES := libinit_mocha

# Vendor Init
TARGET_LIBINIT_DEFINES_FILE := $(LOCAL_PATH)/init/init_mocha.cpp

# Iptables
TARGET_IPTABLES_BACKEND := legacy

# Netd
BOARD_DISABLE_NETD_ADVANCED_RULES := true
TARGET_USES_LEGACY_NETD := true
BUILD_BROKEN_BPF_KERNEL := true

# Kernel
BOARD_KERNEL_CMDLINE := vpr_resize androidboot.selinux=permissive vmalloc=400M androidboot.hardware=tn8
BOARD_KERNEL_BASE := 0x10000000
BOARD_RAMDISK_OFFSET := 0x02000000
BOARD_KERNEL_PAGESIZE := 2048
BOARD_KERNEL_TAGS_OFFSET := 0x00000100
TARGET_KERNEL_SOURCE := kernel/xiaomi/mocha
TARGET_KERNEL_CONFIG := tegra12_android_defconfig
BOARD_KERNEL_IMAGE_NAME := zImage
BOARD_KERNEL_SEPARATED_DT := true
BOARD_MKBOOTIMG_ARGS := --ramdisk_offset $(BOARD_RAMDISK_OFFSET) --tags_offset $(BOARD_KERNEL_TAGS_OFFSET)
BOARD_CUSTOM_BOOTIMG := true
BOARD_CUSTOM_BOOTIMG_MK := $(LOCAL_PATH)/mkbootimg.mk
#BOARD_SYSTEMIMAGE_PARTITION_SIZE := 671088640 # 640 Mb stock partition table
BOARD_SYSTEMIMAGE_PARTITION_SIZE := 3001024512 # 2.8 Gb
BOARD_USERDATAIMAGE_PARTITION_SIZE := 11196694528
BOARD_CACHEIMAGE_PARTITION_SIZE := 387973120
BOARD_BOOTIMAGE_PARTITION_SIZE := 20971520
BOARD_PERSISTIMAGE_PARTITION_SIZE := 16777216
BOARD_RECOVERYIMAGE_PARTITION_SIZE := 20971520
BOARD_FLASH_BLOCK_SIZE := 131072
TARGET_KERNEL_CLANG_COMPILE := false
TARGET_KERNEL_ADDITIONAL_FLAGS := \
    HOSTCFLAGS="-fuse-ld=lld -Wno-unused-command-line-argument"

# LINEAGEHW
JAVA_SOURCE_OVERLAYS := org.lineageos.hardware|$(LOCAL_PATH)/lineagehw|**/*.java

# LightHAL
TARGET_LIGHTHAL_VARIANT := tegra

# Malloc
MALLOC_SVELTE := true

# OTA mocha
# Android 15's board_config.mk defaults AB_OTA_UPDATER to true when unset;
# this device updates via recovery (non-A/B), so force it off. It also makes
# TARGET_OTA_ALLOW_NON_AB true, which disables brotli compression for the
# non-A/B full OTA package.
AB_OTA_UPDATER := false
TARGET_RELEASETOOLS_EXTENSIONS := device/xiaomi/mocha/releasetools

# Memfd
TARGET_HAS_MEMFD_BACKPORT := true

# Offmode Charging
HEALTHD_ENABLE_TRICOLOR_LED := true
BOARD_CHARGER_ENABLE_SUSPEND := true
BOARD_CHARGER_SHOW_PERCENTAGE := true
BOARD_CHARGER_DISABLE_INIT_BLANK := true
BACKLIGHT_PATH := /sys/devices/platform/tegra12-i2c.0/i2c-0/0-002c/backlight/lcd-backlight/brightness
RED_LED_PATH := /sys/class/leds/red/brightness
GREEN_LED_PATH := /sys/class/leds/green/brightness
BLUE_LED_PATH := /sys/class/leds/blue/brightness

# Per-application sizes for shader cache
MAX_EGL_CACHE_SIZE := 4194304
MAX_EGL_CACHE_ENTRY_SIZE := 262144

# PowerHAL
TARGET_POWERHAL_VARIANT := tegra

# Properties
TARGET_SYSTEM_PROP += device/xiaomi/mocha/system.prop
TARGET_PRODUCT_PROP += device/xiaomi/mocha/product.prop

# Recovery
TARGET_RECOVERY_DEVICE_DIRS += device/xiaomi/mocha
TARGET_RECOVERY_FSTAB := device/xiaomi/mocha/initfiles/fstab.tn8
BOARD_NO_SECURE_DISCARD := true

# RenderScript
OVERRIDE_RS_DRIVER := libnvRSDriver.so
BOARD_OVERRIDE_RS_CPU_VARIANT_32 := cortex-a15

# SELinux
SELINUX_IGNORE_NEVERALLOWS := true
# This checkout keeps NVIDIA's common, Lineage common, and Mocha policy rules
# in the device repository itself. The separately synced device/nvidia policy
# project is optional, so an absent checkout must not stop product parsing.
-include device/nvidia/sepolicy/sepolicy.mk
BOARD_SEPOLICY_DIRS += \
    $(LOCAL_PATH)/sepolicy/common \
    $(LOCAL_PATH)/sepolicy/lineage-common \
    $(LOCAL_PATH)/sepolicy/mocha

# [enforcing bring-up 2026-11-26] Rules that must reference platform-private
# types (dex2oat, and historically storaged) cannot live in BOARD_SEPOLICY_DIRS
# (vendor policy): the build rejects unknown types. SYSTEM_EXT private policy
# compiles together with the platform policy, where those types exist.
SYSTEM_EXT_PRIVATE_SEPOLICY_DIRS += \
    $(LOCAL_PATH)/sepolicy/system_ext

# SHIMS
# Fix: map libnvomxadaptor.so -> libnvomxadaptor_shim.so. The NVIDIA hardware
# OMX adaptor references the old ABI symbol GraphicBuffer(ANativeWindowBuffer*,
# bool), removed in Android 10+, so the shim must be preloaded to supply it or
# hardware video decoding is unavailable.
# [mocha 2026-12-10] The source-built HWC2 composer that was tried here is not
# shipped. It loads and composites through the display controller (verified:
# "Failed to test commit" 104 -> 0, composition efficiency 0 -> 0.79), but on
# this kernel every frame costs about a second in its userspace path, so the
# vendor HWC1 blob stays in place. The source lives on the lineageos-23-hwc2
# branches together with the kernel side it needs (FLIP4 and
# TEGRA_DC_EXT_SET_PROPOSED_BW_3); the kernel keeps those two entry points
# because they are harmless here and are what a future attempt will need.
#
# What the exercise did leave behind, in system.prop: letting the composer take
# the layers it can is worth keeping on - 28 ms median with 3.5 % janky frames
# against 48 ms and 41.7 % when everything was forced through the GPU.

TARGET_LD_SHIM_LIBS := \
    /system/vendor/lib/libnvcap_video.so|libshims_ui.so \
    /system/vendor/lib/libnvgr.so|libshim_atomic.so \
    /system/vendor/lib/libnvomxadaptor.so|libnvomxadaptor_shim.so \
    /system/vendor/lib/libsensors.lsm6db0.so|libsensors_fastsys_shim.so
# Fix (boot time, 2026-11-16): map a shim onto the sensor HAL blob.
# libsensors.lsm6db0.so calls system("rm -rf /sys/bus/iio/devices/...") during
# init, which costs 1.5-2 s on Android 14 (posix_spawn sh + waitpid) and always
# fails because it deletes sysfs nodes. sensorservice therefore took 5.68 s to
# register and DeviceStateManagerService waited for it in lockstep for 6 s (first
# boot log: "Waiting for service 'sensorservice'", 14.600 -> 20.614). The shim
# short-circuits that one useless call and forwards every other command to libc,
# see the header of shims/libsensors_fastsys_shim.cpp.

# ============================================================================
# Camera blob shim mapping - implemented but **disabled by default**. Why:
# ----------------------------------------------------------------------------
# What exists (all code is in tree, restore any time):
#   camera/mocha_camera_shim.cpp      ABI forwarding for CameraMetadata/Fence/
#                                     SensorManager + libstdc++ iostream +
#                                     NvPHSSetThrottle + the new NvRmSync API
#   camera/stub_libcameraservice.cpp  empty stub, SONAME faked to libcameraservice.so
#   camera/stub_libpowerservice_client.cpp  minimal PowerServiceClient
#   camera/libbeautify_stub.cpp       replaces the vendor beautify library whose
#                                     libFaceProc dependency has TEXTREL
#
# Measured result (on device, 2026-11):
#   With all of the above, camera.vendor.tegra.so does dlopen (ALL OK) and
#   cameraserver really enters the blob's initialisation. But the path cannot work
#   on the **current kernel**:
#
#   1) The blob uses the old NVIDIA PCL path and hard-codes "/dev/camera". The
#      device tree used to mkdir /dev/camera as a directory, and the blob logged
#      "NvcImager_Open: Can not open camera device /dev/camera: Is a directory".
#      (Fixed since: /dev/camera is a symlink to /dev/camera.pcl.)
#
#   2) After that fix the blob probes the PCL chips one by one, all failing with a
#      4 s timeout each:
#        PCLDeviceRead: pcl_OV5693 1 - -1
#        PCLDeviceRead: pcl_IMX135 2 - -1
#        PCLDeviceRead: pcl_AR0261 3 - -1   ... 7 in total
#      because this kernel's camera device tree was rewritten around the **V4L2
#      subdev framework** (tegra124-mocha-camera-mc.dtsi: imx179@10 / ov5693@36 /
#      ad5823@0c) with no PCL node layout at all, only an empty pcl-generic shell.
#
#   3) Worst of all, those I2C probe timeouts hold the i2c bus lock for a long
#      time and **hang the whole system** (measured: every adb shell blocked,
#      adb reboot ignored, only a long power press helped).
#
# So the right path is the V4L2 HAL written for this device tree
# (camera/MochaCameraHAL.cpp + CameraPipeline.cpp + isp/ + v4l2/ + tuning/),
# not more blob work. Until the HAL switch-over is complete the shim mapping must
# stay off, otherwise the device hangs during boot.
#
# To restore: uncomment the two lines below, bring CameraWrapper.cpp back from git
# history (before commit 937cb6c) and set its persist.mocha.camera.blob_preload
# getprop switch to 1.
# TARGET_LD_SHIM_LIBS += \
#     /system/lib/hw/camera.vendor.tegra.so|libmocha_camera_shim.so \
#     /system/lib/hw/camera.vendor.tegra.so|libcameraservice_mocha.so
# ============================================================================

# ThermalHAL
TARGET_THERMALHAL_VARIANT := tegra

# WEBGL in WebKit
ENABLE_WEBGL := true

# Wifi related defines
BOARD_WPA_SUPPLICANT_DRIVER      := NL80211
WPA_SUPPLICANT_VERSION           := VER_0_8_X
BOARD_WPA_SUPPLICANT_PRIVATE_LIB := lib_driver_cmd_bcmdhd
BOARD_WLAN_DEVICE                := bcmdhd
BOARD_HOSTAPD_DRIVER             := NL80211
BOARD_HOSTAPD_PRIVATE_LIB        := lib_driver_cmd_bcmdhd
WIFI_DRIVER_FW_PATH_STA          := "/vendor/firmware/fw_bcmdhd.bin"
WIFI_DRIVER_FW_PATH_AP           := "/vendor/firmware/fw_bcmdhd_apsta.bin"
WIFI_DRIVER_FW_PATH_PARAM        := "/sys/module/bcmdhd/parameters/firmware_path"
#WIFI_DRIVER_MODULE_ARG           := "iface_name=wlan0"
#WIFI_DRIVER_MODULE_NAME          := "bcmdhd"
WIFI_HIDL_UNIFIED_SUPPLICANT_SERVICE_RC_ENTRY := true
               
# Zygote whitelist extra paths
ZYGOTE_WHITELIST_PATH_EXTRA := \"/dev/nvhost-ctrl\",\"/dev/nvmap\"

# Security patch level
VENDOR_SECURITY_PATCH := 2025-04-05

# The legacy NVIDIA property namespace (persist.tegra.*, ctl.consolemode,
# audio., ...) is referenced throughout the vendor blobs and rc files; renaming
# every property to persist.vendor.* is not viable. Opt out of the vendor
# property namespace VTS check (contexts are still correct: vendor_default_prop).
BUILD_BROKEN_VENDOR_PROPERTY_NAMESPACE := true

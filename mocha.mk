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
LOCAL_PATH := device/xiaomi/mocha

# The 3.10 zImage does not embed extractable kernel configs, so the OTA
# VINTF kernel requirement check (auto-enabled by SHIPPING_API_LEVEL >= 29)
# cannot run. Skip it.
PRODUCT_OTA_ENFORCE_VINTF_KERNEL_REQUIREMENTS := false


# Vendor Blob
$(call inherit-product-if-exists, vendor/xiaomi/mocha/mocha-vendor.mk)
$(call inherit-product-if-exists, vendor/xiaomi/mocha/consolemode-blobs.mk)

# API
PRODUCT_PACKAGES += $(PRODUCT_PACKAGES_SHIPPING_API_LEVEL_34)

# APEX
# [2026-11-29 boot fix] A15 defaults PRODUCT_COMPRESSED_APEX to true (updatable_apex.mk),
# which shipped 21 .capex files. Activating a decompressed capex needs dm-verity
# (boot log: apexd "DM_TABLE_LOAD failed: Invalid argument" / avc module_request
# kmod="dm-verity"), and the 3.10 kernel has no CONFIG_DM_VERITY: apexd hung, the
# com.android.art/tethering/permission capexes never activated, linkerconfig
# generated an incomplete configuration and zygote (libnativeloader.so), netd
# (libnetd_updatable.so) and app_process all died with CANNOT LINK. The A14 tree
# ships uncompressed APEXes for the same reason.
# Also set in build/make/target/product/updatable_apex.mk (patch 0003) so the
# default cannot resurface regardless of product-variable inheritance order.
PRODUCT_COMPRESSED_APEX := false

# [2026-11-29 boot fix] 32-bit vendor blobs (gralloc.nvgpu, hwcomposer.tegra,
# lights.tegra, libnvos -> ussrd) reference the legacy C++ runtime name
# libstdc++.so. Ship the vendor variant plus the /vendor/lib/libstdc++.so
# symlink, same as GuaiYiHu sfo (libshims/Android.bp install_symlink).
# NOTE: libnetd_updatable.so deliberately has NO PRODUCT_PACKAGES entry: A15
# builds it only for the tethering APEX (apex_available rejects the platform
# variant for stub libraries), and that is how stock works - netd resolves it
# from /apex/com.android.tethering/lib once linkerconfig runs with the APEXes
# actually activated (uncompressed since the capex/dm-verity fix above).
PRODUCT_PACKAGES += \
    PerfModeTile \
    libstdc++_vendor \
    mocha-libstdc++-link32

PRODUCT_COPY_FILES += \
    device/xiaomi/mocha/initfiles/omx/android.hardware.media.omx@1.0-service.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/android.hardware.media.omx@1.0-service.rc \
    $(LOCAL_PATH)/configs/ld.config.txt:$(TARGET_COPY_OUT_SYSTEM)/etc/swcodec/ld.config.txt

# Audio
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/audio/audio.mocha.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio.mocha.xml \
    $(LOCAL_PATH)/audio/audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_configuration.xml \
    $(LOCAL_PATH)/audio/nvaudio_conf.xml:$(TARGET_COPY_OUT_VENDOR)/etc/nvaudio_conf.xml  \
    $(LOCAL_PATH)/audio/audio_effects.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_effects.xml

# [2026-11-18 fix, affects screen recording] vndservicemanager must be listed explicitly.
#
# This product is system-as-root with no separate vendor partition and never
# inherits base_vendor.mk, the only place vndservicemanager lives
# (build/make/target/product/base_vendor.mk:95). /vendor/bin therefore lacked the
# binary, init.rc's `start vndservicemanager` failed on every boot and nothing was
# listening on /dev/vndbinder.
#
# Consequence (measured): any vendor process touching AIDL/vndbinder blocks forever.
# In media.codec GraphicBufferMapper tries the Gralloc5 (AIDL) path first and
# AServiceManager_isDeclared() asks vndservicemanager; without a context object it
# retries every second and never returns ("Waiting 1s on context object on
# /dev/vndbinder"), so BufferQueueProducer::dequeueBuffer hangs, the encoder input
# Surface never gets a frame and screenrecord reports "recorded 0 frames" (camera
# recording likewise produced nothing). With this package the Gralloc5 probe fails
# fast and falls back to the HDFIDL/Gralloc2 path.
PRODUCT_PACKAGES += \
    vndservicemanager

# [2026-11-23] OpenCamera and the KernelSU manager are not preset; install them
# after boot. The original-signature APKs collide with the build's preset pipeline
# (re-signing breaks the KernelSU check, PRESIGNED strips v2, do-not-alter trips the
# compressed-dex check - see vendor proprietary/Android.mk). The APKs live in
# vendor/xiaomi/mocha/proprietary/app/.

PRODUCT_PACKAGES += \
    android.hardware.audio.service \
    android.hardware.audio@7.1-impl \
    android.hardware.audio.effect@7.0-impl \
    android.hardware.soundtrigger@2.2-impl \
    audio.usb.default \
    audio.r_submix.default \
    audio.primary.tegra \
    libaudiohalcm \
    libaudio-resampler \
    libaudiospdif \
    libtinycompress \
    tinycap_mocha \
    tinymix_mocha \
    tinyplay_mocha \
    tinypcminfo_mocha \
    libtinyalsa

# Audio configuration
PRODUCT_COPY_FILES += \
    frameworks/av/services/audiopolicy/config/a2dp_in_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/a2dp_in_audio_policy_configuration.xml \
    frameworks/av/services/audiopolicy/config/audio_policy_volumes.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_volumes.xml \
    frameworks/av/services/audiopolicy/config/bluetooth_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/bluetooth_audio_policy_configuration.xml \
    frameworks/av/services/audiopolicy/config/default_volume_tables.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables.xml \
    frameworks/av/services/audiopolicy/config/r_submix_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/r_submix_audio_policy_configuration.xml \
    frameworks/av/services/audiopolicy/config/usb_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/usb_audio_policy_configuration.xml

PRODUCT_COPY_FILES += \
    frameworks/av/services/audiopolicy/enginedefault/config/example/phone/audio_policy_engine_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_engine_configuration.xml \
    frameworks/av/services/audiopolicy/enginedefault/config/example/phone/audio_policy_engine_default_stream_volumes.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_engine_default_stream_volumes.xml \
    frameworks/av/services/audiopolicy/enginedefault/config/example/phone/audio_policy_engine_product_strategies.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_engine_product_strategies.xml \
    frameworks/av/services/audiopolicy/enginedefault/config/example/phone/audio_policy_engine_stream_volumes.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_engine_stream_volumes.xml

# [mocha 2026-12-24] Watchdogs are shipped for opt-in use only; all automatic
# reboots are disabled by default (kernel.panic=0, neither service started).
# Set persist.mocha.bootwatchdog=1 / persist.mocha.hangwatchdog=1 and start the
# service to enable them while supervising the device.
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/initfiles/mocha_boot_watchdog.sh:system/bin/mocha_boot_watchdog.sh

# [mocha 2026-12-24] Runtime hang watchdog (disabled by default).
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/initfiles/mocha_hang_watchdog.sh:system/bin/mocha_hang_watchdog.sh \
    $(LOCAL_PATH)/initfiles/mocha_hang_watchdog.rc:system/etc/init/mocha_hang_watchdog.rc

# [mocha 2026-12-14] GPU frequency governor setup; see the script for why.
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/initfiles/mocha_gpu_setup.sh:system/bin/mocha_gpu_setup.sh

# [mocha 2026-12-27] Early-boot stall evidence collector (diagnostic only,
# never reboots; off with persist.mocha.bootstall=0).
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/initfiles/mocha_boot_stall.sh:system/bin/mocha_boot_stall.sh

# Bluetooth
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/bluetooth/bt_vendor.conf:system/etc/bluetooth/bt_vendor.conf \
    $(LOCAL_PATH)/initfiles/init.btloader.sh:system/bin/init.btloader.sh \
    $(LOCAL_PATH)/initfiles/mocha_app_cache_tmpfs.sh:system/bin/mocha_cache_tmpfsd

PRODUCT_PACKAGES += \
    libbt-vendor \
    audio.bluetooth.default \
    android.hardware.bluetooth.audio@2.1-impl \
    android.hardware.bluetooth@1.0-impl \
    android.hardware.bluetooth@1.0-service

# TEGRA_BT
# [BT scan fix 2026-11-26] Remote name requests fail with
# HCI_ERR_PAGE_TIMEOUT on this platform (3.10 brcm shared transport),
# leaving inquiry results unnamed; Android 14 Settings hides unnamed
# devices, so the pairing UI showed an empty "Available devices" list.
# Show them (with the MAC as label) until the paging issue is fixed.
PRODUCT_PROPERTY_OVERRIDES += \
    bluetooth.profile.asha.central.enabled=true \
    bluetooth.profile.a2dp.source.enabled=true \
    bluetooth.profile.avrcp.target.enabled=true \
    bluetooth.profile.gatt.enabled=true \
    bluetooth.profile.hid.host.enabled=true \
    bluetooth.profile.hid.device.enabled=true \
    bluetooth.profile.hfp.ag.enabled=true \
    bluetooth.profile.opp.enabled=true \
    bluetooth.profile.pan.nap.enabled=true \
    persist.bluetooth.showdeviceswithoutnames=true \
    bluetooth.profile.pan.panu.enabled=true \
    bluetooth.profile.pbap.server.enabled=true \
    bluetooth.profile.map.server.enabled=true \
    bluetooth.profile.bap.broadcast.assist.enabled=false \
    bluetooth.profile.bap.unicast.client.enabled=false \
    bluetooth.profile.bas.client.enabled=false \
    bluetooth.profile.ccp.server.enabled=false \
    bluetooth.profile.hap.client.enabled=false \
    bluetooth.profile.csip.set_coordinator.enabled=false \
    bluetooth.profile.vcp.controller.enabled=false \
	persist.bluetooth.turn_off_bt_main_thread=true \
    ro.bluetooth.request.master=true \
    ro.bluetooth.remote.autoconnect=true \
    bluetooth.a2dp.sink.enabled=false

# Runtime hygiene: two things today's debugging tripped over.
#
# use_freezer=false - the cached-app freezer needs a working freezer cgroup,
# and this kernel cannot provide one: it is 3.10.108, which predates cgroup v2
# entirely (v2 arrived in 3.16), and /dev/freezer is not mounted either, so
# /sys/fs/cgroup/uid_X creation fails on every process start. AMS's
# isFreezerSupported() already fails on the missing /dev/freezer, so freezing
# never really engages - the property makes that state explicit instead of
# accidental. The real fix is the cgroup v2 backport from SmokeR24.1-kernel
# stable (same 3.10.108 base, see the merge plan in .workbuddy notes); until
# that lands, do not let AMS half-freeze apps.
#
# persist.logd.size - the default logd buffer is 256 KiB and gets overwritten
# within minutes, which cost us the scene of a mediaserver lockup today. 4 MiB
# keeps a full boot plus some debugging around.
PRODUCT_PROPERTY_OVERRIDES += \
    persist.device_config.activity_manager_native_boot.use_freezer=false \
    persist.logd.size=4M

# Camera
# Fix: the vendor NVIDIA camera blob (camera.vendor.tegra.so) reads
# /system/etc/nvcamera.conf and /system/etc/model_frontal.xml by absolute path (see
# the blob's NvCameraHal), so copying them to /vendor/etc/ left the blob without
# config and camera init failed. Copy them to system/etc/ instead, same as
# Dargons10/Device-Xiaomi-Mocha-Nexus9EGL-S.
# [mocha 2026-12-11] The Vulkan ICD manifest. vulkan.tegra.so and the whole
# libnvrm family are in the image, but nothing told the loader they exist:
# /vendor/etc/vulkan/icd.d/ was absent, so vkCreateInstance failed with no
# driver to load and the composer fell back to "no GPU executor". The composer's
# own GPU path (hwcvk.tegra) needs this to come up.
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/vulkan/vulkan.tegra.json:$(TARGET_COPY_OUT_VENDOR)/etc/vulkan/icd.d/vulkan.tegra.json

PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/camera/nvcamera.conf:system/etc/nvcamera.conf \
    $(LOCAL_PATH)/camera/model_frontal.xml:system/etc/model_frontal.xml

# Note: the camera wrapper (camera.tegra) was the original approach (CameraWrapper +
# Camera3Wrapper around the vendor blob). Its sources were removed when the in-house
# V4L2 HAL3 landed (see git history).
#
# Fix (camera count = 0): the vendor blob camera.vendor.tegra.so fails to dlopen on
# Android 14, missing 2 DT_NEEDED files and 9 Android C++ ABI symbols. The shim
# approach is described in camera/Android.mk and the header of
# shims/mocha_camera_shim.cpp. These fallback libraries go into the image:
#     libcameraservice_mocha     -> builds libcameraservice_mocha.so with SONAME
#                                   libcameraservice.so (empty stub)
#     libpowerservice_client     -> PowerServiceClient ctor + sendPowerHint
#     libmocha_camera_shim       -> CameraMetadata/Fence/SensorManager ABI forwarding
#     libbeautify                -> replaces the vendor beautify library (that one
#                                   depends on libFaceProc.so with TEXTREL, which
#                                   Android 14 refuses to load)
# libmocha_camera_shim is preloaded through TARGET_LD_SHIM_LIBS in BoardConfig.mk.
PRODUCT_PACKAGES += \
    camera.device@1.0-impl \
    android.hardware.camera.provider@2.4-impl \
    android.hardware.camera.provider@2.4-service \
    camera.tegra \
    libcameraservice_mocha \
    libpowerservice_client \
    libmocha_camera_shim \
    libbeautify

# Comm Permissions
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.software.sip.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.sip.xml \
    frameworks/native/data/etc/android.software.sip.voip.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.sip.voip.xml

# Configstore HAL
PRODUCT_PACKAGES += \
    android.hardware.configstore@1.1-service

# ChargerTile
PRODUCT_PACKAGES += \
    charger \
    charger_res_images

# Charging LED
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/initfiles/charger_led.sh:system/bin/charger_led.sh

# DRM HAL
PRODUCT_PACKAGES += \
    android.hardware.drm-service.clearkey

# Display Device Config
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/configs/displayconfig/display_id_0.xml:$(TARGET_COPY_OUT_VENDOR)/etc/displayconfig/display_id_0.xml

# fastbootd
PRODUCT_PACKAGES += \
    fastbootd

# FM Radio (Broadcom BCM4354)
# Full chain (working since 2026-11-16):
#   1) kernel: CONFIG_V4L2_FM_DRIVER=y, drivers/bluetooth/broadcom/v4l2_fm_driver/
#      -> provides /dev/radio0 (V4L2 radio device)
#   2) libfmradio.v4l2-fm.so - the V4L2 backend, open("/dev/radio0"), dlopen'ed by
#      libfmjni (installed in /system/lib to match LIBRARY_PATH)
#   3) libfmjni.so - JNI layer registering com/android/fmradio/FmNative for the
#      FMRadio app's System.loadLibrary("fmjni") (/system/lib)
#   4) brcm-uim-sysfs - switches the BCM4354 from BT HCI to UIM/FM mode by writing
#      the bcm_ldisc sysfs nodes (/system/bin, started by init)
#   5) FMRadio - the ROM's own FM app (packages/apps/FMRadio)
#
# Why it did not work before (solved):
#   - libfmjni was an Android.mk module while FMRadio's jni_libs is a Soong
#     property, so it did not resolve: "FMRadio depends on undefined module libfmjni"
#   -> converted to libfmjni/Android.bp (see that file's header)
#   - FMRadio ships an MTK libfmjni that is incompatible with this chip
#   -> BoardConfig.mk sets BOARD_HAVE_MTK_FM := true to drop its namespace
# mocha 22.2: libfmjni dropped - upstream FMRadio ships an unconditional
# Soong libfmjni (qcom/slsi/default, no MTK switch anymore) that collides
# with our V4L2 backend. FM non-functional until the V4L2 jni is
# reintegrated; keep the radio helpers.
PRODUCT_PACKAGES += \
    libfmradio.v4l2-fm \
    brcm-uim-sysfs \
    FMRadio

# Graphics
PRODUCT_AAPT_CONFIG += xlarge large
TARGET_SCREEN_HEIGHT := 2048
TARGET_SCREEN_WIDTH := 1536
TARGET_TEGRA_VERSION := t124

# [mocha 2026-12-11] composer@2.4-service loads hwcomposer.tegra as a passthrough
# HWC2 implementation. The reference build on this hardware pairs exactly these,
# and also ships hwcvk.tegra - the composer's own GPU path, which lets it draw
# the client range itself instead of handing every buffer to SurfaceFlinger.
# (Note to self: no comment lines inside this continued list - make reads them as
# the end of the variable and the product spec disappears.)
# [mocha 2026-12-16] hwcvk.tegra is deliberately not shipped from here: it is
# the composer's Vulkan GPU path, and this board has no working Vulkan - every
# driver build tried either fails to load or kills SurfaceFlinger. The composer
# already starts through the graceful failure ("Vulkan did not come up") every
# boot, so the module could only ever ship a library that fails.
PRODUCT_PACKAGES += \
    android.hardware.graphics.allocator@2.0-impl \
    android.hardware.graphics.allocator@2.0-service \
    android.hardware.graphics.composer@2.4-service \
    hwcomposer.tegra \
    hwcgovernor.tegra \
    android.hardware.graphics.mapper@2.0-impl-2.1 \
    android.hardware.renderscript@1.0-impl \
    gralloc.tegra

# Shims
# Fix: add libnvomxadaptor_shim, providing the old GraphicBuffer ABI symbols the
# NVIDIA hardware OMX adaptor needs (preloaded via TARGET_LD_SHIM_LIBS).
# libsensors_fastsys_shim short-circuits the sensor blob's pointless
# system("rm -rf /sys/...") fork; measured, that cuts sensorservice readiness from
# 5.7 s to a bit over 2 s and shortens DeviceStateManagerService's wait accordingly.
PRODUCT_PACKAGES += \
    libs \
    libshim_zw \
    libshim_atomic \
    libshims_ui \
    libnvomxadaptor_shim \
    libsensors_fastsys_shim

# HIDL
PRODUCT_ENFORCE_VINTF_MANIFEST_OVERRIDE := true
PRODUCT_PACKAGES += \
    hwservicemanager \
    android.hidl.allocator@1.0-service \
    android.hidl.base@1.0 \
    android.hidl.manager@1.0 \
    android.hidl.manager-V1.0-java \

# Binder
PRODUCT_PACKAGES += \
    libhidltransport \
    libhwbinder

# Gatekeeper
PRODUCT_PACKAGES += \
    android.hardware.gatekeeper@1.0-service.software

# Healthd
PRODUCT_PACKAGES += \
    android.hardware.health@2.1-impl \
    android.hardware.health@2.1-impl.recovery \
    android.hardware.health@2.1-service

# Key layouts
PRODUCT_PACKAGES += \
    tegra-kbc.kl \
    Vendor_0955_Product_7210.kl

# Keymaster
PRODUCT_PACKAGES += \
    android.hardware.keymaster@4.1-service

# Light
PRODUCT_PACKAGES += \
	android.hardware.light@2.0-impl \
    android.hardware.light@2.0-service

# Media_omx config
PRODUCT_PACKAGES += \
    android.hardware.media.omx@1.0-service \
    libstagefrighthw \
    libaeabi_shim \
    mctest

# Media nvidia
PRODUCT_COPY_FILES += \
    frameworks/av/media/libstagefright/data/media_codecs_google_audio.xml:$(TARGET_COPY_OUT_VENDOR)/etc/media_codecs_google_audio.xml \
    frameworks/av/media/libstagefright/data/media_codecs_google_video.xml:$(TARGET_COPY_OUT_VENDOR)/etc/media_codecs_google_video.xml \
    $(LOCAL_PATH)/media/media_codecs.xml:$(TARGET_COPY_OUT_VENDOR)/etc/media_codecs.xml \
    $(LOCAL_PATH)/media/media_profiles_V1_0.xml:$(TARGET_COPY_OUT_VENDOR)/etc/media_profiles_V1_0.xml \
    $(LOCAL_PATH)/media/media_codecs_performance.xml:$(TARGET_COPY_OUT_VENDOR)/etc/media_codecs_performance.xml

# Memtrack
PRODUCT_PACKAGES += \
	android.hardware.memtrack@1.0-impl \
    android.hardware.memtrack@1.0-service

# Modules
PRODUCT_COPY_FILES += \
	$(LOCAL_PATH)/prebuilt/modules/baseband_usb_chr.ko:system/lib/modules/baseband_usb_chr.ko \
	$(LOCAL_PATH)/prebuilt/modules/gspca_main.ko:system/lib/modules/gspca_main.ko \
	$(LOCAL_PATH)/prebuilt/modules/mbt8897.ko:system/lib/modules/mbt8897.ko \
	$(LOCAL_PATH)/prebuilt/modules/raw_ip_net.ko:system/lib/modules/raw_ip_net.ko \
	$(LOCAL_PATH)/prebuilt/modules/sd8897.ko:system/lib/modules/sd8897.ko \
	$(LOCAL_PATH)/prebuilt/modules/sd8897mlan.ko:system/lib/modules/sd8897mlan.ko \
	$(LOCAL_PATH)/prebuilt/modules/tcrypt.ko:system/lib/modules/tcrypt.ko \
	$(LOCAL_PATH)/prebuilt/modules/modules.alias:system/lib/modules/modules.alias \
	$(LOCAL_PATH)/prebuilt/modules/modules.dep:system/lib/modules/modules.dep \
	$(LOCAL_PATH)/prebuilt/modules/modules.softdep:system/lib/modules/modules.softdep

# Net
PRODUCT_PACKAGES += \
    android.system.net.netd@1.0 \
    libandroid_net \
    libnl \
    netutils-wrapper-1.0

# NVIDIA
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/permissions/com.nvidia.blakemanager.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/com.nvidia.blakemanager.xml \
    $(LOCAL_PATH)/permissions/com.nvidia.feature.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/com.nvidia.feature.xml \
    $(LOCAL_PATH)/permissions/com.nvidia.feature.opengl4.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/com.nvidia.feature.opengl4.xml \
    $(LOCAL_PATH)/permissions/com.nvidia.nvsi.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/com.nvidia.nvsi.xml

# Enable nvidia framework enhancements if available
-include vendor/lineage/product/nvidia.mk

# Codec selection on Android 15: Codec2 must stay ENABLED.
#
# Android 14 still shipped the OMX software codecs (libstagefright_soft_avcdec /
# _avcenc and friends inside media.codec), which is why this device used to run
# with debug.stagefright.ccodec=0: media.swcodec maps decoder output through
# tegra's NvGrLock, and a player that dies mid-playback could leave that lock
# owned by no live thread, wedging every later decoder in the process.
#
# Android 15 removed those OMX software components: the platform software codecs
# now live only in com.android.media.swcodec (c2.android.*). With ccodec=0 the
# codec list therefore contains no usable software decoder and no encoder at all,
# so screenrecord dies with "unable to create video/avc codec instance" and video
# playback has nothing to fall back to. Verified on 2026-11-30.
#
# 2 = every c2.android.* component is available and ranked first; that is the
# configuration this tree needs. The NvGrLock risk is handled by keeping the
# c2-poolmask below at BUFFERQUEUE|GRALLOC|ION|BLOB.
#
# History of the Codec2 era (kept because the c2-poolmask property is still
# honoured):
#
# c2-poolmask must include BUFFERQUEUE: 0xF0000 = ION|GRALLOC|BUFFERQUEUE|BLOB.
# BLOB-only (0x80000) left the decoder output blocks without a bqId, so under BLAST
# attachBuffer failed every frame with INVALID_OPERATION(-38) and playback had sound
# but no picture - it also wedged mediaserver's NPDecoder, taking every MediaPlayer
# down with it.
#
# The ccodec=4 ranking era used two properties OmxInfoBuilder reads directly
# (frameworks/av/media/libstagefright/OmxInfoBuilder.cpp:141):
#
#   omx_default_rank           default for hardware OMX, 0x100
#   omx_default_rank.sw-other  default for OMX.google video, 0x210
#
# and by the Codec2 software rank, 0x200. Raising the hardware OMX rank to 768
# puts the NVIDIA decoders behind Codec2, and dropping the OMX.google video rank
# to 100 puts them in front of it:
#
#   OMX.google video (100) -> c2.android (512) -> OMX.Nvidia (768)
#   OMX.google audio (16, its own property) stays first for audio.
#
# A warning if the ranking is ever "fixed" through media_codecs.xml instead: the
# rank attribute there is parsed with sscanf("%u%c"), i.e. decimal only.
# rank="0x300" silently fails to parse and the component keeps its default rank -
# exactly how the first attempt at this ended up changing nothing.
# [mocha 2026-12-16] c2-poolmask is deliberately NOT set.
#
# It was 0xF0000 (ION|GRALLOC|BUFFERQUEUE|BLOB), carried from the Android 15
# era where it kept the decoder output blocks reachable under BLAST. On
# Android 16 that mask selects no allocator the software codec APEX can use:
# every c2.android.* video decoder wedges on its first few buffers - measured,
# a 320x180 HEVC file fed 4 samples and decoded 0 frames in 300 seconds - and
# any player showing such a stream hangs. The same file at the platform
# default (property unset) decodes all 75 samples into 76 frames.
#
# Verified across the matrix with the default: h264 Baseline/Main/High-1080p
# (hardware OMX.Nvidia), VP8 (hardware) and HEVC 720p (software) all decode
# completely; HEVC has no hardware on this SoC and plays through c2.android.
#
# ccodec=2 stays: it ranks c2.android.* first for encoders (screenrecord's
# c2.android.avc.encoder) and keeps both codec families listed. swcodec=true
# is what makes MediaCodecList sort candidates hardware-first, which is why
# the NVIDIA hardware decoders win the races they can actually run.
PRODUCT_PROPERTY_OVERRIDES += \
    debug.stagefright.ccodec=2 \
    debug.stagefright.omx_default_rank=768 \
    debug.stagefright.omx_default_rank.sw-other=100 \
    debug.stagefright.swcodec=true

# [mocha 2026-12-15] swcodec=true makes MediaCodecList sort its candidates,
# and the sort (patched in frameworks/av) puts hardware codecs first - which is
# now right for this device, because the NVIDIA hardware decoders work:
#
#   decoder: OMX.Nvidia.h264.decode
#   fed 60 samples, decoded 61 frames (mctest, end to end through the file)
#   and the codec service holds /dev/nvhost-vic open while it runs.
#
# Without it no sort happens at all, the list keeps its build order, and
# c2.android wins every video decode - software, at four Cortex-A15s doing the
# work the VIC was built for. The software codecs stay listed (they are only
# ordered after the hardware ones), so a stream nothing hardware can take still
# plays, and an encoder the OMX side cannot initialise falls through to
# c2.android.avc.encoder as before.
#
# [mocha 2026-11-21] 4 = every component keeps its normal rank, so OMX (0x100)
# outranks Codec2 software (0x200) and OMX is tried first - which is what the
# device is meant to ship with: OMX first, Codec2 second, and both always
# present so a stream that one of them chokes on still plays on the other.
#
# That only works because the NVIDIA OMX decoders are pushed to rank 0x300 in
# media/media_codecs.xml. They cannot initialise on this kernel (no
# /dev/nvhost-msdec, and the 2014 blob predates the Android 14 ACodec buffer
# ABI), and at their default 0x100 they would win the race and leave the
# SurfaceView black with CodecException 0x80001000 - the bug fixed on the 13:10
# build by forcing ccodec=2. Ranking them last keeps them listed (some streams
# may still want them, and hiding them hides real failures) while making
# OMX.google.* the first choice.
#
# Resulting order per MIME: OMX.google.* (0x100) -> c2.android.* (0x200) ->
# OMX.Nvidia.* (0x300).

# History, because both conclusions in it still matter.
#
# ccodec=1 was the original value and left video black: option 1 ranks only the
# c2.android.* *audio* codecs first, so video still landed on the NVIDIA OMX
# decoders. Those cannot initialise on this kernel (no /dev/nvhost-msdec, and
# the 2014 blob predates the Android 14 ACodec buffer ABI), failing with
# CodecException 0x80001000: the SurfaceView stays black while the progress bar
# keeps running, which looked like a compositor bug for a long time.
#
# Forcing ccodec=2 fixed that by ranking all c2.android.* first. A 16-clip matrix
# (H.264 720p-4K, HEVC 8-bit 720p/1080p, VP9, VP8, MPEG-4 Part 2 in mp4/mkv/avi,
# 3GP, interlaced, anamorphic, non-16-aligned, AC3-in-MKV, H.264 in MPEG-TS)
# rendered correctly with it, encoder side included (screenrecord ->
# c2.android.avc.encoder, playable).
#
# It is 4 now, for the ordering described above: the same protection is provided
# by ranking the NVIDIA decoders last in media/media_codecs.xml instead of by
# suppressing Codec2, so OMX can still be tried first.
#
# Still unsupported for other reasons: HEVC Main10 (no 10-bit decoder at all)
# and MPEG-2 (no software decoder in this build, the NVIDIA one fails).
#
# The earlier claim "C2 software video output to a Surface is always black" was
# a misdiagnosis - the black layers were NVIDIA decoders being selected; C2
# decode to a SurfaceView composites fine under the forced GPU composition.

# Packages the inherited product lists ship but this board cannot use; see
# RemovePackages/Android.mk for which one and why.
PRODUCT_PACKAGES += \
    RemovePackages

# Overlay
DEVICE_PACKAGE_OVERLAYS += \
    $(LOCAL_PATH)/overlay

# WiFi 6 backward-compatibility: disable the framework's WPA2->WPA3 (SAE)
# auto-upgrade, which the 2014 bcmdhd firmware cannot complete on WPA2/WPA3
# transition-mode APs. See rro_overlays/WifiSaeCompatOverlay for details.
PRODUCT_PACKAGES += WifiSaeCompatOverlay

# Software-PNO fallback: the legacy HAL/firmware have no offloaded PNO, so
# enable the framework's software PNO to keep scanning while the screen is
# off and WiFi is disconnected (without it, lost networks never reconnect).
# See rro_overlays/WifiSwPnoOverlay for details.
PRODUCT_PACKAGES += WifiSwPnoOverlay

# Partitions
$(call inherit-product, $(SRC_TARGET_DIR)/product/non_ab_device.mk)

# Permissions
# Vulkan: use Smoke's (lineage-19.1) matched blob set with isolation (2026-11-16):
#   1) The stock vulkan.tegra.so (Android24) and libglcore.so (20 MB) are mismatched,
#      their dispatch tables differ and CreateInstance crashes on a null pointer
#      (SEGV_MAPERR addr=0x4).
#   2) Smoke's matched pair - vulkan.tegra.so (Android28) + libglcore.so (11 MB) - is
#      used instead, with libglcore.so copied to libvkcore.so (same-length SONAME
#      rename) and the vulkan shim's dlopen("libglcore.so") rewritten to
#      dlopen("libvkcore.so"), so Vulkan runs on its own copy while EGL keeps the
#      original libglcore.so: physically isolated, no interference.
#   3) On this non-Treble board the linker namespace only has /vendor/lib, not
#      /vendor/lib/hw, so an extra copy of vulkan.tegra.so goes in /vendor/lib/
#      (see mocha-vendor-blobs.mk).
# Restores the three Vulkan feature declarations (copied from Smoke's device.mk).
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.vulkan.compute-0.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.vulkan.compute-0.xml \
    frameworks/native/data/etc/android.hardware.vulkan.level-1.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.vulkan.level.xml \
    frameworks/native/data/etc/android.hardware.vulkan.version-1_0_3.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.vulkan.version.xml \
    frameworks/native/data/etc/android.hardware.audio.low_latency.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.audio.low_latency.xml \
    frameworks/native/data/etc/android.hardware.audio.output.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.audio.output.xml \
    frameworks/native/data/etc/android.hardware.audio.pro.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.audio.pro.xml \
    frameworks/native/data/etc/android.hardware.bluetooth.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.bluetooth.xml \
    frameworks/native/data/etc/android.hardware.bluetooth_le.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.bluetooth_le.xml \
    frameworks/native/data/etc/android.hardware.camera.autofocus.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.camera.autofocus.xml \
    frameworks/native/data/etc/android.hardware.camera.front.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.camera.front.xml \
    frameworks/native/data/etc/android.hardware.camera.full.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.camera.full.xml \
    frameworks/native/data/etc/android.hardware.camera.raw.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.camera.raw.xml \
    frameworks/native/data/etc/android.hardware.ethernet.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.ethernet.xml \
    frameworks/native/data/etc/android.hardware.faketouch.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.faketouch.xml \
    frameworks/native/data/etc/android.hardware.location.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.location.xml \
    frameworks/native/data/etc/android.hardware.opengles.aep.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.opengles.aep.xml \
    frameworks/native/data/etc/android.hardware.sensor.accelerometer.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.sensor.accelerometer.xml \
    frameworks/native/data/etc/android.hardware.sensor.compass.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.sensor.compass.xml \
    frameworks/native/data/etc/android.hardware.sensor.gyroscope.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.sensor.gyroscope.xml \
    frameworks/native/data/etc/android.hardware.sensor.light.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.sensor.light.xml \
    frameworks/native/data/etc/android.hardware.sensor.proximity.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.sensor.proximity.xml \
    frameworks/native/data/etc/android.hardware.touchscreen.multitouch.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.touchscreen.multitouch.xml \
    frameworks/native/data/etc/android.hardware.touchscreen.multitouch.distinct.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.touchscreen.multitouch.distinct.xml \
    frameworks/native/data/etc/android.hardware.touchscreen.multitouch.jazzhand.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.touchscreen.multitouch.jazzhand.xml \
    frameworks/native/data/etc/android.hardware.usb.accessory.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.usb.accessory.xml \
    frameworks/native/data/etc/android.hardware.usb.host.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.usb.host.xml \
    frameworks/native/data/etc/android.hardware.wifi.direct.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.wifi.direct.xml \
    frameworks/native/data/etc/android.hardware.wifi.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.wifi.xml \
    frameworks/native/data/etc/handheld_core_hardware.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/handheld_core_hardware.xml \
    frameworks/native/data/etc/tablet_core_hardware.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/tablet_core_hardware.xml \
    frameworks/native/data/etc/android.hardware.sensor.stepcounter.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.sensor.stepcounter.xml \
    frameworks/native/data/etc/android.hardware.sensor.stepdetector.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.sensor.stepdetector.xml \
    frameworks/native/data/etc/android.software.freeform_window_management.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.freeform_window_management.xml \
    $(LOCAL_PATH)/permissions/privapp-permissions-google.xml:system/etc/permissions/privapp-permissions-google.xml \
    $(LOCAL_PATH)/permissions/GoogleExtServices_permissions.xml:system/etc/permissions/GoogleExtServices_permissions.xml

# Product
PRODUCT_CHARACTERISTICS := tablet

# PHS
PRODUCT_PACKAGES += \
    nvphsd.conf

# Power
# Switch to the AIDL power HAL (from arttttt's 19.1 tree: Power/Profiles/BoostPulse/
# GpuFloor/CameraHints), replacing "generic HIDL wrapper + NVIDIA blob
# (power.tegra.so)". The blob cannot be audited and its sysfs writes silently failed
# before the DAC permissions were fixed; the new HAL also does frequency scaling and
# adds performance profiles (power.mocha.rc), a GPU floor and camera hints.
# [2026-11-27 user build] android.hardware.power.stats@1.0-service.mock is REMOVED:
# the AOSP mock module ships no sepolicy (real devices use real power.stats HALs),
# and under a user build (enforcing from boot) init cannot legally start an
# unlabelled vendor HAL service - hwservicemanager's lazy start fails, and
# system_server blocked forever in PowerStatsService waiting for the never-starting
# IPowerStats HAL until the watchdog killed it (boot hang at the animation).
# PowerStatsService handles a missing HAL gracefully (standard path for devices
# without power stats reporting; verified on device 2026-11-27 22:48 boot log:
# "StartPowerStatsService took to complete: 5ms" and boot continued).
# [2026-11-27 boot hang fix] The cleanup above accidentally dropped
# android.hardware.power-service.mocha as well, which removed the only provider of
# android.hardware.power.IPower/default: system_server, surfaceflinger and friends
# then waited for the never-registered HAL forever (init: "Could not find
# 'aidl/android.hardware.power.IPower/default' for ctl.interface_start"), the
# watchdog killed system_server and zygote restarted in a loop - every build hung
# at the boot animation, userdebug (permissive) included, because the HAL binary
# was simply absent. Keep the real power HAL; only the mock is gone.
PRODUCT_PACKAGES += \
    android.hardware.power-service.mocha

# Ramdisk
PRODUCT_PACKAGES += \
    fstab.tn8 \
    init.cal.rc \
    init.comms.rc \
    init.hdcp.rc \
    init.t124.rc \
    init.tegra.rc \
    init.tlk.rc \
    init.tn8.rc \
    init.tn8.usb.rc \
    init.tn8_common.rc \
    init.ussrd.rc \
    power.mocha.rc \
    ueventd.tn8.rc

# Permissions
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.usb.accessory.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.usb.accessory.xml \
    frameworks/native/data/etc/android.hardware.usb.host.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.usb.host.xml \
    frameworks/native/data/etc/android.software.app_widgets.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.app_widgets.xml

# USSR trace setup.
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/initfiles/ussr_setup.sh:/system/bin/ussr_setup.sh

# [2026-11-27 release cleanup] the setup-wizard skip (mocha_provision) was
# removed; see init.tn8.rc for the note.

# Performance profiles (power.mocha.rc) and the userspace thermal guard.
# The guard owns scaling_max_freq: profile ceiling from persist.mocha.perf_profile,
# clamped further when CPU-therm crosses persist.mocha.thermal.threshold. The
# kernel itself only throttles at 84 C, which is too late for a fanless tablet.
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/initfiles/power.mocha.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/power.mocha.rc \
    $(LOCAL_PATH)/initfiles/mocha_thermal.sh:$(TARGET_COPY_OUT_VENDOR)/bin/mocha_thermal.sh \
    $(LOCAL_PATH)/initfiles/mocha_pkgcache_reset.sh:$(TARGET_COPY_OUT_VENDOR)/bin/mocha_pkgcache_reset.sh \
    $(LOCAL_PATH)/initfiles/mocha_netconfig.sh:$(TARGET_COPY_OUT_VENDOR)/bin/mocha_netconfig.sh

# [2026-11-28 WiFi auto-connect fix] the mocha_netconfig boot_completed service
# (defined in init.tn8.rc) writes the China-reachable captive-portal probe URLs
# at every boot; see mocha_netconfig.sh for the root cause (gstatic blocked ->
# every validation fails -> NO_INTERNET_PERMANENT disables all saved networks).

# Sensors
PRODUCT_PACKAGES += \
    android.hardware.sensors@1.0-impl \
    sensors.tegra

PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/sensors/_hals.conf:$(TARGET_COPY_OUT_VENDOR)/etc/sensors/_hals.conf

# Soong namespaces
PRODUCT_SOONG_NAMESPACES += device/xiaomi/mocha

# Thermal
PRODUCT_PACKAGES += \
    android.hardware.thermal@1.0-impl \
    android.hardware.thermal@1.0-service \
    thermalhal.tn8.xml

# TimeKeep: removed in LineageOS 22.2 (component no longer exists upstream)

# USB HAL
PRODUCT_PACKAGES += \
    android.hardware.usb@1.3-service.basic

# Use legacy ADB USB support
PRODUCT_PROPERTY_OVERRIDES += \
    ro.adb.nonblocking_ffs=false

# Vibrator: board-level DRV2604 driven through
# /sys/class/timed_output/vibrator/enable. Android 16 dropped the HIDL
# vibrator 1.0-1.3 services, so the A15 HIDL HAL cannot be packaged; the
# AIDL replacement lives in device/xiaomi/mocha/vibrator.
PRODUCT_PACKAGES += \
    android.hardware.vibrator-service.mocha

# Vendor seccomp policy files for media components:
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/seccomp/mediacodec-seccomp.policy:$(TARGET_COPY_OUT_VENDOR)/etc/seccomp_policy/mediacodec-seccomp.policy \
    $(LOCAL_PATH)/seccomp/mediaextractor-seccomp.policy:$(TARGET_COPY_OUT_VENDOR)/etc/seccomp_policy/mediaextractor-seccomp.policy

# VNDK
PRODUCT_TARGET_VNDK_VERSION := 34
VNDK_SP_LIBRARIES := \
    com.android.vndk.current

# Wifi
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/wifi/dhcpcd.conf:$(TARGET_COPY_OUT_VENDOR)/etc/dhcpcd/dhcpcd.conf

# Wifi (All Shield devices xurrently use broadcom wifi / bluetooth modules)
$(call inherit-product-if-exists, hardware/broadcom/wlan/bcmdhd/config/config-bcm.mk)
$(call inherit-product-if-exists, hardware/broadcom/wlan/bcmdhd/firmware/bcm4354/device-bcm.mk)

PRODUCT_PACKAGES += \
    android.hardware.wifi@1.0-service.legacy \
    hostapd \
    conn_init \
    wificond \
    libwifi-hal-bcm \
    libwpa_client \
    wpa_supplicant \
    wpa_supplicant.conf

# ==== libwifi-hal must ship as a prebuilt in the vendor partition (measured 2026-11-16) ====
# Symptom: /system/vendor/lib/libwifi-hal.so always had the mtime of the last full
#   build; after editing frameworks/opt/net/wifi or hardware/broadcom/wlan, mka only
#   rebuilt the APEX variant (out/.../apex/com.android.hardware.wifi/lib/libwifi-hal.so)
#   and the vendor copy never changed.
#
# Root cause: on A14 libwifi-hal is APEX-only (the cc_library_shared "libwifi-hal" in
#   frameworks/opt/net/wifi/libwifi_hal/Android.bp produces just an APEX variant), so
#   Soong never builds a vendor variant. This device's WiFi HAL is the extracted
#   vendor binary /vendor/bin/hw/android.hardware.wifi@1.0-service.legacy, and ldd
#   shows it loads /system/vendor/lib/libwifi-hal.so - so it always ran the stale
#   leftover binary and source changes had zero effect. Adding
#   PRODUCT_PACKAGES += libwifi-hal does not help either (measured): it only installs
#   the APEX variant into the APEX, never into vendor.
#
# So PRODUCT_COPY_FILES copies the built .so into the vendor partition directly.
# [maintenance] prebuilts/libwifi-hal.so is a snapshot. After touching
#   hardware/broadcom/wlan/bcmdhd/wifi_hal/ (especially libwifi-hal-bcm's
#   sanitize/cflags) or frameworks/opt/net/wifi/libwifi_hal/, run:
#       m libwifi-hal -j16
#       cp out/target/product/mocha/apex/com.android.hardware.wifi/lib/libwifi-hal.so \\
#          device/xiaomi/mocha/prebuilts/libwifi-hal.so
#   otherwise vendor keeps the old binary.
#
# Why this device must change it: libwifi-hal-bcm lacks sanitize.cfi, so the CFI check
#   in wifi_cleanup always fails -> the WiFi HAL aborts -> system_server's
#   WifiHalHidlImpl.registerHalCallback gets a null IWifi and throws NPE
#   (FATAL EXCEPTION IN SYSTEM PROCESS) -> the boot animation replays.
PRODUCT_COPY_FILES += \
    device/xiaomi/mocha/prebuilts/libwifi-hal.so:$(TARGET_COPY_OUT_VENDOR)/lib/libwifi-hal.so

# ==== Static single-frame boot screen (measured 2026-11-16) ====
# On this device hwcomposer.tegra.so reliably crashes once on SurfaceFlinger's first
# presentDisplay after a cold start (gralloc buffer handle UAF; disassembly shows
# ldr r0,[r5,#0x100] loading the base of an already munmap'ed page and dereferencing
# it). The composer dies -> SF restarts -> init's
#    on property:init.svc.surfaceflinger=running -> start bootanim
# starts the boot animation again, twice or three times per boot, which the user sees
# as "the animation loops forever".
#
# The crash is inside the prebuilt blobs (no sources for gralloc/hwcomposer, and
# NvGrDecompressBuffer is not a dynamic symbol reference so LD_SHIM_LIBS cannot
# hijack it), so it cannot be fixed in user space.
# What can be removed is the visible loop: a single-frame animation with "p 1 0 part0"
# in desc.txt (play once and hold) means every restart shows the same still frame
# instead of jumping back to the start.
#
# [maintenance] To restore the original animation, drop this PRODUCT_COPY_FILES entry;
#   to use your own image, replace prebuilts/bootanimation.zip (store compression).
PRODUCT_COPY_FILES += \
    device/xiaomi/mocha/prebuilts/bootanimation.zip:$(TARGET_COPY_OUT_SYSTEM)/media/bootanimation.zip

# webview uses-library
PRODUCT_USES_LIBRARIES += androidx.window.extensions
PRODUCT_OPTIONAL_USES_LIBRARIES += androidx.window.extensions
PRODUCT_PACKAGES += androidx.window.extensions
PRODUCT_BROKEN_VERIFY_USES_LIBRARIES := true

# Speed-compile SystemUI at build time: it is the most frame-time-sensitive
# component (status bar, notifications, keyguard animations) and on this
# software-composited 2 GB board its JIT warm-up shows as visible jank.
PRODUCT_DEXPREOPT_SPEED_APPS += SystemUI

# [2026-11-30 unattended-debug] headless operation: nobody is at the tablet to
# tap "Allow USB debugging", so adbd must not demand authorisation.
#
# ro.adb.secure itself is *not* set here: WITH_ADB_INSECURE (lineage_mocha.mk,
# non-user variants only) makes vendor/lineage/config/common.mk write it, and a
# second assignment from this file lands in build.prop twice - post_process_props
# only tolerates the duplicate while both values are identical.
#
# The rest of the "adb works after a flash without touching the device" story:
#   persist.sys.usb.config=adb,mtp  lineage_mocha.mk
#   persist.service.adb.enable=1    system.prop
#   ro.debuggable=1                 userdebug build variant

# [2026-12-02 cleanup] The 15-minute "bootwatch" fuse (a headless bring-up aid
# that rebooted to TWRP once its heartbeat file went stale) has been removed
# together with its init script: it is a debug-only service whose failure mode
# is a reboot, and nobody needs it now that adb comes up on every boot.

# [2026-12-02 sleep-death fix] The board can sleep-death in LP0 (screen dead, no
# adb, power-button hold required). Hold the device out of deep suspend and keep
# the CPUs clock-gated instead; gate with persist.sys.mocha_nosleep=0. See
# initfiles/mocha_nosleep.sh for details.
PRODUCT_COPY_FILES += \
    device/xiaomi/mocha/initfiles/mocha_nosleep.rc:$(TARGET_COPY_OUT_SYSTEM)/etc/init/mocha_nosleep.rc \
    device/xiaomi/mocha/initfiles/mocha_nosleep.sh:$(TARGET_COPY_OUT_SYSTEM)/bin/mocha_nosleep.sh

# [2026-12-07 display fix] persist.tegra.* properties cannot be set from
# build.prop (property_service skips persist. entries); set them from init
# after /data is mounted so gralloc never enters the FBC decompress path
# that crashes the vendor composer. See initfiles/mocha_display.rc.
PRODUCT_COPY_FILES += \
    device/xiaomi/mocha/initfiles/mocha_display.rc:$(TARGET_COPY_OUT_SYSTEM)/etc/init/mocha_display.rc

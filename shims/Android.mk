LOCAL_PATH:= $(call my-dir)

# libshim_atomic
include $(CLEAR_VARS)
LOCAL_SRC_FILES := atomic.cpp
LOCAL_MODULE := libshim_atomic
LOCAL_MODULE_CLASS := SHARED_LIBRARIES
LOCAL_CFLAGS := -O3 -Wno-unused-variable -Wno-unused-parameter
LOCAL_C_INCLUDES += system/core/libcutils/include

include $(BUILD_SHARED_LIBRARY)

# libs
include $(CLEAR_VARS)
LOCAL_SRC_FILES := stdio_vsnprintf.cpp
LOCAL_C_INCLUDES := \
    bionic/libc \
    bionic/libc/stdio \
    bionic/libc/async_safe/include

LOCAL_SHARED_LIBRARIES := liblog
LOCAL_MODULE := libs
LOCAL_MODULE_TAGS := optional
LOCAL_LDFLAGS_arm += -Wl,--version-script,$(LOCAL_PATH)/stdio_vsnprintf.arm.map

include $(BUILD_SHARED_LIBRARY)

# libshim_zw
include $(CLEAR_VARS)
LOCAL_SRC_FILES := zygote_whitelist.cpp
LOCAL_C_INCLUDES := frameworks/base/core/jni \
                    system/core/base/include
ifneq ($(ZYGOTE_WHITELIST_PATH_EXTRA),)
    LOCAL_CFLAGS += -DPATH_WHITELIST_EXTRA=$(ZYGOTE_WHITELIST_PATH_EXTRA)
endif
LOCAL_SHARED_LIBRARIES := liblog libbase
LOCAL_MODULE := libshim_zw
LOCAL_MODULE_TAGS := optional

include $(BUILD_SHARED_LIBRARY)

# libnvomxadaptor_shim
# Fix: libnvomxadaptor.so (NVIDIA's hardware OMX decode adaptor, an Android 5 era
# blob) references the old ABI symbol
# _ZN7android13GraphicBufferC1EP19ANativeWindowBufferb (the
# GraphicBuffer(ANativeWindowBuffer*, bool) constructor), which libui dropped in
# Android 10+, so libnvomxadaptor.so fails to load and hardware video decoding is
# unavailable (log: cannot locate symbol "...").
# This shim reimplements the old symbol on top of the surviving 8-argument
# constructor, plus the old BufferQueue::createBufferQueue signature and
# MediaBuffer::refcount that libnvomxadaptor also references, for LD_SHIM_LIBS to
# preload. Same as Dargons10/Device-Xiaomi-Mocha-Nexus9EGL-S
# shims/libnvomxadaptor_shim.cpp.
include $(CLEAR_VARS)
LOCAL_SRC_FILES := libnvomxadaptor_shim.cpp
LOCAL_SHARED_LIBRARIES := libui libgui libstagefright_foundation
LOCAL_C_INCLUDES := frameworks/native/include frameworks/av/include frameworks/av/media/ndk/include
LOCAL_CFLAGS := -Wno-unused-private-field
LOCAL_MODULE := libnvomxadaptor_shim
LOCAL_MODULE_TAGS := optional

include $(BUILD_SHARED_LIBRARY)

# libsensors_fastsys_shim
# Fix (boot time): the sensor HAL blob (libsensors.lsm6db0.so, NVIDIA vendor) runs
# system("rm -rf /sys/bus/iio/devices/...") during init to clean up iio nodes. On
# Android 14 system() is posix_spawn("/system/bin/sh","-c",...) plus waitpid, which
# costs 1.5-2 s here (Tegra K1 + 2 GB), and it deletes sysfs nodes, so it always
# fails. sensorservice therefore took 5.68 s to be ready and DeviceStateManagerService
# waited 6 s for it (the largest single cost in startOtherServices).
# This shim short-circuits that one known-useless call and forwards everything else
# to libc. See the header of libsensors_fastsys_shim.cpp.
include $(CLEAR_VARS)
LOCAL_SRC_FILES := libsensors_fastsys_shim.cpp
LOCAL_SHARED_LIBRARIES := liblog libdl
LOCAL_MODULE := libsensors_fastsys_shim
LOCAL_MODULE_TAGS := optional

include $(BUILD_SHARED_LIBRARY)

# [mocha 2026-12-15] The float-conversion helpers the 2014 vendor blobs
# reference (see aeabi_shim.cpp). Loaded into the codec service with
# RTLD_GLOBAL by NVOMXPlugin's constructor so libcuda.so's relocations can
# resolve them.
include $(CLEAR_VARS)
LOCAL_MODULE := libaeabi_shim
LOCAL_SRC_FILES := aeabi_shim.cpp
LOCAL_VENDOR_MODULE := true
LOCAL_MULTILIB := 32
include $(BUILD_SHARED_LIBRARY)

# libmocha_camera_shim.so - CameraMetadata / Fence / SensorManager ABI forwarding
include $(CLEAR_VARS)
LOCAL_SRC_FILES := mocha_camera_shim.cpp
# libcamera_client provides the const CameraMetadata members, libui provides
# Fence::wait(int) and libsensor provides the parameterised SensorManager
# constructor and createEventQueue.
# Note: libcameraservice_mocha must NOT be listed in LOCAL_SHARED_LIBRARIES. ld
# would write its SONAME (libcameraservice.so) into this library's NEEDED section,
# and that name has no file, so the shim would fail to load itself. The shim
# dlopens it explicitly from its constructor instead.
LOCAL_SHARED_LIBRARIES := \
    liblog \
    libutils \
    libui \
    libcamera_client \
    libsensor \
    libdl
LOCAL_C_INCLUDES := \
    frameworks/native/libs/sensor/include \
    system/core/libutils/include \
    system/core/libcutils/include
LOCAL_CFLAGS := -Wno-unused-parameter
LOCAL_MODULE := libmocha_camera_shim
LOCAL_MODULE_TAGS := optional
LOCAL_32_BIT_ONLY := true
LOCAL_PROPRIETARY_MODULE := false
# A real dependency on libc++ is required (mocha_camera_shim_keepalive references
# std::ios_base::Init), otherwise --as-needed drops libc++ from DT_NEEDED and the
# blob's std:: symbols are unresolved again.
#
# -z global sets DF_1_GLOBAL in DT_FLAGS_1: bionic only lets a library into the
# process's global group (symbols visible to other libraries) when it carries that
# flag, which is what the camera blob's own dlopen of this shim relies on.
LOCAL_LDFLAGS := -Wl,--no-as-needed -Wl,-z,global
include $(BUILD_SHARED_LIBRARY)

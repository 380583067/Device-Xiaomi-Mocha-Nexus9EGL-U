#
# Copyright (C) 2009 The Android Open Source Project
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

LOCAL_PATH := $(call my-dir)
include $(CLEAR_VARS)

LOCAL_SRC_FILES := \
    NVOMXPlugin.cpp

LOCAL_CFLAGS := $(PV_CFLAGS_MINUS_VISIBILITY)

# [mocha 2026-12-15] Built from source, and built for A16.
#
# This module was here but was not the one being shipped: the vendor blob list
# installs the 2014 prebuilt to the same path, and the prebuilt won. That
# prebuilt was compiled against the plugin interface as it stood at the time,
# while Android 16's OMXStore binds to it through the VNDK - which is why the
# plugin loads, reports success, and registers no components.
#
# The two include paths that used to be named here no longer exist. The OMX and
# media-plugin headers moved under frameworks/native/headers/media_plugin, and
# the plugin interface itself is now part of the VNDK snapshot, whose arm
# variant is what the linker will bind against at runtime.
LOCAL_C_INCLUDES:= \
        frameworks/native/headers/media_plugin \
        frameworks/native/headers/media_plugin/media/openmax \
        prebuilts/vndk/v34/arm/include/frameworks/native/headers/media_plugin \
        prebuilts/vndk/v34/arm/include/frameworks/native/headers/media_plugin/media/openmax \
        system/core/libutils/include \
        system/logging/liblog/include

LOCAL_SHARED_LIBRARIES := \
        liblog \
        libbinder \
        libutils \
        libcutils \
        libdl \
        libui

LOCAL_MODULE := libstagefrighthw
# Vendor, not system: this is loaded by the media codec service from
# /vendor/lib, which is where the blob list was putting it.
LOCAL_VENDOR_MODULE := true
LOCAL_MULTILIB := 32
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

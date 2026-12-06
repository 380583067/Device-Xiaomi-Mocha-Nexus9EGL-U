#
# Copyright (C) 2014 Cirrus Logic, Inc.
# Copyright (C) 2012 Wolfson Microelectronics plc
# Copyright (C) 2011 The Android Open Source Project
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

LOCAL_PATH := $(call my-dir)

include $(CLEAR_VARS)

LOCAL_MODULE := libaudiohalcm
# [mocha 2026-12-01] Install into /vendor/lib, not /system/lib. This is a
# dependency of the vendor audio HAL (audio.primary.tegra.so), and on Android
# 15 the vendor linker namespace ("default") cannot see system libraries that
# are not in the VNDK allowlist. With it in /system/lib the HAL dlopen failed
# with "library libaudiohalcm.so not found ... in namespace (default)", the
# primary output never opened and there was no sound at all.
LOCAL_MODULE_PATH := $(TARGET_OUT_VENDOR_SHARED_LIBRARIES)
LOCAL_MODULE_TAGS := optional
LOCAL_VENDOR_MODULE := true
LOCAL_CFLAGS += -Werror -Wno-error=unused-parameter -Wno-unused-parameter

LOCAL_C_INCLUDES += \
	hardware/libhardware/include \
	frameworks/av/include \
	system/media/audio/include \
	external/tinycompress/include \
	device/xiaomi/mocha/include \
	device/xiaomi/mocha/tinyalsa/include \
	external/expat/lib \
	$(call include-path-for, audio-utils)

LOCAL_SRC_FILES := \
	audio_config.c

LOCAL_SHARED_LIBRARIES := \
	libcutils \
	libutils \
	libdl	\
	liblog	\
	libexpat	\
	libtinyalsa_mocha	\

include $(BUILD_SHARED_LIBRARY)


#
# Copyright (C) 2026 The LineageOS Project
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

# Packages the inherited product lists ship but this board cannot use.
# Make cannot take a package back out of an inherited PRODUCT_PACKAGES, so this
# module - which installs nothing - overrides them instead.
#
# TeleService: there is no modem on this tablet (ro.radio.noril=yes, no SIM
# slot, no voice/data). generic_no_telephony.mk still pulls TeleService in
# through handheld_system.mk, and the resulting com.android.phone process runs
# as user "radio" for the whole uptime (~80MB RSS and a permanent background
# service) while every telephony caller already takes its no-telephony path.
# Telecom (android.server.telecom) is a separate package, runs inside
# system_server and is kept: in-app calls and the audio route still use it.
#
# SecureElement (com.android.se): the OMAPI service holds a permanent process
# (~22-37MB RSS) for a secure element this tablet does not have - pm list
# features shows no android.hardware.nfc and there is no eSE on the T124 board.
# [2026-12-01 memory tuning] removed so the RAM goes to actual apps instead.
#
# AudioFX (org.lineageos.audiofx): the DSP effects client holds a permanent
# process (~64MB RSS, one of the largest non-framework residents) for headset
# equalisation this tablet never exposes. The effect libraries themselves live
# in vendor soundfx .so files and keep working; only the app UI goes away.
# pm disable-user does not hold - AudioService re-binds it on the next audio
# session, so it must leave the image. [2026-12-01 memory tuning]
#
# [2026-12-02 memory tuning] Three more residents that this tablet never uses:
#
# Seedvault (com.stevesoltys.seedvault): the LineageOS backup client. It keeps a
# ~66 MB process alive for scheduled backups that need somewhere to write on a
# device whose whole userdata is 7.6 GB. Measured as the 12th largest resident
# in `dumpsys meminfo`; dropping it also removes its boot receiver and job.
#
# PrintSpooler (com.android.printspooler): no printer service is reachable and
# the device has no USB host printing path that works with this kernel's gadget
# stack; the spooler is ~30 MB when it starts on the first print intent.
#
# DynamicSystemInstallationService (com.android.dynsystem): DSU installs an
# image into an unused dynamic partition, and this board has no dynamic
# partitions at all (GPT with fixed APP/UDA/CAC). ~20 MB when resident.
include $(CLEAR_VARS)
LOCAL_MODULE := RemovePackages
LOCAL_MODULE_CLASS := APPS
LOCAL_MODULE_TAGS := optional
LOCAL_OVERRIDES_PACKAGES := \
    TeleService \
    SecureElement \
    AudioFX \
    Seedvault \
    PrintSpooler \
    DynamicSystemInstallationService
LOCAL_UNINSTALLABLE_MODULE := true
LOCAL_CERTIFICATE := PRESIGNED
LOCAL_SRC_FILES := /dev/null
include $(BUILD_PREBUILT)

#
# Copyright (C) 2016 The CyanogenMod Project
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

# device/xiaomi/mocha/releasetools/releasetools.py
# Copyright 2024 - Xiaomi Mocha

import common
import re

def FullOTA_InstallEnd(info):
    info.script.AppendExtra('''
# [mocha 2026-12-06] This block used to append four package_extract_file
# entries for install/firmware-update/{tos.img,misc.img,blob,twrp.img}. Those
# files are never present in the OTA (input_zip has no install/firmware-update/),
# so update-binary aborts and the zip cannot be flashed at all. These firmware
# partitions do not need reflashing on every update, and writing TWRP into SOS
# from an OTA is wrong anyway, so the whole block is removed.
''')

def IncrementalOTA_InstallEnd(info):
    info.script.AppendExtra('''
# [mocha 2026-12-06] This block used to append four package_extract_file
# entries for install/firmware-update/{tos.img,misc.img,blob,twrp.img}. Those
# files are never present in the OTA (input_zip has no install/firmware-update/),
# so update-binary aborts and the zip cannot be flashed at all. These firmware
# partitions do not need reflashing on every update, and writing TWRP into SOS
# from an OTA is wrong anyway, so the whole block is removed.
''')

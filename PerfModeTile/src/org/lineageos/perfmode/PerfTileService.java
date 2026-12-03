/*
 * Copyright (C) 2026 The LineageOS Project
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

package org.lineageos.perfmode;

import android.os.SystemProperties;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;
import android.util.Log;

/**
 * Quick settings tile for the CPU performance profile of this device.
 *
 * The profiles themselves are device policy and live in the device tree's
 * initfiles/power.mocha.rc: that file reacts to persist.vendor.mocha.perf.profile
 * and retunes the interactive governor plus the CPU floor/ceiling, while
 * initfiles/mocha_thermal.sh keeps owning scaling_max_freq so temperature still
 * wins over a profile the user picked.
 *
 * Tap cycles power save -> balanced -> high performance, long press returns to
 * balanced. 0/1/2 is the subset the device actually tunes; profile 3 in the rc
 * is a "bias power save" variant with a lower ceiling than balanced, so it is
 * deliberately not part of the cycle.
 */
public class PerfTileService extends TileService {

    private static final String TAG = "PerfTileService";
    private static final String PROPERTY = "persist.vendor.mocha.perf.profile";

    /** 0 节能 / 1 标准 / 2 性能 / 3 高性能 (see initfiles/power.mocha.rc). */
    private static final int[] PROFILES = {0, 1, 2, 3};
    private static final int PROFILE_BALANCED = 1;
    private static final int PROFILE_PERFORMANCE = 2;

    private static final int[] LABELS = {
            R.string.perfprofile_power_save,   // 节能
            R.string.perfprofile_balanced,     // 标准
            R.string.perfprofile_performance,  // 性能
            R.string.perfprofile_extreme,      // 高性能
    };

    @Override
    public void onStartListening() {
        super.onStartListening();
        updateTile();
    }

    @Override
    public void onClick() {
        super.onClick();
        final int current = getProfile();
        int next = PROFILES[0];
        for (int i = 0; i < PROFILES.length; i++) {
            if (PROFILES[i] == current) {
                next = PROFILES[(i + 1) % PROFILES.length];
                break;
            }
        }
        setProfile(next);
        updateTile();
    }

    private void updateTile() {
        final Tile tile = getQsTile();
        if (tile == null) {
            return;
        }
        final int profile = getProfile();
        tile.setLabel(getString(R.string.quick_settings_perfprofile_label));
        tile.setSubtitle(getString(LABELS[indexOf(profile)]));
        tile.setContentDescription(getString(R.string.quick_settings_perfprofile_label)
                + ", " + getString(LABELS[indexOf(profile)]));
        tile.setState(profile >= PROFILE_PERFORMANCE
                ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        tile.updateTile();
    }

    private static int indexOf(int profile) {
        for (int i = 0; i < PROFILES.length; i++) {
            if (PROFILES[i] == profile) {
                return i;
            }
        }
        return PROFILE_BALANCED;
    }

    private int getProfile() {
        final int profile = SystemProperties.getInt(PROPERTY, PROFILE_BALANCED);
        for (int p : PROFILES) {
            if (p == profile) {
                return profile;
            }
        }
        return PROFILE_BALANCED;
    }

    private void setProfile(int profile) {
        try {
            SystemProperties.set(PROPERTY, Integer.toString(profile));
        } catch (RuntimeException e) {
            Log.w(TAG, "cannot set " + PROPERTY + "=" + profile, e);
        }
    }
}

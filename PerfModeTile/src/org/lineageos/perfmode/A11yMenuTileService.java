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

import android.content.Context;
import android.provider.Settings;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;
import android.util.Log;

/**
 * Quick settings tile: on/off switch for the accessibility menu, i.e. the
 * floating ball that can be dragged around the screen.
 *
 * The ball is plain AOSP: SystemUI draws it whenever
 * Settings.Secure.ACCESSIBILITY_BUTTON_MODE is FLOATING_MENU *and*
 * Settings.Secure.ACCESSIBILITY_BUTTON_TARGETS names at least one target
 * (AccessibilityFloatingMenuController#shouldShowFloatingMenu). Settings exposes
 * the same switch under Accessibility -> Interaction controls -> Accessibility
 * menu, which is a long way down for something people toggle while using the
 * device, so this tile is the shortcut: tapping it writes the same two settings
 * that page writes.
 */
public class A11yMenuTileService extends TileService {

    private static final String TAG = "A11yMenuTile";
    /** Our own floating navigation ball (back / recents / menu + 3 custom keys). */

    @Override
    public void onStartListening() {
        super.onStartListening();
        updateTile();
    }

    @Override
    public void onClick() {
        super.onClick();
        setEnabled(!isEnabled());
        updateTile();
    }

    private void updateTile() {
        final Tile tile = getQsTile();
        if (tile == null) {
            return;
        }
        final boolean enabled = isEnabled();
        tile.setLabel(getString(R.string.quick_settings_a11ymenu_label));
        tile.setSubtitle(getString(enabled ? R.string.state_on : R.string.state_off));
        tile.setState(enabled ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        tile.updateTile();
    }

    private boolean isEnabled() {
        // The service is a plain foreground service, so "running" is the state.
        android.app.ActivityManager am = getSystemService(android.app.ActivityManager.class);
        for (android.app.ActivityManager.RunningServiceInfo info :
                am.getRunningServices(Integer.MAX_VALUE)) {
            if (FloatingBallService.class.getName().equals(info.service.getClassName())) {
                return true;
            }
        }
        return false;
    }

    private void setEnabled(boolean enable) {
        try {
            android.content.Intent intent =
                    new android.content.Intent(this, FloatingBallService.class);
            if (enable) {
                startForegroundService(intent);
            } else {
                stopService(intent);
            }
        } catch (RuntimeException e) {
            Log.w(TAG, "cannot toggle the floating ball", e);
        }
    }
}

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

import android.app.AlertDialog;
import android.app.ListActivity;
import android.os.Bundle;
import android.provider.Settings;
import android.view.KeyEvent;
import android.view.View;
import android.widget.ArrayAdapter;
import android.widget.ListView;
import android.widget.Toast;

/**
 * Picks what the three custom slots of the floating ball send.
 *
 * The list is deliberately a fixed set of key codes rather than a free text
 * field: every entry here is something a tablet without a reachable nav bar can
 * actually use, and it keeps the stored value a plain integer in Settings.Secure
 * so the ball needs no UI of its own.
 */
public class BallSettingsActivity extends ListActivity {

    private static final int[] KEYS = {
            KeyEvent.KEYCODE_VOLUME_UP,
            KeyEvent.KEYCODE_VOLUME_DOWN,
            KeyEvent.KEYCODE_POWER,
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            KeyEvent.KEYCODE_MEDIA_NEXT,
            KeyEvent.KEYCODE_MEDIA_PREVIOUS,
            KeyEvent.KEYCODE_HOME,
            KeyEvent.KEYCODE_BACK,
            KeyEvent.KEYCODE_APP_SWITCH,
            KeyEvent.KEYCODE_MENU,
            KeyEvent.KEYCODE_NOTIFICATION,
            KeyEvent.KEYCODE_CAMERA,
            KeyEvent.KEYCODE_HEADSETHOOK,
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setTitle(R.string.ball_settings_title);
        String[] labels = new String[FloatingBallService.CUSTOM_KEYS.length];
        for (int i = 0; i < labels.length; i++) {
            labels[i] = getString(R.string.ball_slot, i + 1,
                    FloatingBallService.keyLabel(currentKey(i)));
        }
        setListAdapter(new ArrayAdapter<>(this, android.R.layout.simple_list_item_1, labels));
    }

    private int currentKey(int slot) {
        return Settings.Secure.getInt(getContentResolver(),
                FloatingBallService.CUSTOM_KEYS[slot], FloatingBallService.CUSTOM_DEFAULTS[slot]);
    }

    @Override
    protected void onListItemClick(ListView list, View view, int position, long id) {
        final int slot = position;
        String[] names = new String[KEYS.length];
        for (int i = 0; i < KEYS.length; i++) {
            names[i] = FloatingBallService.keyLabel(KEYS[i]);
        }
        new AlertDialog.Builder(this)
                .setTitle(getString(R.string.ball_slot, slot + 1, ""))
                .setItems(names, (dialog, which) -> {
                    Settings.Secure.putInt(getContentResolver(),
                            FloatingBallService.CUSTOM_KEYS[slot], KEYS[which]);
                    Toast.makeText(this,
                            getString(R.string.ball_slot, slot + 1,
                                    FloatingBallService.keyLabel(KEYS[which])),
                            Toast.LENGTH_SHORT).show();
                    recreate();
                })
                .show();
    }
}

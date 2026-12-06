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

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.Intent;
import android.os.IBinder;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.drawable.GradientDrawable;
import android.hardware.input.InputManager;
import android.hardware.input.InputManagerGlobal;
import android.os.SystemClock;
import android.provider.Settings;
import android.util.Log;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.WindowManager;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * Floating navigation ball for mocha.
 *
 * AOSP's accessibility menu already floats a button around, but it is a menu of
 * accessibility actions, not a navigation pad, and it cannot be bound to the
 * keys people actually reach for on a 8" tablet without a reachable nav bar.
 * The window type is TYPE_APPLICATION_OVERLAY: this app is not an accessibility
 * service, so TYPE_ACCESSIBILITY_OVERLAY would be refused. SYSTEM_ALERT_WINDOW is
 * granted to it as a platform-signed system_ext app.
 *
 * This service draws its own ball with the three missing navigation keys
 * (back / recents / menu) plus three slots the user can map to any key in
 * {@link BallSettingsActivity}.
 *
 * Back and recents go through performGlobalAction(), which is the supported way
 * for an accessibility service to drive the system; the menu key and the custom
 * slots are key events, injected through InputManager (this app is platform
 * signed and holds INJECT_EVENTS).
 */
public class FloatingBallService extends Service {

    private static final String TAG = "MochaBall";
    private static final String CHANNEL_ID = "mocha_ball";
    private static final int NOTIFICATION_ID = 0x4d42;
    private static final int PANEL_WIDTH_DP = 190;
    private static final int ROW_HEIGHT_DP = 44;
    /** back, recents, menu, custom x3, settings. */
    private static final int PANEL_ROWS = 7;

    /** Stored in Settings.Secure, one keycode per slot. */
    static final String[] CUSTOM_KEYS = {"mocha_ball_key1", "mocha_ball_key2", "mocha_ball_key3"};
    static final int[] CUSTOM_DEFAULTS = {
            KeyEvent.KEYCODE_VOLUME_UP,
            KeyEvent.KEYCODE_VOLUME_DOWN,
            KeyEvent.KEYCODE_POWER,
    };

    private WindowManager mWindowManager;
    private WindowManager.LayoutParams mBallParams;
    private WindowManager.LayoutParams mPanelParams;
    private TextView mBall;
    private LinearLayout mPanel;
    private boolean mExpanded;

    /** Read by the tile so it does not have to enumerate every running service. */
    private static volatile boolean sRunning;

    @Override
    public void onCreate() {
        super.onCreate();
        sRunning = true;
        startForeground(NOTIFICATION_ID, buildNotification());
        mWindowManager = getSystemService(WindowManager.class);
        addBall();
        addPanel();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        sRunning = false;
        removeViews();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private Notification buildNotification() {
        NotificationManager nm = getSystemService(NotificationManager.class);
        NotificationChannel channel = new NotificationChannel(CHANNEL_ID,
                getString(R.string.ball_service_label), NotificationManager.IMPORTANCE_MIN);
        channel.setShowBadge(false);
        nm.createNotificationChannel(channel);
        return new Notification.Builder(this, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_qs_a11ymenu)
                .setContentTitle(getString(R.string.ball_service_label))
                .setOngoing(true)
                .build();
    }

    // ---------------------------------------------------------------- views

    static boolean isRunning() {
        return sRunning;
    }

    private int dp(int value) {
        return (int) TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value,
                getResources().getDisplayMetrics());
    }

    private void addBall() {
        mBall = new TextView(this);
        mBall.setText("\u2261");
        mBall.setTextColor(Color.WHITE);
        mBall.setTextSize(TypedValue.COMPLEX_UNIT_SP, 22);
        mBall.setGravity(Gravity.CENTER);
        GradientDrawable ball = new GradientDrawable();
        ball.setShape(GradientDrawable.OVAL);
        ball.setColor(0xE6202124);
        ball.setStroke(dp(1), 0x66FFFFFF);
        mBall.setBackground(ball);
        mBall.setAlpha(0.85f);

        mBallParams = new WindowManager.LayoutParams(
                dp(52), dp(52),
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                        | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT);
        mBallParams.gravity = Gravity.TOP | Gravity.START;
        mBallParams.x = dp(12);
        mBallParams.y = dp(400);

        mBall.setOnTouchListener(new View.OnTouchListener() {
            private int startX, startY;
            private float downX, downY;
            private boolean dragged;

            @Override
            public boolean onTouch(View v, MotionEvent event) {
                switch (event.getActionMasked()) {
                    case MotionEvent.ACTION_DOWN:
                        startX = mBallParams.x;
                        startY = mBallParams.y;
                        downX = event.getRawX();
                        downY = event.getRawY();
                        dragged = false;
                        return true;
                    case MotionEvent.ACTION_MOVE: {
                        int dx = (int) (event.getRawX() - downX);
                        int dy = (int) (event.getRawY() - downY);
                        if (Math.abs(dx) > dp(6) || Math.abs(dy) > dp(6)) {
                            dragged = true;
                        }
                        mBallParams.x = startX + dx;
                        mBallParams.y = startY + dy;
                        mWindowManager.updateViewLayout(mBall, mBallParams);
                        return true;
                    }
                    case MotionEvent.ACTION_UP:
                        if (!dragged) {
                            togglePanel();
                        }
                        return true;
                }
                return false;
            }
        });

        try {
            mWindowManager.addView(mBall, mBallParams);
        } catch (RuntimeException e) {
            Log.e(TAG, "cannot add the ball window", e);
        }
    }

    private void addPanel() {
        mPanel = new LinearLayout(this);
        mPanel.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable bg = new GradientDrawable();
        bg.setCornerRadius(dp(14));
        bg.setColor(0xF2202124);
        bg.setStroke(dp(1), 0x55FFFFFF);
        mPanel.setBackground(bg);
        mPanel.setPadding(dp(6), dp(6), dp(6), dp(6));
        mPanel.setVisibility(View.GONE);

        addButton(getString(R.string.ball_back), new Runnable() {
            @Override
            public void run() {
                injectKey(KeyEvent.KEYCODE_BACK);
            }
        });
        addButton(getString(R.string.ball_recents), new Runnable() {
            @Override
            public void run() {
                injectKey(KeyEvent.KEYCODE_APP_SWITCH);
            }
        });
        addButton(getString(R.string.ball_menu), new Runnable() {
            @Override
            public void run() {
                injectKey(KeyEvent.KEYCODE_MENU);
            }
        });
        for (int i = 0; i < CUSTOM_KEYS.length; i++) {
            final int slot = i;
            addButton(getString(R.string.ball_custom, i + 1,
                            keyLabel(customKey(i))),
                    new Runnable() {
                        @Override
                        public void run() {
                            injectKey(customKey(slot));
                        }
                    });
        }
        addButton(getString(R.string.ball_settings), new Runnable() {
            @Override
            public void run() {
                Intent intent = new Intent(FloatingBallService.this, BallSettingsActivity.class);
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                startActivity(intent);
                collapsePanel();
            }
        });

        // Fixed size on purpose: a WRAP_CONTENT overlay window gets its surface
        // allocated at full display size first (1536x2048 = 12.6 MB of graphics
        // memory) before the first layout pass, which on a 2 GB board is enough
        // to push the system into low memory. 7 rows of 44 dp plus the padding.
        mPanelParams = new WindowManager.LayoutParams(
                dp(PANEL_WIDTH_DP),
                dp(ROW_HEIGHT_DP * PANEL_ROWS + 12),
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                        | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT);
        mPanelParams.gravity = Gravity.TOP | Gravity.START;
        mPanelParams.x = dp(72);
        mPanelParams.y = dp(360);

        try {
            mWindowManager.addView(mPanel, mPanelParams);
        } catch (RuntimeException e) {
            Log.e(TAG, "cannot add the panel window", e);
        }
    }

    private void addButton(String label, final Runnable action) {
        TextView button = new TextView(this);
        button.setText(label);
        button.setTextColor(Color.WHITE);
        button.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        button.setGravity(Gravity.CENTER_VERTICAL);
        button.setPadding(dp(14), 0, dp(14), 0);
        button.setHeight(dp(ROW_HEIGHT_DP));
        button.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                action.run();
                collapsePanel();
            }
        });
        mPanel.addView(button);
    }

    private void togglePanel() {
        if (mPanel == null) {
            return;
        }
        mExpanded = !mExpanded;
        mPanel.setVisibility(mExpanded ? View.VISIBLE : View.GONE);
        if (mExpanded) {
            mPanelParams.x = Math.max(dp(4), mBallParams.x + dp(60));
            mPanelParams.y = Math.max(dp(4), mBallParams.y - dp(120));
            mWindowManager.updateViewLayout(mPanel, mPanelParams);
        }
    }

    private void collapsePanel() {
        mExpanded = false;
        if (mPanel != null) {
            mPanel.setVisibility(View.GONE);
        }
    }

    private void removeViews() {
        if (mWindowManager == null) {
            return;
        }
        try {
            if (mBall != null) mWindowManager.removeView(mBall);
        } catch (RuntimeException ignored) {
        }
        try {
            if (mPanel != null) mWindowManager.removeView(mPanel);
        } catch (RuntimeException ignored) {
        }
        mBall = null;
        mPanel = null;
    }

    // --------------------------------------------------------------- actions

    /**
     * Sends one key. Volume, media and power go through the framework APIs that
     * exist for them - injecting those as raw key events is either refused
     * (power) or needs a source the input stack will accept. Everything else
     * (back, recents, menu, ...) is injected with SOURCE_KEYBOARD, which is what
     * InputManagerService expects from a holder of INJECT_EVENTS.
     */
    private void injectKey(int keyCode) {
        try {
            switch (keyCode) {
                case KeyEvent.KEYCODE_VOLUME_UP:
                case KeyEvent.KEYCODE_VOLUME_DOWN: {
                    android.media.AudioManager am = getSystemService(android.media.AudioManager.class);
                    am.adjustStreamVolume(android.media.AudioManager.STREAM_MUSIC,
                            keyCode == KeyEvent.KEYCODE_VOLUME_UP
                                    ? android.media.AudioManager.ADJUST_RAISE
                                    : android.media.AudioManager.ADJUST_LOWER,
                            android.media.AudioManager.FLAG_SHOW_UI);
                    return;
                }
                case KeyEvent.KEYCODE_POWER: {
                    android.os.PowerManager pm = getSystemService(android.os.PowerManager.class);
                    if (pm.isInteractive()) {
                        pm.goToSleep(SystemClock.uptimeMillis());
                    } else {
                        pm.wakeUp(SystemClock.uptimeMillis());
                    }
                    return;
                }
                case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE:
                case KeyEvent.KEYCODE_MEDIA_NEXT:
                case KeyEvent.KEYCODE_MEDIA_PREVIOUS: {
                    android.media.AudioManager am = getSystemService(android.media.AudioManager.class);
                    am.dispatchMediaKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, keyCode));
                    am.dispatchMediaKeyEvent(new KeyEvent(KeyEvent.ACTION_UP, keyCode));
                    return;
                }
                default:
                    break;
            }

            // Android 16 removed the hidden InputManager.getInstance(); use InputManagerGlobal
            InputManagerGlobal im = InputManagerGlobal.getInstance();
            if (im == null) {
                Log.w(TAG, "no InputManager");
                return;
            }
            long now = SystemClock.uptimeMillis();
            KeyEvent down = new KeyEvent(now, now, KeyEvent.ACTION_DOWN, keyCode, 0);
            down.setSource(android.view.InputDevice.SOURCE_KEYBOARD);
            KeyEvent up = new KeyEvent(now, now, KeyEvent.ACTION_UP, keyCode, 0);
            up.setSource(android.view.InputDevice.SOURCE_KEYBOARD);
            boolean ok = im.injectInputEvent(down, InputManager.INJECT_INPUT_EVENT_MODE_ASYNC);
            ok &= im.injectInputEvent(up, InputManager.INJECT_INPUT_EVENT_MODE_ASYNC);
            if (!ok) {
                Log.w(TAG, "inject " + KeyEvent.keyCodeToString(keyCode) + " failed");
            }
        } catch (RuntimeException e) {
            Log.w(TAG, "cannot send keycode " + keyCode, e);
        }
    }

    private int customKey(int slot) {
        return Settings.Secure.getInt(getContentResolver(), CUSTOM_KEYS[slot],
                CUSTOM_DEFAULTS[slot]);
    }

    static String keyLabel(int keyCode) {
        switch (keyCode) {
            case KeyEvent.KEYCODE_VOLUME_UP: return "音量+";
            case KeyEvent.KEYCODE_VOLUME_DOWN: return "音量-";
            case KeyEvent.KEYCODE_POWER: return "睡眠/唤醒";
            case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE: return "播放/暂停";
            case KeyEvent.KEYCODE_MEDIA_NEXT: return "下一曲";
            case KeyEvent.KEYCODE_MEDIA_PREVIOUS: return "上一曲";
            case KeyEvent.KEYCODE_HOME: return "主页";
            case KeyEvent.KEYCODE_BACK: return "返回";
            case KeyEvent.KEYCODE_APP_SWITCH: return "多任务";
            case KeyEvent.KEYCODE_MENU: return "菜单";
            case KeyEvent.KEYCODE_NOTIFICATION: return "通知栏";
            case KeyEvent.KEYCODE_CAMERA: return "相机";
            case KeyEvent.KEYCODE_HEADSETHOOK: return "耳机键";
            default: return KeyEvent.keyCodeToString(keyCode);
        }
    }
}

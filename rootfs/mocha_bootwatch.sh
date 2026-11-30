#!/system/bin/sh
# [2026-11-30] Unattended bring-up watchdog.
#
# Phase 1 (after 15 min): if the system never finished booting, fall back to TWRP
# so the next build can be flashed remotely.
#
# Phase 2 (only when the boot did complete): keep the session alive, but require a
# heartbeat file that the host refreshes over adb every minute. When adb dies (the
# Tegra gadget wedges and the host sees "offline"), the file goes stale and the
# device returns to TWRP by itself instead of hanging unreachable until someone
# presses the power button.
HB=/data/local/tmp/mocha_alive

sleep 900
logcat -d > /cache/logcat_at_fuse.txt 2>&1
dmesg > /cache/dmesg_at_fuse.txt 2>&1
getprop > /cache/getprop_at_fuse.txt 2>&1
dumpsys SurfaceFlinger > /cache/sf_dump_at_fuse.txt 2>&1
ps -A > /cache/ps_at_fuse.txt 2>&1
sync

if [ "$(getprop sys.boot_completed)" != "1" ]; then
    echo "boot not completed, rebooting to recovery" > /cache/fuse_result.txt
    sync
    setprop sys.powerctl reboot,recovery
    exit 0
fi

echo "boot completed, entering heartbeat mode" > /cache/fuse_result.txt
sync

while true; do
    sleep 120
    now=$(date +%s)
    last=$(stat -c %Y "$HB" 2>/dev/null)
    [ -z "$last" ] && last=0
    if [ $((now - last)) -lt 300 ]; then
        continue
    fi
    logcat -d > /cache/logcat_heartbeat.txt 2>&1
    dmesg > /cache/dmesg_heartbeat.txt 2>&1
    echo "heartbeat lost at $now, rebooting to recovery" > /cache/fuse_result.txt
    sync
    setprop sys.powerctl reboot,recovery
    exit 0
done

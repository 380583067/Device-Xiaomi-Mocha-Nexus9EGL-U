#!/system/bin/sh
# [2026-11-30] 15-minute fuse for unattended bring-up.
# Dump logs to /cache, then:
#   - if the system actually finished booting, stay alive (adb can drive it now);
#   - otherwise fall back to TWRP so a new build can be flashed remotely.
sleep 900
logcat -d > /cache/logcat_at_fuse.txt 2>&1
dmesg > /cache/dmesg_at_fuse.txt 2>&1
getprop > /cache/getprop_at_fuse.txt 2>&1
dumpsys SurfaceFlinger > /cache/sf_dump_at_fuse.txt 2>&1
ps -A > /cache/ps_at_fuse.txt 2>&1
sync

if [ "$(getprop sys.boot_completed)" = "1" ]; then
    echo "boot completed, staying up" > /cache/fuse_result.txt
    sync
    exit 0
fi

echo "boot not completed, rebooting to recovery" > /cache/fuse_result.txt
sync
setprop sys.powerctl reboot,recovery

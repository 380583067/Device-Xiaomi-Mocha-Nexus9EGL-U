#!/system/bin/sh
# [2026-11-30] 15-minute fuse for unattended bring-up.
sleep 900
logcat -d > /cache/logcat_at_fuse.txt 2>&1
dmesg > /cache/dmesg_at_fuse.txt 2>&1
sync
setprop sys.powerctl reboot,recovery

#!/system/bin/sh
# [mocha 2026-12-16] Boot watchdog: if the device has not finished booting
# after fifteen minutes, reboot. On the third consecutive failure, go to
# recovery, which is reachable over adb when the main system is not.
#
# The kernel.panic=30 half of the safety net lives in init.t124.rc now;
# this script handles the non-panicking hangs - a composer that never comes
# up, a system_server that wedges before boot_completed, a USB controller
# that parks the device with no console output. Without it those states are
# permanent on an unattended tablet.
#
# Off switch: setprop persist.mocha.bootwatchdog 0

[ "$(getprop persist.mocha.bootwatchdog)" = "0" ] && exit 0

# Consecutive failed boots. Cleared the moment a boot finishes.
COUNT_FILE=/data/mocha_boot_attempts
attempts=0
[ -f "$COUNT_FILE" ] && attempts=$(cat "$COUNT_FILE" 2>/dev/null)
case "$attempts" in ''|*[!0-9]*) attempts=0 ;; esac
attempts=$((attempts + 1))
echo "$attempts" > "$COUNT_FILE" 2>/dev/null

if [ "$attempts" -gt 3 ]; then
    echo "boot watchdog: $attempts failed boots, going to recovery" > /dev/kmsg
    rm -f "$COUNT_FILE"
    sync
    setprop sys.powerctl reboot,recovery
    exit 0
fi

# Watch for boot completion; 15 minutes is the ceiling.
i=0
LIMIT=90
INTERVAL=10

while [ "$i" -lt "$LIMIT" ]; do
    if [ "$(getprop sys.boot_completed)" = "1" ]; then
        rm -f "$COUNT_FILE"
        exit 0
    fi
    sleep "$INTERVAL"
    i=$((i + 1))
done

echo "boot watchdog: no boot_completed after $((LIMIT * INTERVAL))s" > /dev/kmsg
sync
setprop sys.powerctl reboot

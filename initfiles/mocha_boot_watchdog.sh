#!/system/bin/sh
# [mocha 2026-12-12] Boot watchdog: if this device has not finished booting after
# fifteen minutes, reboot it into recovery.
#
# The reason: the source HWC2 composer can leave the panel dark while the system
# never reaches sys.boot_completed, and the device then sits unreachable - no
# adb, no fastboot, nothing on the USB bus - until someone walks over and holds
# the power button. With the tablet left running unattended that is not
# recoverable, and the only way back is a manual trip through TWRP.
#
# Armed as early as init gets and cancelled by the boot finishing, so it costs a
# normal boot nothing. Recovery rather than a plain reboot: a plain reboot lands
# in the same broken state, while recovery is reachable over adb and can have the
# previous image written back.
#
# The wait is deliberately generous. This is not a timeout for a slow boot - it
# is a floor under a dead one - and a first boot after an update can legitimately
# spend minutes in dex2oat.

# Off switch, for anyone who does not want it. Default on: it is the unattended
# safety net, and a device that reboots to recovery is far easier to help than
# one that has gone silent.
[ "$(getprop persist.mocha.bootwatchdog)" = "0" ] && exit 0

# A kernel that panics is a kernel that hangs, on this device: kernel.panic is 0
# by default, so a panic parks the tablet forever instead of rebooting. That is
# what an unreachable Mi logo looks like - no adb, no fastboot, nothing on the
# bus. Thirty seconds is enough for the log to be flushed to pstore and short
# enough that an unattended device comes back on its own.
echo 30 > /proc/sys/kernel/panic 2>/dev/null

# Consecutive failed boots. A boot that never completes leaves this file behind,
# and the next attempt finds it higher. After three, stop trying the thing that
# does not work and go somewhere reachable instead. Cleared the moment a boot
# finishes, so an ordinary boot never accumulates.
COUNT_FILE=/data/mocha_boot_attempts
attempts=0
[ -f "$COUNT_FILE" ] && attempts=$(cat "$COUNT_FILE" 2>/dev/null)
case "$attempts" in ''|*[!0-9]*) attempts=0 ;; esac
attempts=$((attempts + 1))
echo "$attempts" > "$COUNT_FILE" 2>/dev/null

if [ "$attempts" -gt 3 ]; then
    # Anything that was switched on for an experiment goes off before we try
    # again. These are persist.* properties, so a boot that never completes
    # leaves them set and the next boot repeats the same failure - the device
    # would sit in a loop nobody is there to break. Cleared here, the fourth
    # attempt is the known-good configuration.
    setprop persist.mocha.hwc.devicecomp 0
    echo "boot watchdog: $attempts failed boots in a row, going to recovery" \
        > /dev/kmsg
    rm -f "$COUNT_FILE"
    sync
    setprop sys.powerctl reboot,recovery
    exit 0
fi

INTERVAL=10
LIMIT=90          # 90 x 10s = 15 minutes

i=0
while [ "$i" -lt "$LIMIT" ]; do
    if [ "$(getprop sys.boot_completed)" = "1" ]; then
        # Booted. The attempt counter goes back to zero, and the watchdog has
        # served its purpose.
        rm -f "$COUNT_FILE"
        exit 0
    fi
    sleep "$INTERVAL"
    i=$((i + 1))
done

# Still not booted after fifteen minutes. Say so as plainly as possible before
# going, because after this the log is gone.
echo "boot watchdog: sys.boot_completed still unset after $((LIMIT * INTERVAL))s" \
    > /dev/kmsg
sync
setprop sys.powerctl reboot,recovery

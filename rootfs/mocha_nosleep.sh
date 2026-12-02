#!/system/bin/sh
# [2026-12-02 sleep-death fix] The e1780 board occasionally fails to come back
# from a full LP0 suspend ("sleep death": screen dead, no adb, only a power
# button hold recovers it). Empirically the device survives everything as long
# as it never enters deep sleep and simply idles with the CPUs clock-gated at
# low frequency.
#
# This one-shot service implements that policy:
#   1. hold the kernel wakelock "mocha_deepidle" so the PM core never writes
#      "mem" to /sys/power/state (LP0 never happens);
#   2. disable the two power-gated cpuidle states (state1 "powered-down",
#      state2 "mc-clock") on every CPU, keeping only state0 (clock-gated),
#      which is the state the user found reliable;
#   3. stay gateable: setting persist.sys.mocha_nosleep=0 and restarting this
#      service restores stock power behaviour (wakelock released, deep idle
#      states re-enabled).
#
# Trade-off: noticeably higher idle battery drain than LP0 suspend, accepted
# because a tablet that never wakes up is worth less than one that sleeps
# shallower.

if [ "$(getprop persist.sys.mocha_nosleep)" = "0" ]; then
    # opt-out: restore stock behaviour
    echo mocha_deepidle > /sys/power/wake_unlock 2>/dev/null
    for s in /sys/devices/system/cpu/cpu*/cpuidle/state*/disable; do
        [ -f "$s" ] || continue
        echo 0 > "$s" 2>/dev/null
    done
    setprop sys.mocha_nosleep.state disabled
    exit 0
fi

echo mocha_deepidle > /sys/power/wake_lock 2>/dev/null

# Newer kernels expose per-state "disable" files; 3.10 does not, so this is a
# no-op there and the clock-gated idle states simply remain what they are.
for s in /sys/devices/system/cpu/cpu*/cpuidle/state*/disable; do
    [ -f "$s" ] || continue
    case "$s" in
        *state0*) echo 0 > "$s" 2>/dev/null ;;
        *)        echo 1 > "$s" 2>/dev/null ;;
    esac
done

setprop sys.mocha_nosleep.state active
log -t mocha_nosleep "deep-sleep guard active: wakelock held, power-gated idle states disabled"

#!/system/bin/sh
# [mocha 2026-12-22] Runtime hang watchdog for unattended tablets.
#
# The boot watchdog (mocha_boot_watchdog.sh) only covers the window before
# sys.boot_completed turns 1. A tablet that finishes booting and then wedges
# is the state nobody can rescue without a physical power key:
#   - SurfaceFlinger stops drawing (the launcher or the splash stays on screen)
#   - system_server stops answering binder calls
#   - the splash screen never goes away although the system claims to be up
#
# This script probes both of those continuously. Three consecutive failures on
# either probe means the system is wedged: the state is captured first, then
# the device is rebooted - a soft reboot, and if that does not take effect a
# hard one through the sysrq path.
#
# DISABLED BY DEFAULT: the script exits unless persist.mocha.hangwatchdog=1 is
# set explicitly, so a normal user session is never rebooted automatically.
# Opt in: setprop persist.mocha.hangwatchdog 1; setprop ctl.start mocha_hang_watchdog
# Log: /data/mocha_hang/watchdog.log and /dev/kmsg (prefix mocha_hang_wd:)

PROP=persist.mocha.hangwatchdog
DIR=/data/mocha_hang
LOG=$DIR/watchdog.log

# Probe budget. dumpsys on a wedged service blocks forever, so every call
# needs a ceiling.
TIMEOUT=8
INTERVAL=8
MAX_FAILS=3

# A splash that is still on screen this long after boot_completed is a hang
# in its own right: the system believes it came up, the display never did.
SPLASH_LIMIT=300

mkdir -p "$DIR" 2>/dev/null

log() {
    echo "$(date '+%m-%d %H:%M:%S') $1" >> "$LOG" 2>/dev/null
    echo "mocha_hang_wd: $1" >> /dev/kmsg 2>/dev/null
}

[ "$(getprop $PROP)" = "1" ] || exit 0

# run_with_timeout <seconds> <command>
# Returns 0 when the command finished in time, 1 otherwise.
run_with_timeout() {
    _sec="$1"
    shift
    if command -v timeout >/dev/null 2>&1; then
        timeout "$_sec" "$@" >/dev/null 2>&1
        return $?
    fi
    "$@" >/dev/null 2>&1 &
    _pid=$!
    _n=0
    while kill -0 "$_pid" 2>/dev/null; do
        sleep 1
        _n=$((_n + 1))
        if [ "$_n" -ge "$_sec" ]; then
            kill -9 "$_pid" 2>/dev/null
            return 1
        fi
    done
    return 0
}

# capture <reason>
# Writes the state of the device to $DIR/freeze_<timestamp>/ before the
# reboot, so the cause can be read off the device afterwards.
capture() {
    _reason="$1"
    _ts=$(date +%Y%m%d_%H%M%S)
    _d="$DIR/freeze_$_ts"
    mkdir -p "$_d" 2>/dev/null
    log "capturing state to $_d (reason: $_reason)"

    {
        echo "when: $(date)"
        echo "uptime: $(cat /proc/uptime 2>/dev/null)"
        echo "reason: $_reason"
        echo "boot_completed: $(getprop sys.boot_completed)"
        echo "bootanim: $(getprop init.svc.bootanim)"
        echo "surfaceflinger: $(getprop init.svc.surfaceflinger)"
        echo "zygote: $(getprop init.svc.zygote)"
        echo "loadavg: $(cat /proc/loadavg 2>/dev/null)"
        echo "meminfo:"
        cat /proc/meminfo 2>/dev/null | head -20
    } > "$_d/summary.txt" 2>&1

    run_with_timeout 10 true
    dumpsys meminfo > "$_d/meminfo.txt" 2>&1 &
    _p=$!
    _n=0
    while kill -0 "$_p" 2>/dev/null && [ "$_n" -lt 15 ]; do
        sleep 1
        _n=$((_n + 1))
    done
    kill -9 "$_p" 2>/dev/null

    {
        cat /proc/pressure/cpu 2>/dev/null
        cat /proc/pressure/memory 2>/dev/null
        cat /proc/pressure/io 2>/dev/null
    } > "$_d/pressure.txt" 2>&1

    ps -A -o PID,PPID,USER,STATE,NAME 2>/dev/null | head -200 > "$_d/ps.txt"

    dmesg > "$_d/dmesg.txt" 2>&1
    logcat -d -b all > "$_d/logcat.txt" 2>&1

    # Thread stacks of the three processes that matter most. A SIGQUIT makes
    # the runtime dump the Java threads to the ANR directory.
    for _p in $(pidof system_server) $(pidof surfaceflinger) $(pidof com.android.systemui); do
        [ -n "$_p" ] && kill -3 "$_p" 2>/dev/null
    done
    sleep 3
    for _f in /data/anr/traces.txt /data/anr/anr_*; do
        [ -f "$_f" ] && cp "$_f" "$_d/$(basename "$_f")" 2>/dev/null
    done

    sync
    log "state captured"
}

reboot_now() {
    log "rebooting (soft)"
    setprop sys.powerctl reboot
    # If the soft reboot does not take effect within 15s the device is hard
    # hung; the sysrq path is the last resort.
    _n=0
    while [ "$_n" -lt 15 ]; do
        sleep 1
        _n=$((_n + 1))
    done
    log "soft reboot did not take effect, forcing"
    echo b > /proc/sysrq-trigger 2>/dev/null
}

fail_ss=0
fail_sf=0
splash_count=0

log "hang watchdog started (timeout ${TIMEOUT}s, interval ${INTERVAL}s, ${MAX_FAILS} consecutive failures)"

# Keep the log of the previous boot when that boot did not finish. The
# marker is the file this script writes once the system is up: if it is
# missing when the watchdog starts, the previous boot never got that far and
# its log is the interesting one. Without this the logs of a boot that died
# are lost with the reboot, which is exactly the case that needs to be
# looked at afterwards on an unattended device.
if [ -f "$DIR/boot_ok" ]; then
    rm -f "$DIR/boot_ok"
elif [ -f "$DIR/boot_last.log" ]; then
    _old=$(date +%Y%m%d_%H%M%S)
    mv "$DIR/boot_last.log" "$DIR/boot_failed_$_old.log" 2>/dev/null &&
        log "previous boot did not finish, its log is now boot_failed_$_old.log"
fi

# Snapshot of the running boot. Taken once, shortly after start, so that a
# boot that dies later still leaves its log behind on the data partition.
sleep 30
logcat -d -b all > "$DIR/boot_last.log" 2>&1
dmesg > "$DIR/boot_dmesg.txt" 2>&1
log "boot log snapshot saved to $DIR/boot_last.log"

# The window before boot_completed belongs to the boot watchdog: it knows how
# to count failed boots and how to fall back to recovery. Waiting here keeps
# the two from fighting over the same hang and keeps this script from
# declaring a boot that is merely slow to be a hang.
waited=0
while [ "$(getprop sys.boot_completed)" != "1" ]; do
    sleep 10
    waited=$((waited + 10))
    if [ "$waited" -ge 600 ]; then
        log "boot did not complete within 600s, leaving that window to the boot watchdog"
        exit 0
    fi
done

# A short grace period after boot: the launcher and the splash are still
# settling and the first dumpsys calls can be slow.
sleep 30
touch "$DIR/boot_ok" 2>/dev/null
log "system is up, watching for hangs"

while true; do
    [ "$(getprop $PROP)" = "1" ] || { log "disabled by property, exiting"; exit 0; }

    if run_with_timeout $TIMEOUT dumpsys activity activities; then
        fail_ss=0
    else
        fail_ss=$((fail_ss + 1))
        log "system_server probe failed (${fail_ss}/${MAX_FAILS})"
    fi

    if run_with_timeout $TIMEOUT dumpsys SurfaceFlinger --list; then
        fail_sf=0
    else
        fail_sf=$((fail_sf + 1))
        log "surfaceflinger probe failed (${fail_sf}/${MAX_FAILS})"
    fi

    if [ "$fail_ss" -ge "$MAX_FAILS" ]; then
        capture "system_server unresponsive"
        reboot_now
        exit 0
    fi
    if [ "$fail_sf" -ge "$MAX_FAILS" ]; then
        capture "surfaceflinger unresponsive"
        reboot_now
        exit 0
    fi

    # Splash that never ends: boot_completed is set but the boot animation is
    # still running, which means the system thinks it is up while the display
    # still shows the boot screen.
    if [ "$(getprop sys.boot_completed)" = "1" ] && [ "$(getprop init.svc.bootanim)" = "running" ]; then
        splash_count=$((splash_count + INTERVAL))
        if [ "$splash_count" -ge "$SPLASH_LIMIT" ]; then
            capture "boot animation stuck after boot_completed"
            reboot_now
            exit 0
        fi
    else
        splash_count=0
    fi

    # Self test: touch /data/mocha_hang/selftest to run the whole capture and
    # reboot path once. It is the only way to prove on an unattended device
    # that the recovery chain still works.
    if [ -f /data/mocha_hang/selftest ]; then
        rm -f /data/mocha_hang/selftest
        log "selftest requested"
        capture "selftest"
        reboot_now
        exit 0
    fi

    sleep $INTERVAL
done

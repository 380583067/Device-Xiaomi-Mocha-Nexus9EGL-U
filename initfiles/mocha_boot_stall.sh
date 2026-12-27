#!/system/bin/sh
# [mocha 2026-12-27] Early-boot stall evidence collector.
#
# A boot that stops before sys.boot_completed (tablet parked on the MI logo,
# backlight on, no boot animation) leaves almost nothing behind: the in-RAM
# logcat copy dies with the logger, /cache is not written any more, and the
# watchdog logs only start once the system is up. This service is started at
# post-fs-data and does one thing: if boot_completed has not arrived after
# 90 seconds, it writes the state of the running system to /data and asks the
# kernel for the blocked-task and stack dumps, which land in the kernel ring
# and therefore survive in ramoops (readable as /proc/last_kmsg from TWRP
# after a power cycle).
#
# It never reboots and never changes system state.
#
# Off switch: setprop persist.mocha.bootstall 0

OUT=/data/mocha_hang
[ "$(getprop persist.mocha.bootstall)" = "0" ] && exit 0

mkdir -p "$OUT" 2>/dev/null
chmod 0700 "$OUT" 2>/dev/null

# One collector run per boot; init restarts (if any) skip the second pass.
MARK="$OUT/.boot_stall_mark"
BID=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
if [ -n "$BID" ]; then
    [ "$(cat "$MARK" 2>/dev/null)" = "$BID" ] && exit 0
    echo "$BID" > "$MARK" 2>/dev/null
fi

# Normal boots reach boot_completed well inside 60 s; wait 90 s before
# calling it a stall.
i=0
while [ "$i" -lt 18 ]; do
    [ "$(getprop sys.boot_completed)" = "1" ] && exit 0
    sleep 5
    i=$((i + 1))
done

# Still not up: take up to four dumps, 20 s apart, and stop as soon as the
# system completes or the service is stopped.
n=0
while [ "$n" -lt 4 ]; do
    [ "$(getprop sys.boot_completed)" = "1" ] && exit 0
    ts=$(date +%Y%m%d_%H%M%S)
    f="$OUT/boot_stall_${ts}_${n}.log"
    {
        echo "=== boot stall dump $ts ==="
        echo "uptime: $(cat /proc/uptime 2>/dev/null)"
        echo "boot_completed=$(getprop sys.boot_completed) bootanim=$(getprop init.svc.bootanim) zygote=$(getprop init.svc.zygote) surfaceflinger=$(getprop init.svc.surfaceflinger)"
        echo "--- loadavg ---"
        cat /proc/loadavg 2>/dev/null
        echo "--- meminfo ---"
        head -14 /proc/meminfo 2>/dev/null
        echo "--- ps ---"
        ps -A -T 2>/dev/null | head -120
        for name in zygote32 zygote system_server surfaceflinger bootanim vendor.hwcomposer-2-4 composer@2.4-service; do
            pid=$(pidof "$name" 2>/dev/null | awk '{print $1}')
            [ -n "$pid" ] || continue
            echo "--- stack $name (pid $pid) ---"
            cat "/proc/$pid/stack" 2>&1 | head -24
        done
        echo "--- dmesg tail ---"
        dmesg 2>/dev/null | tail -100
    } > "$f" 2>&1
    chmod 0600 "$f" 2>/dev/null
    # Kernel-side dumps: blocked tasks, all stacks, memory info. These go to
    # the kernel ring -> ramoops -> /proc/last_kmsg on the next boot.
    echo w > /proc/sysrq-trigger 2>/dev/null
    echo t > /proc/sysrq-trigger 2>/dev/null
    echo m > /proc/sysrq-trigger 2>/dev/null
    sync
    n=$((n + 1))
    sleep 20
done

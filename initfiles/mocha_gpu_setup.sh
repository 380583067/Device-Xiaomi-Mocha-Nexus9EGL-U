#!/system/bin/sh
# [mocha 2026-12-22] Keep nvhost_podgov; never switch to performance at boot.
#
# The previous script switched the gk20a devfreq governor from nvhost_podgov to
# performance once sys.boot_completed was set. That races with the podgov timer:
# nvhost_pod_exit() only calls cancel_delayed_work() (not the synchronous
# variant) and frees the governor state, after which an idle_timer callback can
# run with a NULL address and panic the kernel. Use podgov's own user control
# instead, which changes the requested frequency without tearing down the
# governor.
#
# On this board podgov still needs the user request: its actmon stays at the
# minimum step, so without this the GPU renders at 72 MHz. user=1 +
# freq_request=852000000 makes the clock settle at 756 MHz, the same target the
# reference device uses.
DEV=/sys/class/devfreq/gk20a.0
[ -d "$DEV" ] || exit 0

# Allow an explicit opt-out for debugging; do not honour arbitrary governors,
# since switching away from podgov is exactly what caused the boot panic.
[ "$(getprop persist.mocha.gpu.governor)" = "off" ] && exit 0

# Keep (or return to) the safe governor. Entering podgov is safe; leaving it is
# not. Writing the current governor value is a no-op.
if [ -w "$DEV/governor" ]; then
    echo nvhost_podgov > "$DEV/governor" 2>/dev/null
fi

# podgov exposes these attributes on its parent device.
POD=/sys/devices/platform/host1x/gk20a.0
for i in 1 2 3 4 5; do
    [ -w "$POD/user" ] && [ -w "$POD/freq_request" ] && break
    sleep 1
done

if [ -w "$POD/user" ]; then
    echo 1 > "$POD/user" 2>/dev/null
fi
if [ -w "$POD/freq_request" ]; then
    echo 852000000 > "$POD/freq_request" 2>/dev/null
fi

# Log what was reached so a boot can be diagnosed from /dev/kmsg.
if [ -r "$DEV/cur_freq" ]; then
    echo "gpu governor: $(cat "$DEV/governor" 2>/dev/null) cur: $(cat "$DEV/cur_freq" 2>/dev/null)" > /dev/kmsg
fi

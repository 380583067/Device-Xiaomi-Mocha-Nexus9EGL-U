#!/system/bin/sh
# [mocha 2026-12-14] Give the GPU a frequency governor that actually scales.
#
# nvhost_podgov is this tree's only governor and it does not move on this board:
# measured at 72 MHz - the lowest step - while scrolling, with the display path
# otherwise healthy (composition efficiency 1, underflow 0). podgov scales from
# the actmon's idle count and that count stays put here, so the GPU renders
# every frame at a fortieth of the clock the silicon has and everything that
# draws feels stuck.
#
# simple_ondemand has its own load calculation and is preferred; performance is
# the fallback, and a floor is set regardless so a governor that idles harder
# than it should still leaves room to draw.
DEV=/sys/class/devfreq/gk20a.0
[ -d "$DEV" ] || exit 0

# Do not fight an explicit choice.
[ "$(getprop persist.mocha.gpu.governor)" = "off" ] && exit 0

GOV="$(getprop persist.mocha.gpu.governor)"
if [ -z "$GOV" ]; then
    if grep -qw simple_ondemand "$DEV/available_governors" 2>/dev/null; then
        GOV=simple_ondemand
    elif grep -qw performance "$DEV/available_governors" 2>/dev/null; then
        GOV=performance
    else
        GOV=
    fi
fi

if [ -n "$GOV" ] && grep -qw "$GOV" "$DEV/available_governors" 2>/dev/null; then
    echo "$GOV" > "$DEV/governor" 2>/dev/null
    echo "gpu governor: $GOV" > /dev/kmsg
fi

# Floor, so even a passive governor leaves enough clock to render. 396 MHz is
# the step below one third of the maximum; below it the surface drawing is
# visibly late, above it the difference is not worth the battery.
FLOOR=396000000
if [ -w "$DEV/min_freq" ]; then
    echo "$FLOOR" > "$DEV/min_freq" 2>/dev/null
    echo "gpu min_freq: $FLOOR (now $(cat "$DEV/min_freq" 2>/dev/null))" > /dev/kmsg
fi

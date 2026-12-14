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

# [mocha 2026-12-15] performance by default, measured against the alternative.
#
# simple_ondemand is the nicer policy on paper and does nothing useful here: it
# sits at 180 MHz while the launcher scrolls, and min_freq does not hold it
# (measured - min_freq read 600000000 while cur_freq stayed 180000000, the same
# way nvhost_podgov ignored it). Drawing a 1536x2048 surface at 180 MHz costs
# more than a frame.
#
#   governor        50th   90th   janky
#   simple_ondemand  57ms   81ms   35.3%
#   performance      38ms   53ms   21.8%
#
# performance pins 804 MHz, which is the price: this is a tablet, and the choice
# here is smoothness against battery. Set persist.mocha.gpu.governor to any name
# in available_governors to override, or to "off" to leave devfreq alone.
GOV="$(getprop persist.mocha.gpu.governor)"
if [ -z "$GOV" ]; then
    if grep -qw performance "$DEV/available_governors" 2>/dev/null; then
        GOV=performance
    elif grep -qw simple_ondemand "$DEV/available_governors" 2>/dev/null; then
        GOV=simple_ondemand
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
# [mocha 2026-12-15] Raised from 396 MHz: measured at 180 MHz with
# simple_ondemand while scrolling the launcher, which is below what this GPU
# needs to draw a 1536x2048 surface inside a frame. 600 MHz leaves headroom and
# still lets the governor drop when the screen is still.
FLOOR=600000000
if [ -w "$DEV/min_freq" ]; then
    echo "$FLOOR" > "$DEV/min_freq" 2>/dev/null
    echo "gpu min_freq: $FLOOR (now $(cat "$DEV/min_freq" 2>/dev/null))" > /dev/kmsg
fi

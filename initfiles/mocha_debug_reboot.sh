#!/system/bin/sh
# [mocha 2026-12-17] DEBUGGING ONLY: unconditional 15-minute reboot.
#
# This script reboots the device 15 minutes after it starts, no matter what.
# It exists because the device can enter states no condition-based watchdog
# reaches: a USB controller that parks itself after a hot reboot, a security
# library that panics the kernel before kernel.panic=30 is set, a composer
# that wedges after boot completes. In those states the tablet is unreachable
# over USB and requires a physical power press, which does not exist when
# nobody is in front of it.
#
# An unconditional timer is crude but complete: nothing can out-wait it.
# The cost is that a device being actively used also reboots at 15 minutes
# - acceptable during bring-up, which is the only place this ships.
#
# REMOVE THIS FILE AND ITS SERVICE BLOCK BEFORE ANY USER-FACING BUILD.
# The off switch (persist.mocha.debugreboot=0) is honored but the default
# is ON: this is a debugging tool, and it is worth more on than off.

[ "$(getprop persist.mocha.debugreboot)" = "0" ] && exit 0

echo "debug reboot: timer starts now, reboot in 900s" > /dev/kmsg
sleep 900
echo "debug reboot: 900s elapsed, rebooting now" > /dev/kmsg
sync
setprop sys.powerctl reboot

#!/bin/bash
# Sourced by build/envsetup.sh for every device tree in the source tree.
#
# mocha: keep the build output on the 470 GB disk instead of the source disk.
# The tree lives on a 220 GB volume that cannot hold a full A15 out/ directory
# (~120 GB), so OUT_DIR has to be exported before lunch() picks it up.
#
# Both disks are removable; if /run/media/root/feifei is not mounted the build
# would quietly start filling the source disk, so warn loudly instead.
MOCHA_OUT_DIR=/run/media/root/feifei/out-mocha-22.2

if [ -d /run/media/root/feifei ]; then
    export OUT_DIR="$MOCHA_OUT_DIR"
else
    echo "mocha: /run/media/root/feifei is not mounted - OUT_DIR left at the default;" >&2
    echo "mocha: mount it (mount /dev/sdb1 /run/media/root/feifei) before building." >&2
fi

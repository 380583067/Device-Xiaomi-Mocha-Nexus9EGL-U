#!/usr/bin/env python3
"""Append the DTB to a legacy (header v0) boot image the way mkbootimg --dt did.

Android 16 removed mkbootimg's --dt option, and --dtb only writes the DTB for
header v2 and above. This board boots a header v0 image whose bootloader reads
the DTB from the end of the image, so the three things the old --dt did have to
be reproduced here:

  * append the DTB after the ramdisk, padded to the page size;
  * write the legacy dt_size field (header offset 40, which newer mkbootimg uses
    for header_version and therefore leaves at 0 for a v0 image);
  * recompute the image id (header offset 576) over kernel, ramdisk, second and
    the DTB.

usage: fixup-dt.py <mkbootimg output> <dt image> <output>
"""

import hashlib
import struct
import sys

DT_SIZE_OFFSET = 40
IMAGE_ID_OFFSET = 576
IMAGE_ID_SIZE = 32


def padded(size, page):
    return (size + page - 1) // page * page


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    boot_path, dt_path, out_path = sys.argv[1:4]

    with open(boot_path, "rb") as f:
        img = bytearray(f.read())
    with open(dt_path, "rb") as f:
        dt = f.read()

    if img[:8] != b"ANDROID!":
        sys.exit("fixup-dt: not a boot image")
    page = struct.unpack_from("<I", img, 36)[0]
    header_version = struct.unpack_from("<I", img, 40)[0]
    if header_version != 0:
        sys.exit(f"fixup-dt: expected header v0, got v{header_version}")
    if not dt:
        sys.exit("fixup-dt: empty DTB")

    kernel_size = struct.unpack_from("<I", img, 8)[0]
    ramdisk_size = struct.unpack_from("<I", img, 16)[0]
    second_size = struct.unpack_from("<I", img, 24)[0]

    # The id covers the payloads without their page padding, then the DTB and
    # its size, which is what mkbootimg's update_sha() did.
    digest = hashlib.sha1()
    offset = page
    for size in (kernel_size, ramdisk_size, second_size):
        if size:
            digest.update(img[offset:offset + size])
            offset += padded(size, page)
    digest.update(dt)
    digest.update(struct.pack("<I", len(dt)))

    struct.pack_into("<I", img, DT_SIZE_OFFSET, len(dt))
    img[IMAGE_ID_OFFSET:IMAGE_ID_OFFSET + IMAGE_ID_SIZE] = \
        digest.digest().ljust(IMAGE_ID_SIZE, b"\0")

    img += dt
    img += b"\0" * ((-len(img)) % page)

    with open(out_path, "wb") as f:
        f.write(img)


if __name__ == "__main__":
    main()

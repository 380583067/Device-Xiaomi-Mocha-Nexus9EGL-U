#!/system/bin/sh
# [2026-12-03] Drop PackageManager's parse cache when the build changed.
#
# PackageCacher.getCachedResult() reuses a cached parse as long as
#
#     apk.mtime < cacheFile.mtime          (PackageCacher.isCacheFileUpToDate)
#
# and the APKs in our system/system_ext images carry the reproducible-build
# timestamp 2009-01-01 08:00 while the cache files are written at first boot
# (2026-...). The comparison therefore always says "cache is up to date", so a
# package whose manifest changed in a new build keeps its old parse: new
# components are invisible ("Unable to start service ... not found"), new
# permissions stay ungranted ("requires android.permission.FOREGROUND_SERVICE")
# and the fix looks like it was never compiled in.
#
# Rather than fight the mtime, remember which build the cache was produced for
# and wipe it when the fingerprint changes. It costs one re-parse of the
# installed packages on the first boot after an update and nothing afterwards.

STAMP=/data/misc/mocha/last_build_fingerprint
CACHE=/data/system/package_cache

# ro.build.fingerprint and ro.build.version.incremental are identical across our
# builds, so they cannot tell one build from the next. The installed APK
# inventory (name + size) changes whenever a package is touched, which is exactly
# what invalidates a cached parse.
apks=$(ls -l /system/app/*/*.apk /system/priv-app/*/*.apk \
            /system/system_ext/app/*/*.apk /system/system_ext/priv-app/*/*.apk \
            /system/product/app/*/*.apk /system/product/priv-app/*/*.apk 2>/dev/null \
       | awk '{print $5, $9}' | md5sum | cut -d" " -f1)
current="$(getprop ro.build.fingerprint)|$apks"
[ -n "$apks" ] || exit 0

previous=$(cat "$STAMP" 2>/dev/null)

if [ "$previous" != "$current" ]; then
    log -p i -t mocha_pkgcache "build changed (${previous:-none} -> $current); dropping $CACHE"
    rm -rf "$CACHE"/* 2>/dev/null
    mkdir -p "$(dirname "$STAMP")" 2>/dev/null
    chown system system "$(dirname "$STAMP")" 2>/dev/null
    chmod 0770 "$(dirname "$STAMP")" 2>/dev/null
    printf '%s\n' "$current" > "$STAMP"
    chown system system "$STAMP" 2>/dev/null
    chmod 0660 "$STAMP" 2>/dev/null
fi

/*
 * Copyright (C) 2026 Artem Bambalov
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

/*
 * The vendor allocator, with two of its answers corrected: an allocation it
 * refuses, below, and an unlock nobody waited for, at tegra_unlock_async.
 *
 * gralloc.tegra.so turns down HAL_PIXEL_FORMAT_YCbCr_420_888 when the usage
 * asks for no software access at all:
 *
 *     3516:  tst.w fp, #255   ; usage & (SW_READ_MASK | SW_WRITE_MASK)
 *     351a:  beq   35bc       ; none of them set, so ...
 *     35bc:  mvn.w r0, #21    ; ... -EINVAL
 *
 * Twenty instructions further on it refuses the implementation-defined format
 * when software access *is* asked for. Between the two rules NVIDIA decided
 * which format belongs to which consumer and left none at all for a YUV buffer
 * that is only ever sampled. The framework draws no such line, and asks for
 * exactly that buffer as a matter of course: every time a Codec2 component is
 * handed a surface, configureProducer() calls getGenerationNumber(), which
 * dequeues one buffer purely to read the generation off it --
 *
 *     Input{640, 480, HAL_PIXEL_FORMAT_YCBCR_420_888, 0}
 *         frameworks/av/media/codec2/vndk/platform/C2BqBuffer.cpp:280
 *
 * -- with no usage of its own, so the queue contributes the consumer's
 * GRALLOC_USAGE_HW_TEXTURE and nothing else. The 640x480 is that constant and
 * not the size of anything being played, which is why the refusal always
 * arrives at that size whatever the video is.
 *
 * So the request is made a second time with the cheapest software read bit
 * set. That bit is a key to the gate and not a property of the memory: the
 * wrapper below it picks the layout from the hardware usage -- HW_TEXTURE gets
 * block linear either way -- and strips the software bits back off before the
 * allocation proper:
 *
 *     3882:  cmp   r1, #1         ; layout == pitch?
 *     388e:  bicne r1, r1, #255   ; no, so drop the software usage
 *
 * The buffer that comes back is therefore the one the caller described, not a
 * software-mapped copy of it.
 *
 * This lives here rather than in a patch to AOSP's passthrough allocator
 * because the quirk is this vendor's, and generic code has nothing wrong with
 * it. The vendor blob is installed as gralloc.nvgpu.so and opened by full
 * path; ours answers to gralloc.tegra, which ro.board.platform selects.
 *
 *
 * Why the whole module is copied rather than a module of our own filled in
 * -----------------------------------------------------------------------
 *
 * What the blob exports as HMI is not a gralloc_module_t. It is NVIDIA's
 * NvGrModule: the gralloc module, and then a table of its own that the rest of
 * the Tegra stack reaches by casting whatever hw_get_module() handed back --
 *
 *     +176 NvGrModuleRef          +216 NvGrSetCompressed
 *     +180 NvGrModuleUnref        +220 NvGrGetCompressed
 *     +184 NvGrAllocInternal      +224 NvGrDecompressBuffer
 *     +188 NvGrFreeInternal       +228 NvGrDecompressPrepare
 *     +192 NvGrAddFence           +232 NvGrDecompressCommit
 *     +196 NvGrGetFenceFd         +236 NvGrSetHint
 *     +200 NvGrAddFenceFd         +240 NvGrClearHint
 *     +204 NvGrDumpBuffer         +244 NvGrGetHints
 *     +208 NvGrScratchOpen        +248 NvGrOverrideProperty
 *     +212 NvGrScratchClose
 *
 * -- followed by state the blob keeps there, out to 368 bytes, which is the
 * whole of its .data (0xe000, size 0x178, with HMI at 0xe008). A module of our
 * own would be 176 bytes, and the first caller after a fence would read past
 * the end of it.
 *
 * So the object below is 368 bytes and the vendor's is copied into it whole.
 * That is sound here because the blob never takes the address of its own HMI
 * -- no relocation and no literal in .text points into it -- so every one of
 * its functions works through the module pointer it is handed, which is this
 * copy and never the original. The two cannot drift apart because only one of
 * them is ever used.
 *
 * The layouts line up as well: this tree's gralloc_module_t is 176 bytes and
 * ends with getTransportSize, validateBufferSize and reserved_proc[1], where
 * the blob's older header had reserved_proc[3] and left all three null. Copying
 * leaves those null, which is what a caller checks for.
 *
 * To take the wrapper out of the way without rebuilding anything, set
 *
 *     ro.hardware.gralloc=nvgpu
 *
 * hw_get_module_by_class reads ro.hardware.<class> before it walks the variant
 * keys (hardware/libhardware/hardware.c:219), so that loads the vendor blob
 * directly and this file is never asked anything.
 */

#define LOG_TAG "gralloc.tegra"

#include <dlfcn.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include <dirent.h>
#include <cutils/properties.h>
#include <mutex>
#include <hardware/gralloc.h>
#include <hardware/hardware.h>
#include <log/log.h>
#include <sync/sync.h>

static const char kVendorPath[] = "/vendor/lib/hw/gralloc.nvgpu.so";

/* sizeof(NvGrModule), read off the blob's .data. See the note above. */
static const size_t kVendorModuleSize = 368;

struct NvGrModule {
    gralloc_module_t base;
    unsigned char nvidia[kVendorModuleSize - sizeof(gralloc_module_t)];
};

static_assert(sizeof(gralloc_module_t) <= kVendorModuleSize,
              "the framework's gralloc module no longer fits inside NvGrModule");

/*
 * Zero until the constructor fills it in. A module left zero has no
 * HARDWARE_MODULE_TAG, so hw_get_module turns the caller away rather than
 * handing out something half built.
 */
struct NvGrModule HAL_MODULE_INFO_SYM;

static int (*gVendorOpen)(const hw_module_t *, const char *, hw_device_t **);

static int (*gVendorLockYCbCr)(const gralloc_module_t *, buffer_handle_t, int,
                               int, int, int, int, struct android_ycbcr *) = NULL;

static int (*gVendorLock)(const gralloc_module_t *, buffer_handle_t, int,
                          int, int, int, int, void **) = NULL;

static int (*gVendorLockAsyncYCbCr)(const gralloc_module_t *, buffer_handle_t,
                                    int, int, int, int, int,
                                    struct android_ycbcr *, int) = NULL;

static int (*gVendorUnlockAsync)(const gralloc_module_t *, buffer_handle_t,
                                 int *) = NULL;

static int (*gVendorUnlock)(const gralloc_module_t *,
                            buffer_handle_t) = NULL;

static int (*gVendorLockAsync)(const gralloc_module_t *, buffer_handle_t, int,
                               int, int, int, int, void **, int) = NULL;

/*
 * The allocator as the vendor wrote it, kept before its pointer is replaced.
 * Reading it back out of the device would read the replacement, and the first
 * allocation would call itself until the stack ran out.
 */
static int (*gVendorAlloc)(alloc_device_t *, int, int, int, int,
                           buffer_handle_t *, int *) = NULL;

/*
 * Every allocation, when persist.mocha.gralloc.trace is set. Off by default
 * and read once: what a decoder asks for is otherwise invisible from this
 * side, and guessing at it has already cost a day.
 */
static bool tracing() {
    static int state = -1;

    if (state < 0) {
        char value[PROPERTY_VALUE_MAX];
        property_get("persist.mocha.gralloc.trace", value, "0");
        state = (atoi(value) != 0) ? 1 : 0;
    }

    return state == 1;
}

/* [2026-11-23 fd leak probe] cameraserver's fd table grows by one sync_fence per
 * frame, and once the 32768 limit is hit the Parcel fd translation fails and any
 * camera app dies after about 25 minutes of preview. Count /proc/self/fd around
 * every vendor call, gated by a trace property, so the fd source is obvious. */
static int fd_probe_count(void) {
    DIR *d = opendir("/proc/self/fd");
    if (!d) return -1;
    int n = 0;
    while (readdir(d) != NULL) n++;
    closedir(d);
    return n - 3; /* ".", ".." and the directory's own fd */
}

static void fd_probe(const char *what, int before, int after) {
    if (tracing() && after != before) {
        ALOGI("fdprobe %s: %d -> %d (%+d)", what, before, after, after - before);
    }
}

/*
 * Whether to ask for cacheable memory for buffers a decoder writes with the
 * processor and something else then reads with it.
 *
 * The allocator gives write combining unless the usage mentions the video
 * encoder, and write combining is not ordered against an ordinary read, which
 * made it the first suspect for video thumbnails that came out torn -- the
 * same file clean once and torn the next time.
 *
 * Measured, it is not that: with this on, the thumbnails tore exactly as
 * before. What tore them was an unlock whose fence nobody waited for; see
 * tegra_unlock_async. The switch stays, off by default. The bit itself is the
 * encoder's, which is a blunt way to ask, and the allocator reads it for more
 * than the cache attribute.
 */
static bool wants_cacheable() {
    static int state = -1;

    if (state < 0) {
        char value[PROPERTY_VALUE_MAX];
        property_get("persist.mocha.gralloc.cacheable", value, "0");
        state = (atoi(value) != 0) ? 1 : 0;
    }

    return state == 1;
}

/*
 * [mocha 2026-12-10] The row pitch each allocation really has.
 *
 * synthesize_ycbcr() used to answer ystride = width, on the reasoning that the
 * view it describes is the layout. That holds only for the BLOB staging buffers
 * this shim creates itself; for a vendor YV12 allocation the row pitch is the
 * allocation stride the vendor returned from alloc (1024 for a 640-wide frame,
 * rounded up), and telling the decoder otherwise makes it write luma rows 640
 * bytes apart into a 1024-pitch buffer with chroma starting at 640*h - inside
 * the luma plane as far as the hardware is concerned. Decoded frames then come
 * out with horizontal banding.
 *
 * Nothing exposes that stride through the handle without depending on the
 * vendor's private struct, so it is remembered here at alloc time. A direct
 * mapped table: a few hundred buffers at most, and a miss simply falls back to
 * the old behaviour.
 */
namespace {
constexpr size_t kStrideCacheSize = 512;
struct StrideEntry {
    const void *handle;
    uint32_t stride;
};
StrideEntry gStrideCache[kStrideCacheSize];
size_t gStrideCursor = 0;
std::mutex gStrideCacheLock;

void remember_stride(const void *handle, uint32_t stride) {
    if (handle == nullptr || stride == 0) {
        return;
    }
    std::lock_guard<std::mutex> guard(gStrideCacheLock);
    StrideEntry &slot = gStrideCache[gStrideCursor++ % kStrideCacheSize];
    slot.handle = handle;
    slot.stride = stride;
}

uint32_t recalled_stride(const void *handle) {
    std::lock_guard<std::mutex> guard(gStrideCacheLock);
    for (const StrideEntry &slot : gStrideCache) {
        if (slot.handle == handle) {
            return slot.stride;
        }
    }
    return 0;
}
}  // namespace

static int tegra_alloc(alloc_device_t *dev, int w, int h, int format, int usage,
                       buffer_handle_t *handle, int *stride) {
    if (wants_cacheable() && format == HAL_PIXEL_FORMAT_YV12 &&
        (usage & (GRALLOC_USAGE_SW_READ_MASK | GRALLOC_USAGE_SW_WRITE_MASK)) &&
        (usage & GRALLOC_USAGE_HW_VIDEO_ENCODER) == 0) {
        int asked = usage | GRALLOC_USAGE_HW_VIDEO_ENCODER;

        if (tracing()) {
            ALOGI("asking for cacheable: %dx%d usage %#x -> %#x", w, h, usage,
                  asked);
        }

        usage = asked;
    }

    /* [mocha 2026-12-08 video decoders output no picture] The vendor never actually
     * hands out HAL_PIXEL_FORMAT_YCbCr_420_888: gralloc.tegra.so refuses it at
     * allocation or, when it does come back, NvGrLock_ycbcr() rejects it with
     * "Attempting to lock buffer with format 0x100" and the plane pointers stay
     * NULL. YV12 (0x23) is the only YUV format the vendor implements properly and
     * it is what every software consumer already receives (see the retry path at
     * the bottom of this function, and the software decoder thumbnail path).
     *
     * A hardware-accelerated producer (the Codec2 output surface, usage with
     * HW_TEXTURE / HW_COMPOSER / HW_RENDER) used to skip both the BLOB path and
     * the YV12 retry, so it kept the raw 420_888 request: the decoder ran fine -
     * C2AllocatorGralloc logged a valid layout and C2BqBuffer kept dequeuing - but
     * nothing could ever read the frame, which is exactly the black picture every
     * video player shows. Ask for YV12 up front for those too and keep the
     * GraphicBuffer metadata consistent with what was really allocated.
     */
    int allocFormat = format;
    if (format == HAL_PIXEL_FORMAT_YCbCr_420_888) {
        allocFormat = HAL_PIXEL_FORMAT_YV12;
    }

    /* [mocha 2026-12-14] Buffers the display controller scans out must be
     * pitch-linear.
     *
     * The GPU renders SurfaceFlinger's client target into whatever layout the
     * allocator picks, and for a buffer whose usage names the GPU
     * (HW_RENDER / HW_TEXTURE) that is the block-linear GOB layout. The
     * display controller scans it as pitch - its window descriptor carries no
     * layout flag this path sets - so it walks the tile bytes in row order and
     * the panel shows the launcher as diagonal stripes while the screenshot of
     * the same buffer is perfect.
     *
     * Clearing the GPU hints for the allocator's decision gives a linear
     * buffer. The GPU renders into linear memory without complaint - it is the
     * allocator's layout decision that changes, not the buffer's reachability
     * - and the controller reads what was drawn. */
    if (usage & (GRALLOC_USAGE_HW_FB | GRALLOC_USAGE_HW_COMPOSER)) {
        usage &= ~(GRALLOC_USAGE_HW_RENDER | GRALLOC_USAGE_HW_TEXTURE);
    }

    /* [mocha 2026-12-14] The display controller walks frame memory in line
     * order; a block-linear surface arrives as diagonal stripes. The client
     * target is handed here by SurfaceFlinger with the composer's consumer
     * bits, and the vendor allocator tiles a buffer unless the request says
     * otherwise - so strip the GPU-layout hints off every request that names
     * the compositor as its consumer. Linear memory renders fine; the stripes
     * do not survive it. */
    if (usage & GRALLOC_USAGE_HW_COMPOSER) {
        int linear_usage =
            (usage & ~(GRALLOC_USAGE_HW_RENDER | GRALLOC_USAGE_HW_TEXTURE)) |
            GRALLOC_USAGE_SW_WRITE_RARELY;
        int lresult = gVendorAlloc(dev, w, h, allocFormat, linear_usage,
                                   handle, stride);
        if (lresult == 0)
            return 0;
        /* The linear request was refused; fall through to the caller's own
         * path rather than inventing an error. */
    }

    int result = gVendorAlloc(dev, w, h, allocFormat, usage, handle, stride);

    if (result == 0 && handle != nullptr && *handle != nullptr && stride != nullptr && *stride > 0) {
        remember_stride(*handle, static_cast<uint32_t>(*stride));
    }

    if (tracing()) {
        ALOGI("alloc %dx%d format %#x -> %#x usage %#x -> %d, stride %d", w, h,
              format, allocFormat, usage, result,
              (result == 0 && stride != NULL) ? *stride : -1);
    }

    /* [2026-11-22 recording chroma stripes] A YUV buffer only touched by the CPU
     * (MediaRecorder's CameraSource queue, usage with SW bits only) must not use the
     * vendor YV12: the vendor unlock blit rearranges the data according to its own
     * real layout, so anything written in another layout is scrambled on unlock
     * (encoded chroma shifted per row, green/black stripes). Allocate BLOB linear
     * memory instead and reinterpret it as YV12 in this shim: the layout is ours
     * (ystride=w, cstride=w/2, V@w*h, U@w*h+(w/2)(h/2)), there is no blit, and the
     * writer (camera HAL) and reader (software encoder) both go through the
     * lock_ycbcr view below, so the two ends agree. Allocations with GPU/display bits
     * (decoder output and such) do not take this path and still go to the vendor. */
    bool cpuOnlyYuv = (format == HAL_PIXEL_FORMAT_YCbCr_420_888) &&
                      (usage & GRALLOC_USAGE_SW_READ_MASK) &&
                      !(usage & (GRALLOC_USAGE_HW_TEXTURE |
                                 GRALLOC_USAGE_HW_RENDER |
                                 GRALLOC_USAGE_HW_COMPOSER |
                                 GRALLOC_USAGE_HW_VIDEO_ENCODER));

    if (cpuOnlyYuv) {
        size_t total = static_cast<size_t>(w) * h
                     + static_cast<size_t>(w >> 1) * (h >> 1) * 2;
        int blobUsage = GRALLOC_USAGE_SW_READ_OFTEN | GRALLOC_USAGE_SW_WRITE_OFTEN;
        int blobStride = 0;

        int bret = gVendorAlloc(dev, static_cast<int>(total), 1,
                                HAL_PIXEL_FORMAT_BLOB, blobUsage, handle,
                                &blobStride);

        ALOGI("YCbCr_420_888 %dx%d usage %#x -> BLOB-reinterpreted as YV12 "
              "(%zu bytes): %d", w, h, usage, total, bret);

        if (bret == 0) {
            if (stride != NULL) *stride = w;
            return 0;
        }
        /* If the BLOB allocation fails, fall through to the YV12 retry below. */
    }

    /* [2026-11-22 recording 0 frames] The encoder stream (YCbCr_420_888, with
     * HW_VIDEO_ENCODER already stripped by the HAL) is also refused with EINVAL at
     * allocation. That kind of refusal means "give me a software access bit" - relax
     * for both YV12 and YCbCr: if no SW read bit is set yet, add SW_READ_RARELY and
     * retry (the same works when SW_WRITE is already set). */
    if (result == 0 || format != HAL_PIXEL_FORMAT_YCbCr_420_888) {
        return result;
    }

    if (!(usage & GRALLOC_USAGE_SW_READ_MASK)) {
        /* The no-SW-bit case (C2BqBuffer probing and such): what the vendor refuses is
         * "not a single software bit", and adding SW_READ_RARELY gets through. */
        int retried = usage | GRALLOC_USAGE_SW_READ_RARELY;

        int second = gVendorAlloc(dev, w, h, format, retried, handle, stride);

        ALOGI("YCbCr_420_888 %dx%d refused for usage %#x, asked again with a "
              "software read: %d", w, h, usage, second);

        if (second == 0) {
            return 0;
        }

        if (second == result) {
            return result;
        }
    }

    /* [2026-11-22 recording] YCbCr_420_888 with SW_READ_OFTEN is refused by the
     * vendor with -ENOMEM (NO_RESOURCES): the gate (3516/35bc) is "YCbCr_420_888 may
     * never carry a software access bit". That blocks MediaRecorder's
     * StageFright-CameraSource queue (usage 0x3 = SW_READ_OFTEN): the allocation
     * fails, the video track stays at 0 frames and stopping reports -1007, the file
     * is deleted, which the user sees as "recording will not save / it just exits".
     * YV12 is the only YUV format the vendor allows with software bits (the software
     * decoder thumbnail path uses it all the time). Re-request the same parameters as
     * YV12: both the writer (camera HAL) and reader (software encoder) use
     * lock_ycbcr / lock() plane layouts and get the vendor's real YV12, so they
     * agree. The format stays 35 in the GraphicBuffer metadata, which is fine because
     * neither side trusts that field. */
    {
        int yv12 = gVendorAlloc(dev, w, h, HAL_PIXEL_FORMAT_YV12, usage, handle,
                                stride);

        ALOGI("YCbCr_420_888 %dx%d refused for usage %#x, allocated as YV12 "
              "instead: %d", w, h, usage, yv12);

        return yv12;
    }
}

/*
 * What a lock hands back, when the trace is on. The pitch named here is not
 * the one the allocation reported: this vendor keeps a second, pitch linear
 * copy for software access and locks give that one's stride, while alloc
 * gives the block linear original's. A reader that believes one number while
 * the writer used the other gets a picture that slides a little further wrong
 * with every row, so both are worth seeing side by side.
 */
static void trace_lock(const char *what, int w, int h, int usage,
                       const struct android_ycbcr *ycbcr, int result) {
    if (!tracing()) {
        return;
    }

    if (result != 0 || ycbcr == NULL || ycbcr->y == NULL) {
        ALOGI("%s %dx%d usage %#x -> %d", what, w, h, usage, result);
        return;
    }

    const char *y = static_cast<const char *>(ycbcr->y);

    ALOGI("%s %dx%d usage %#x -> ystride %zu cstride %zu step %zu "
          "cb%+ld cr%+ld", what, w, h, usage, ycbcr->ystride, ycbcr->cstride,
          ycbcr->chroma_step,
          (long)(static_cast<const char *>(ycbcr->cb) - y),
          (long)(static_cast<const char *>(ycbcr->cr) - y));
}


/*
 * Synthesize an android_ycbcr for a buffer the vendor refuses to lock_ycbcr.
 * Applies to two populations: BLOB-reinterpreted CPU-only YUV staging buffers
 * (the recording queue -- our own YV12 layout, no shadow blit involved), and
 * vendor YV12 allocations whose lockYCbCr the blob blanket-refuses. Both are
 * pitch linear: ystride = w, chroma stride = w/2, V plane then U plane
 * (YV12 order). The caller only ever reads what another shim user wrote
 * through the same view, so the view is the layout.
 */
static int synthesize_ycbcr(const gralloc_module_t *module,
                            buffer_handle_t handle, int usage, int l, int t,
                            int w, int h, struct android_ycbcr *ycbcr) {
    void *vaddr = NULL;

    if (gVendorLock == NULL) {
        return -ENOSYS;
    }

    int result = gVendorLock(module, handle, usage, l, t, w, h, &vaddr);

    if (result != 0 || vaddr == NULL) {
        return result;
    }

    uint8_t *yBase = static_cast<uint8_t *>(vaddr);

    /* [mocha 2026-12-10] Answer w, as this always did.
     *
     * Reporting the real allocation pitch here was tried while chasing the
     * banded decoded frames, and it fixed those - but it broke the camera, which
     * is the other consumer of this view: lock_ycbcr is how the HAL writes its
     * capture and encoder buffers, and it lays them out as Y/V/U at w*h. Handing
     * it 1920 for a 1280-wide buffer wrote every row past the end of the plane
     * and stills came back black. The decode path does not need this anymore:
     * C2AllocatorGralloc takes the allocation stride from the mapper's stride
     * field and RenderEngine reads with desc.stride, so both ends agree without
     * this view having to lie about the pitch. */
    (void)recalled_stride;

    memset(ycbcr, 0, sizeof(*ycbcr));
    ycbcr->y = yBase;
    ycbcr->ystride = static_cast<size_t>(w);
    ycbcr->cr = yBase + static_cast<size_t>(w) * h;
    ycbcr->cb = yBase + static_cast<size_t>(w) * h
              + static_cast<size_t>(w >> 1) * (h >> 1);
    ycbcr->cstride = static_cast<size_t>(w >> 1);
    ycbcr->chroma_step = 1;

    return 0;
}

static int tegra_lock_ycbcr(const gralloc_module_t *module,
                            buffer_handle_t handle, int usage, int l, int t,
                            int w, int h, struct android_ycbcr *ycbcr) {
    int result = gVendorLockYCbCr(module, handle, usage, l, t, w, h, ycbcr);

    if (result != 0) {
        /* The vendor's lockYCbCr always returns -ENOSYS for YCbCr_420_888/YV12: fall
         * back to a plain lock and synthesise the view with the linear layout described
         * in the synthesize_ycbcr comment. */
        int syn = synthesize_ycbcr(module, handle, usage, l, t, w, h, ycbcr);

        if (tracing()) {
            ALOGI("lock_ycbcr %dx%d usage %#x -> vendor %d, synthesized %d",
                  w, h, usage, result, syn);
        }

        result = syn;
    }

    trace_lock("lock_ycbcr", w, h, usage, ycbcr, result);

    return result;
}

static int tegra_lock_async_ycbcr(const gralloc_module_t *module,
                                  buffer_handle_t handle, int usage, int l,
                                  int t, int w, int h,
                                  struct android_ycbcr *ycbcr, int fence) {
    int before = tracing() ? fd_probe_count() : 0;
    int result = gVendorLockAsyncYCbCr(module, handle, usage, l, t, w, h, ycbcr,
                                       fence);
    fd_probe("lockAsync_ycbcr", before, tracing() ? fd_probe_count() : before);

    if (result != 0) {
        /* Same as tegra_lock_ycbcr: synthesise a linear YV12 view when the vendor
         * refuses. The fence belongs to the caller and a plain lock leaves it alone. */
        int syn = synthesize_ycbcr(module, handle, usage, l, t, w, h, ycbcr);

        if (tracing()) {
            ALOGI("lockAsync_ycbcr %dx%d usage %#x -> vendor %d, synthesized %d",
                  w, h, usage, result, syn);
        }

        result = syn;
    }

    trace_lock("lockAsync_ycbcr", w, h, usage, ycbcr, result);

    return result;
}

/*
 * An unlock that is finished when it returns.
 *
 * The blob's unlockAsync does not complete the work an unlock owes a buffer the
 * processor has written. It starts it -- a cache sync for the device, and when
 * the buffer has a pitch linear shadow for software access, a 2D blit from the
 * shadow into the real surface -- and hands back a fence that signals when that
 * is done. The passthrough mapper takes this form whenever the module offers
 * it, which this one does (module_api_version 0x0003), and passes the fence up
 * to IMapper::unlock.
 *
 * Whether anything then waits is up to the caller. libui does:
 * GraphicBufferMapper::unlock sync_waits on it before returning. Codec2 does
 * not: C2AllocationGralloc::unmap drops the fence where AOSP left a TODO, and
 * nothing further down waits either. So a software decoder's frame could reach
 * a reader in another process before the unlock behind it had landed, and on
 * this board that is what video thumbnails were made of -- a 2560x1440 clip
 * with about a quarter of the picture showing whatever the block had held
 * before, a different quarter on every run, and never a clip of 1280x720 or
 * less. Waiting for the fence made every frame whole, run after run.
 *
 * Waiting here instead of in Codec2 makes the unlock complete for every
 * caller, including ones that have not been found yet, and leaves AOSP as it
 * is. The price falls on callers that meant to pass the fence on rather than
 * wait -- a software-rendered Surface hands it to queueBuffer -- which now wait
 * on the processor instead.
 *
 * It is real work, not a formality. Measured over 480 unlocks from software
 * decoders building gallery thumbnails: median 4 ms, 90th percentile 16 ms,
 * longest 17.4 ms, none near the timeout. All of them were in media.swcodec,
 * which is where Codec2's own wait used to be, so that path pays what it paid
 * before; no other process met a fence during the measurement.
 *
 * A fence that does not signal in time is handed on as it is, not reported as
 * done: better a caller that waits on it than one told the buffer is ready.
 */
static const int kUnlockWaitMs = 1000;

static int64_t now_us() {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000000 + ts.tv_nsec / 1000;
}

static int tegra_unlock_async(const gralloc_module_t *module,
                              buffer_handle_t handle, int *fenceFd) {
    int before = tracing() ? fd_probe_count() : 0;
    int fence = -1;
    int result = gVendorUnlockAsync(module, handle, &fence);
    fd_probe("unlockAsync", before, tracing() ? fd_probe_count() : before);

    if (fence >= 0) {
        int64_t start = tracing() ? now_us() : 0;

        if (sync_wait(fence, kUnlockWaitMs) == 0) {
            close(fence);
            fence = -1;

            if (tracing()) {
                ALOGI("unlock fence signalled after %lld us",
                      (long long)(now_us() - start));
            }
        } else {
            ALOGW("unlock fence not signalled in %d ms, handing it on",
                  kUnlockWaitMs);
        }
    }

    if (fenceFd != NULL) {
        *fenceFd = fence;
    } else if (fence >= 0) {
        close(fence);
    }

    return result;
}

/* [2026-11-23 rollback] plain unlock was once routed to unlockAsync (wait for and
 * close the fence) to plug the fd leak, but SF takes plain unlock every frame: the
 * path blocked for up to 1 s, fences were closed before completing, composition broke
 * and the composer entered a crash loop (the boot animation restarted over and over).
 * Back to a direct pass-through of the vendor's synchronous unlock, keeping only the
 * fd counting probe; the leak has to be found elsewhere. */
static int tegra_unlock(const gralloc_module_t *module,
                        buffer_handle_t handle) {
    int before = tracing() ? fd_probe_count() : 0;
    int result = gVendorUnlock(module, handle);
    fd_probe("unlock", before, tracing() ? fd_probe_count() : before);
    return result;
}

static int tegra_lock_async(const gralloc_module_t *module,
                            buffer_handle_t handle, int usage, int l, int t,
                            int w, int h, void **vaddr, int fenceFd) {
    int before = tracing() ? fd_probe_count() : 0;
    int result = gVendorLockAsync(module, handle, usage, l, t, w, h, vaddr,
                                  fenceFd);
    fd_probe("lockAsync", before, tracing() ? fd_probe_count() : before);
    return result;
}

static int tegra_open(const hw_module_t *module, const char *name,
                      hw_device_t **device) {
    if (gVendorOpen == NULL) {
        ALOGE("no vendor module to open");
        return -ENODEV;
    }

    ALOGI("tegra_open: name=%s pid=%d", name ? name : "(null)", getpid());

    /*
     * The module handed on is ours, which is the copy every caller has, so the
     * blob keeps its state in the one object that is in use.
     */
    int rc = gVendorOpen(module, name, device);
    if (rc != 0) {
        return rc;
    }

    /*
     * The same open also hands out the framebuffer device, which has no
     * allocator in it and is passed through untouched.
     */
    if (strcmp(name, GRALLOC_HARDWARE_GPU0) != 0) {
        return 0;
    }

    alloc_device_t *allocator = reinterpret_cast<alloc_device_t *>(*device);

    /*
     * A second open may hand back the same device, already replaced. Reading
     * the pointer then would save our own function as the vendor's and the
     * next allocation would call itself, so the replacement is made once.
     */
    if (allocator->alloc == tegra_alloc) {
        return 0;
    }

    gVendorAlloc = allocator->alloc;
    allocator->alloc = tegra_alloc;

    return 0;
}

static struct hw_module_methods_t tegra_module_methods = {
    .open = tegra_open,
};

__attribute__((constructor)) static void tegra_take_vendor_module() {
    void *handle = dlopen(kVendorPath, RTLD_NOW | RTLD_LOCAL);

    if (handle == NULL) {
        ALOGE("cannot open %s: %s", kVendorPath, dlerror());
        return;
    }

    const struct NvGrModule *vendor = reinterpret_cast<const struct NvGrModule *>(
            dlsym(handle, HAL_MODULE_INFO_SYM_AS_STR));

    if (vendor == NULL) {
        ALOGE("%s carries no " HAL_MODULE_INFO_SYM_AS_STR, kVendorPath);
        return;
    }

    if (vendor->base.common.tag != HARDWARE_MODULE_TAG ||
        vendor->base.common.methods == NULL ||
        vendor->base.common.methods->open == NULL) {
        ALOGE("%s is not a hardware module we can stand in front of",
              kVendorPath);
        return;
    }

    memcpy(&HAL_MODULE_INFO_SYM, vendor, kVendorModuleSize);

    gVendorOpen = HAL_MODULE_INFO_SYM.base.common.methods->open;
    HAL_MODULE_INFO_SYM.base.common.methods = &tegra_module_methods;

    /*
     * The lock is taken over only to say what it returned, and only when the
     * vendor has one to call. A null stays null: a caller checks for it.
     */
    if (HAL_MODULE_INFO_SYM.base.lock != NULL) {
        /* synthesize_ycbcr relies on it: fall back to a plain lock when the vendor refuses lock_ycbcr. */
        gVendorLock = HAL_MODULE_INFO_SYM.base.lock;
    }

    if (HAL_MODULE_INFO_SYM.base.lock_ycbcr != NULL) {
        gVendorLockYCbCr = HAL_MODULE_INFO_SYM.base.lock_ycbcr;
        HAL_MODULE_INFO_SYM.base.lock_ycbcr = tegra_lock_ycbcr;
    }

    /*
     * The passthrough mapper reaches for the asynchronous form first, so the
     * plain one is never called and tracing it alone says nothing.
     */
    if (HAL_MODULE_INFO_SYM.base.lockAsync_ycbcr != NULL) {
        gVendorLockAsyncYCbCr = HAL_MODULE_INFO_SYM.base.lockAsync_ycbcr;
        HAL_MODULE_INFO_SYM.base.lockAsync_ycbcr = tegra_lock_async_ycbcr;
    }

    /*
     * Only the asynchronous unlock is taken over: it is the one the mapper
     * calls, and the plain one does not hand a fence out to be lost.
     */
    if (HAL_MODULE_INFO_SYM.base.unlockAsync != NULL) {
        gVendorUnlockAsync = HAL_MODULE_INFO_SYM.base.unlockAsync;
        HAL_MODULE_INFO_SYM.base.unlockAsync = tegra_unlock_async;
    }

    if (HAL_MODULE_INFO_SYM.base.unlock != NULL) {
        gVendorUnlock = HAL_MODULE_INFO_SYM.base.unlock;
        HAL_MODULE_INFO_SYM.base.unlock = tegra_unlock;
    }

    if (HAL_MODULE_INFO_SYM.base.lockAsync != NULL) {
        gVendorLockAsync = HAL_MODULE_INFO_SYM.base.lockAsync;
        HAL_MODULE_INFO_SYM.base.lockAsync = tegra_lock_async;
    }
}

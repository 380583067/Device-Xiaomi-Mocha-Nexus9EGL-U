/*
 * Copyright (C) 2026 The LineageOS Project
 * SPDX-License-Identifier: Apache-2.0
 */

#include <dlfcn.h>
#include <inttypes.h>
#include <stdio.h>
#include <sys/stat.h>

#include <hardware/gralloc.h>

// Keep several buffers alive together so their dma-buf identities can be
// compared. The public gralloc stride is in pixels; the raw vendor surface
// descriptor is printed without guessing its private ABI or layout.
int main() {
    const hw_module_t *module = nullptr;
    int ret = hw_get_module(GRALLOC_HARDWARE_MODULE_ID, &module);
    if (ret != 0) {
        fprintf(stderr, "hw_get_module: %d\n", ret);
        return 1;
    }
    alloc_device_t *allocator = nullptr;
    ret = gralloc_open(module, &allocator);
    if (ret != 0) {
        fprintf(stderr, "gralloc_open: %d\n", ret);
        return 1;
    }
    void *library = dlopen("libnvgr.so", RTLD_NOW);
    if (library == nullptr) {
        fprintf(stderr, "libnvgr: %s\n", dlerror());
        gralloc_close(allocator);
        return 1;
    }
    auto get_surfaces = reinterpret_cast<void (*)(buffer_handle_t, const void **, size_t *)>(
        dlsym(library, "nvgr_get_surfaces"));
    auto get_memfd = reinterpret_cast<int (*)(buffer_handle_t)>(
        dlsym(library, "nvgr_get_memfd"));
    if (get_surfaces == nullptr || get_memfd == nullptr) {
        fprintf(stderr, "libnvgr accessors unavailable\n");
        dlclose(library);
        gralloc_close(allocator);
        return 1;
    }
    constexpr int usages[] = {
        GRALLOC_USAGE_HW_RENDER | GRALLOC_USAGE_HW_COMPOSER | GRALLOC_USAGE_HW_FB,
        GRALLOC_USAGE_HW_RENDER | GRALLOC_USAGE_HW_COMPOSER | GRALLOC_USAGE_HW_TEXTURE,
        GRALLOC_USAGE_HW_RENDER | GRALLOC_USAGE_HW_TEXTURE,
        GRALLOC_USAGE_SW_WRITE_OFTEN | GRALLOC_USAGE_SW_READ_OFTEN,
    };
    buffer_handle_t handles[4] = {};
    int failures = 0;
    for (size_t i = 0; i < 4; ++i) {
        int stride = 0;
        ret = allocator->alloc(allocator, 1536, 2048, HAL_PIXEL_FORMAT_RGBA_8888,
                               usages[i], &handles[i], &stride);
        printf("allocation[%zu] usage=%#x result=%d stride_pixels=%d\n",
               i, usages[i], ret, stride);
        if (ret != 0) {
            ++failures;
            continue;
        }
        printf("handle=%p fds=%d ints=%d\n", handles[i], handles[i]->numFds,
               handles[i]->numInts);
        for (int f = 0; f < handles[i]->numFds; ++f) {
            struct stat sb = {};
            const int fd = handles[i]->data[f];
            const int result = fstat(fd, &sb);
            printf("fd[%d]=%d fstat=%d dev=%ju ino=%ju size=%jd\n", f, fd,
                   result, static_cast<uintmax_t>(sb.st_dev),
                   static_cast<uintmax_t>(sb.st_ino), static_cast<intmax_t>(sb.st_size));
        }
        const void *surfaces = nullptr;
        size_t count = 0;
        get_surfaces(handles[i], &surfaces, &count);
        printf("memfd=%d surfaces=%p count=%zu\n", get_memfd(handles[i]), surfaces, count);
        if (surfaces == nullptr || count == 0) {
            ++failures;
            continue;
        }
        const auto *words = static_cast<const uint32_t *>(surfaces);
        for (size_t w = 0; w < 20; ++w)
            printf("  w%02zu=%08" PRIx32 " (%" PRIu32 ")\n", w, words[w], words[w]);
    }
    for (buffer_handle_t handle : handles)
        if (handle != nullptr)
            allocator->free(allocator, handle);
    dlclose(library);
    gralloc_close(allocator);
    return failures == 0 ? 0 : 1;
}

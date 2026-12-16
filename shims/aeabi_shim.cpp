/* [mocha 2026-12-15] The legacy float helpers the 2014 blobs call, exported
 * again.
 *
 * The vendor blobs were built against the bionic of their era, whose libm
 * exported the __aeabi_* soft-float helpers. On this platform those names are
 * resolvable for some libraries and not for others - the video plugin's
 * libcuda.so fails its relocations with "cannot locate symbol __aeabi_d2lz"
 * even though a dlsym in the same process finds it, which is the linker's
 * namespace isolation, not a missing file. Patching libaeabi_shim.so into the
 * blob's DT_NEEDED puts these definitions in its own dependency closure, where
 * the resolution always looks, and that is what makes the load succeed.
 *
 * The calling convention is the AAPCS base standard - doubles in r0:r1,
 * floats in r0 - which is what this platform's softfp build produces for
 * plain C signatures, so the implementations are ordinary arithmetic. The
 * saturating conversions match what compiler-rt does for out-of-range values.
 *
 * __aeabi_atexit and the integer intrinsics (__aeabi_idiv, __aeabi_llsl and
 * friends) are deliberately not defined here: bionic's libc exports them and
 * the blobs resolve them fine; __aeabi_atexit in particular has
 * runtime-specific behaviour that a stub would break. */
#include <stdint.h>

extern "C" {

/* ---- double arithmetic ---- */
double __aeabi_dadd(double a, double b) { return a + b; }
double __aeabi_dsub(double a, double b) { return a - b; }
double __aeabi_dmul(double a, double b) { return a * b; }
double __aeabi_ddiv(double a, double b) { return a / b; }

/* ---- float arithmetic ---- */
float __aeabi_fadd(float a, float b) { return a + b; }
float __aeabi_fsub(float a, float b) { return a - b; }
float __aeabi_fmul(float a, float b) { return a * b; }
float __aeabi_fdiv(float a, float b) { return a / b; }

/* ---- comparisons (0 = false, 1 = true) ---- */
int __aeabi_dcmpeq(double a, double b) { return a == b; }
int __aeabi_dcmpge(double a, double b) { return a >= b; }
int __aeabi_dcmpgt(double a, double b) { return a > b; }
int __aeabi_dcmple(double a, double b) { return a <= b; }
int __aeabi_dcmplt(double a, double b) { return a < b; }
int __aeabi_dcmpun(double a, double b) { return a != a || b != b; }

int __aeabi_fcmpeq(float a, float b) { return a == b; }
int __aeabi_fcmpge(float a, float b) { return a >= b; }
int __aeabi_fcmpgt(float a, float b) { return a > b; }
int __aeabi_fcmple(float a, float b) { return a <= b; }
int __aeabi_fcmplt(float a, float b) { return a < b; }
int __aeabi_fcmpun(float a, float b) { return a != a || b != b; }

/* ---- conversions to integer, saturating ---- */
static int64_t sat_d2lz(double v) {
    if (v >= 9223372036854775807.0) return INT64_MAX;
    if (v <= -9223372036854775808.0) return INT64_MIN;
    return static_cast<int64_t>(v);
}
static uint64_t sat_d2ulz(double v) {
    if (v >= 18446744073709551615.0) return UINT64_MAX;
    if (v <= 0.0) return 0;
    return static_cast<uint64_t>(v);
}
static int32_t sat_d2iz(double v) {
    if (v >= 2147483647.0) return INT32_MAX;
    if (v <= -2147483648.0) return INT32_MIN;
    return static_cast<int32_t>(v);
}
static uint32_t sat_d2uiz(double v) {
    if (v >= 4294967295.0) return UINT32_MAX;
    if (v <= 0.0) return 0;
    return static_cast<uint32_t>(v);
}
static int64_t sat_f2lz(float v) {
    if (v >= 9223372036854775807.0f) return INT64_MAX;
    if (v <= -9223372036854775808.0f) return INT64_MIN;
    return static_cast<int64_t>(v);
}
static uint64_t sat_f2ulz(float v) {
    if (v >= 18446744073709551615.0f) return UINT64_MAX;
    if (v <= 0.0f) return 0;
    return static_cast<uint64_t>(v);
}
static int32_t sat_f2iz(float v) {
    if (v >= 2147483647.0f) return INT32_MAX;
    if (v <= -2147483648.0f) return INT32_MIN;
    return static_cast<int32_t>(v);
}
static uint32_t sat_f2uiz(float v) {
    if (v >= 4294967295.0f) return UINT32_MAX;
    if (v <= 0.0f) return 0;
    return static_cast<uint32_t>(v);
}

int64_t __aeabi_d2lz(double v) { return sat_d2lz(v); }
uint64_t __aeabi_d2ulz(double v) { return sat_d2ulz(v); }
int32_t __aeabi_d2iz(double v) { return sat_d2iz(v); }
uint32_t __aeabi_d2uiz(double v) { return sat_d2uiz(v); }
int64_t __aeabi_f2lz(float v) { return sat_f2lz(v); }
uint64_t __aeabi_f2ulz(float v) { return sat_f2ulz(v); }
int32_t __aeabi_f2iz(float v) { return sat_f2iz(v); }
uint32_t __aeabi_f2uiz(float v) { return sat_f2uiz(v); }

/* ---- conversions to floating point ---- */
double __aeabi_i2d(int32_t v) { return static_cast<double>(v); }
double __aeabi_ui2d(uint32_t v) { return static_cast<double>(v); }
double __aeabi_l2d(int64_t v) { return static_cast<double>(v); }
double __aeabi_ul2d(uint64_t v) { return static_cast<double>(v); }
float __aeabi_i2f(int32_t v) { return static_cast<float>(v); }
float __aeabi_ui2f(uint32_t v) { return static_cast<float>(v); }
float __aeabi_ul2f(uint64_t v) { return static_cast<float>(v); }
double __aeabi_f2d(float v) { return static_cast<double>(v); }
float __aeabi_d2f(double v) { return static_cast<float>(v); }

} /* extern "C" */

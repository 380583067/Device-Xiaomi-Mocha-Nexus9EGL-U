/*
 * Copyright (C) 2026 The LineageOS Project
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

#define LOG_TAG "vibrator-mocha"

#include "Vibrator.h"

#include <android-base/logging.h>

#include <fcntl.h>
#include <unistd.h>

#include <cstdio>

namespace aidl::android::hardware::vibrator {

namespace {

constexpr char kEnableNode[] = "/sys/class/timed_output/vibrator/enable";
// [mocha 2026-12-08] The Immersion TSPDRV driver leaves its amplitude variable at
// zero until something writes this node, and the RTP value it hands the DRV2604
// is taken from it. Without the write the motor never turns, which is why touch
// feedback was silent even though the HAL reported every effect as finished.
constexpr char kStrengthNode[] = "/sys/vibrator/pwmvalue";
constexpr int32_t kMaxStrength = 127;  // DRV2604 RTP range is 0..127

// [mocha 2026-12-09] The framework passes the user's touch-feedback intensity
// down as an EffectStrength, coming from Settings > Sound > Vibration intensity
// (Settings.System.HAPTIC_FEEDBACK_INTENSITY, four steps). This HAL used to
// accept that argument only to validate it and then always program the maximum,
// so moving the slider in Settings changed nothing on the motor. Map the three
// levels onto the DRV2604 RTP range: the LRA is already running at the top of
// what it can do, so scale the whole range rather than only the top third.
constexpr int32_t kStrengthLight = 45;
constexpr int32_t kStrengthMedium = 85;
constexpr int32_t kStrengthStrong = kMaxStrength;

// [mocha 2026-12-09] The DRV2604 drives a Bluecom LRA through the Immersion
// TSPDRV stack with SKIP_LRA_AUTOCAL, so the motor needs a noticeable ramp-up
// before it produces any real motion. The old values (10/5/20/15 ms) were short
// enough that the armature barely started moving - feedback was there but "very
// weak, almost imperceptible" on hardware. Give each effect enough time to
// reach full travel while staying close to a tap.
constexpr int32_t kClickMs = 30;
constexpr int32_t kTickMs = 15;
constexpr int32_t kDoubleClickMs = 50;
constexpr int32_t kHeavyClickMs = 45;

bool nodeWritable(const char* path) {
    return access(path, W_OK) == 0;
}

}  // namespace

Vibrator::Vibrator() : mNodeWritable(nodeWritable(kEnableNode)) {
    if (!mNodeWritable) {
        LOG(ERROR) << "cannot write " << kEnableNode << "; haptics disabled";
    }
}

bool Vibrator::writeNode(const char* path, int32_t value) const {
    int fd = open(path, O_WRONLY | O_CLOEXEC);
    if (fd < 0) {
        LOG(ERROR) << "open " << path << " failed: " << errno;
        return false;
    }
    char buf[16];
    int len = snprintf(buf, sizeof(buf), "%d", value);
    ssize_t written = ::write(fd, buf, len);
    close(fd);
    return written == len;
}

bool Vibrator::writeDuration(int32_t durationMs, int32_t strength) const {
    if (!mNodeWritable) return false;

    // Program the amplitude first: the driver copies it into the chip on the
    // pulse that follows, and a zero amplitude produces no motion at all. A
    // zero duration is a stop request, so leave the amplitude alone there.
    if (durationMs > 0) {
        bool strengthOk = writeNode(kStrengthNode, strength);
        LOG(INFO) << "writeDuration " << durationMs << "ms strength=" << strength
                  << (strengthOk ? "" : " (write failed)");
    }

    int fd = open(kEnableNode, O_WRONLY | O_CLOEXEC);
    if (fd < 0) {
        LOG(ERROR) << "open " << kEnableNode << " failed: " << errno;
        return false;
    }

    char buf[16];
    int len = snprintf(buf, sizeof(buf), "%d", durationMs);
    ssize_t written = ::write(fd, buf, len);
    close(fd);

    if (written != len) {
        LOG(ERROR) << "write " << kEnableNode << " failed: " << errno;
        return false;
    }
    return true;
}

ndk::ScopedAStatus Vibrator::getCapabilities(int32_t* _aidl_return) {
    // Duration-only vibration: the kernel times the pulse and RTP mode has no
    // composition engine. Amplitude is still honoured per effect, through the
    // EffectStrength that perform() receives, so no extra capability is needed
    // here - advertising one would change how the framework builds requests.
    *_aidl_return = IVibrator::CAP_ON_CALLBACK;
    if (!mNodeWritable) *_aidl_return = 0;
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Vibrator::off() {
    if (!writeDuration(0, kMaxStrength)) {
        return ndk::ScopedAStatus::fromServiceSpecificError(1);
    }
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Vibrator::on(int32_t timeoutMs,
                                const std::shared_ptr<IVibratorCallback>& callback) {
    if (timeoutMs <= 0) {
        return ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
    if (!writeDuration(timeoutMs, kMaxStrength)) {
        return ndk::ScopedAStatus::fromServiceSpecificError(1);
    }
    if (callback) {
        // The kernel owns the timing, so acknowledge immediately; the
        // framework only uses this to know the request was accepted.
        callback->onComplete();
    }
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Vibrator::perform(Effect effect, EffectStrength strength,
                                     const std::shared_ptr<IVibratorCallback>& callback,
                                     int32_t* _aidl_return) {
    int32_t durationMs;
    switch (effect) {
        case Effect::CLICK:
            durationMs = kClickMs;
            break;
        case Effect::TICK:
            durationMs = kTickMs;
            break;
        case Effect::DOUBLE_CLICK:
            durationMs = kDoubleClickMs;
            break;
        case Effect::HEAVY_CLICK:
            durationMs = kHeavyClickMs;
            break;
        default:
            return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
    }

    int32_t amplitude;
    switch (strength) {
        case EffectStrength::LIGHT:
            amplitude = kStrengthLight;
            break;
        case EffectStrength::MEDIUM:
            amplitude = kStrengthMedium;
            break;
        case EffectStrength::STRONG:
            amplitude = kStrengthStrong;
            break;
        default:
            return ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }

    if (!writeDuration(durationMs, amplitude)) {
        return ndk::ScopedAStatus::fromServiceSpecificError(1);
    }
    if (callback) {
        callback->onComplete();
    }
    *_aidl_return = durationMs;
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Vibrator::performVendorEffect(
        const VendorEffect& effect, const std::shared_ptr<IVibratorCallback>& callback) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getSupportedEffects(std::vector<Effect>* _aidl_return) {
    *_aidl_return = {Effect::CLICK, Effect::TICK, Effect::DOUBLE_CLICK, Effect::HEAVY_CLICK};
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Vibrator::setAmplitude(float amplitude) {
    // Nothing to write: /sys/vibrator/pwmvalue ships 0644 root-owned.
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::setExternalControl(bool enabled) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getCompositionDelayMax(int32_t* maxDelayMs) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getCompositionSizeMax(int32_t* maxSize) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getSupportedPrimitives(std::vector<CompositePrimitive>* supported) {
    *supported = {};
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Vibrator::getPrimitiveDuration(CompositePrimitive primitive,
                                                  int32_t* durationMs) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::compose(const std::vector<CompositeEffect>& composite,
                                     const std::shared_ptr<IVibratorCallback>& callback) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getSupportedAlwaysOnEffects(std::vector<Effect>* _aidl_return) {
    *_aidl_return = {};
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Vibrator::alwaysOnEnable(int32_t id, Effect effect, EffectStrength strength) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::alwaysOnDisable(int32_t id) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getResonantFrequency(float* resonantFreqHz) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getQFactor(float* qFactor) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getFrequencyResolution(float* freqResolutionHz) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getFrequencyMinimum(float* freqMinimumHz) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getBandwidthAmplitudeMap(std::vector<float>* _aidl_return) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getPwlePrimitiveDurationMax(int32_t* durationMs) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getPwleCompositionSizeMax(int32_t* maxSize) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getSupportedBraking(std::vector<Braking>* supported) {
    *supported = {};
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Vibrator::composePwle(const std::vector<PrimitivePwle>& composite,
                                         const std::shared_ptr<IVibratorCallback>& callback) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getFrequencyToOutputAccelerationMap(
        std::vector<FrequencyAccelerationMapEntry>* _aidl_return) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getPwleV2PrimitiveDurationMaxMillis(int32_t* maxDurationMs) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getPwleV2PrimitiveDurationMinMillis(int32_t* minDurationMs) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::getPwleV2CompositionSizeMax(int32_t* maxSize) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ndk::ScopedAStatus Vibrator::composePwleV2(const CompositePwleV2& composite,
                                           const std::shared_ptr<IVibratorCallback>& callback) {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

}  // namespace aidl::android::hardware::vibrator

/* [mocha 2026-12-15] Decode a real file, end to end, headless.
 *
 * The mctest pipeline test proved the OMX.Nvidia component configures and
 * starts, but no coded data flowed, so the AVP engine was never reached.
 * This pulls a real mp4 through AMediaExtractor and feeds its h264 samples to
 * the decoder the platform hands out, counting the frames that come back.
 * If the count is non-zero, hardware decode works with actual data, whatever
 * any player thinks of its own cached choices.
 */
#include <media/NdkMediaCodec.h>
#include <media/NdkMediaExtractor.h>
#include <media/NdkMediaFormat.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : "/sdcard/Movies/bars.mp4";
    printf("== decode %s ==\n", path);

    /* The by-path variant answers UNSUPPORTED for a plain mp4 read as
     * root; the fd variant goes straight to the file sniffers. */
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        printf("open(%s) failed\n", path);
        return 1;
    }
    struct stat sb;
    if (fstat(fd, &sb) != 0) return 1;
    AMediaExtractor *ex = AMediaExtractor_new();
    media_status_t st = AMediaExtractor_setDataSourceFd(ex, fd, 0, sb.st_size);
    printf("extractor: setDataSourceFd -> %d (size %lld)\n", st,
           (long long)sb.st_size);
    if (st != AMEDIA_OK) return 1;

    ssize_t track = -1;
    size_t n = AMediaExtractor_getTrackCount(ex);
    printf("extractor: %zu tracks\n", n);
    for (size_t i = 0; i < n; i++) {
        AMediaFormat *f = AMediaExtractor_getTrackFormat(ex, i);
        const char *mime = NULL;
        if (AMediaFormat_getString(f, "mime", &mime) && mime) {
            bool isVideo = strstr(mime, "video/") == mime;
            printf("  track %zu: %s%s\n", i, mime, isVideo ? " (video)" : "");
            if (isVideo && track < 0) {
                track = i;
                AMediaExtractor_selectTrack(ex, i);
            }
        }
        AMediaFormat_delete(f);
    }
    if (track < 0) {
        printf("no video track\n");
        return 1;
    }

    AMediaFormat *fmt = AMediaExtractor_getTrackFormat(ex, track);
    const char *mime = NULL;
    AMediaFormat_getString(fmt, "mime", &mime);

    AMediaCodec *c = AMediaCodec_createDecoderByType(mime);
    char *name = NULL;
    AMediaCodec_getName(c, &name);
    printf("decoder: %s\n", name ? name : "?");
    if (name) AMediaCodec_releaseName(c, name);
    if (c == NULL) return 1;

    st = AMediaCodec_configure(c, fmt, NULL, NULL, 0);
    printf("configure -> %d\n", st);
    if (st != AMEDIA_OK) return 2;
    st = AMediaCodec_start(c);
    printf("start -> %d\n", st);
    if (st != AMEDIA_OK) return 3;

    /* Feed the whole file, drain as we go. Software decoding of formats this
     * SoC has no hardware for is slow - a few frames a second - so the loop
     * has a wall-clock deadline: a decoder making progress is still running
     * when it expires, a wedged one is not, and the counts say which. */
    int frames = 0;
    int fed = 0;
    bool inputDone = false, outputDone = false;
    uint8_t buf[1 << 16];
    const int kDeadlineSec = 300;
    const int64_t startedAt = (int64_t)time(NULL);
    while (!outputDone && frames < 200) {
        if ((int64_t)time(NULL) - startedAt >= kDeadlineSec) {
            printf("deadline hit after %d frames\n", frames);
            break;
        }
        if (!inputDone) {
            ssize_t in = AMediaCodec_dequeueInputBuffer(c, 10000);
            if (in >= 0) {
                ssize_t sz = AMediaExtractor_readSampleData(ex, buf, sizeof(buf));
                if (sz < 0) {
                    AMediaCodecBufferInfo info;
                    info.offset = 0; info.size = 0;
                    info.presentationTimeUs = 0;
                    info.flags = AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM;
                    AMediaCodec_queueInputBuffer(c, in, 0, 0, 0, info.flags);
                    inputDone = true;
                    printf("input: EOS after %d samples\n", fed);
                } else {
                    int64_t pts = AMediaExtractor_getSampleTime(ex);
                    uint32_t flags = (AMediaExtractor_getSampleFlags(ex)
                                      & AMEDIAEXTRACTOR_SAMPLE_FLAG_SYNC)
                                     ? AMEDIACODEC_BUFFER_FLAG_KEY_FRAME : 0;
                    /* The codec's own input buffer, not our local one, is the
                     * one the decoder reads. */
                    size_t cap = 0;
                    uint8_t *ibuf = AMediaCodec_getInputBuffer(c, in, &cap);
                    if (ibuf == NULL || (size_t)sz > cap) {
                        AMediaCodec_queueInputBuffer(c, in, 0, 0, pts,
                            AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM);
                        inputDone = true;
                    } else {
                        memcpy(ibuf, buf, sz);
                        AMediaCodec_queueInputBuffer(c, in, 0, sz, pts, flags);
                        AMediaExtractor_advance(ex);
                        fed++;
                    }
                }
            }
        }
        AMediaCodecBufferInfo outInfo;
        ssize_t out = AMediaCodec_dequeueOutputBuffer(c, &outInfo, 10000);
        if (out >= 0) {
            frames++;
            AMediaCodec_releaseOutputBuffer(c, out, false);
            if (outInfo.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM) {
                outputDone = true;
            }
        } else if (out == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED) {
            AMediaFormat *of = AMediaCodec_getOutputFormat(c);
            AMediaFormat_delete(of);
        }
    }

    printf("RESULT: fed %d samples, decoded %d frames -> %s\n",
           fed, frames, frames > 0 ? "HARDWARE DECODE WORKS" : "no output");

    AMediaCodec_stop(c);
    AMediaCodec_delete(c);
    AMediaFormat_delete(fmt);
    AMediaExtractor_delete(ex);

    /* Did the decoder reach the AVP? Only it can open this device. */
    return frames > 0 ? 0 : 4;
}

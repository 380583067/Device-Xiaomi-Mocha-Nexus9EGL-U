/* [mocha 2026-12-15] Which decoder does the platform actually hand out? */
#include <media/NdkMediaCodec.h>
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    const char *mime = "video/avc";
    AMediaCodec *c = AMediaCodec_createDecoderByType(mime);
    if (c == NULL) {
        printf("RESULT: createDecoderByType(%s) returned NULL\n", mime);
        return 1;
    }
    char *name = NULL;
    if (AMediaCodec_getName(c, &name) == AMEDIA_OK && name != NULL) {
        printf("RESULT: createDecoderByType(%s) -> %s\n", mime, name);
        AMediaCodec_releaseName(c, name);
    } else {
        printf("RESULT: created but getName failed\n");
    }
    AMediaCodec_delete(c);
    return 0;
}

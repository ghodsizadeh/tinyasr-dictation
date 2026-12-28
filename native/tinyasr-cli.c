// SPDX-License-Identifier: GPL-3.0-or-later
// Separate command-line adapter for the GPL-licensed TinyASR runtime.
#include <stdio.h>
#include <string.h>
#include "tinyasr.h"

static void drain(tinyasr_file *file) {
    const char *line;
    while ((line = tinyasr_file_next(file)) != NULL) puts(line);
}

int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "--version") == 0) {
        printf("pi-voice-tinyasr 1 (TinyASR API %u)\n", tinyasr_version());
        return 0;
    }
    if (argc != 4) {
        fputs("Usage: pi-voice-tinyasr MODEL.tzf VAD.onnx LANGUAGE < mono-16khz-f32le.pcm\n", stderr);
        return 2;
    }

    char error[512] = {0};
    tinyasr_models *model = tinyasr_load_file(argv[1], argv[2], error, sizeof error);
    if (!model) {
        fprintf(stderr, "%s\n", error);
        return 1;
    }
    tinyasr_set_threads(model, 4);
    tinyasr_file *file = tinyasr_file_new(model, argv[3], 0, error, sizeof error);
    if (!file) {
        fprintf(stderr, "%s\n", error);
        tinyasr_free(model);
        return 1;
    }

    // The wire format is little-endian IEEE float32, independent of host byte order.
    unsigned char bytes[16000 * 4];
    float samples[16000];
    size_t count;
    while ((count = fread(bytes, 1, sizeof bytes, stdin)) != 0) {
        if (count % 4 != 0) {
            fputs("Incomplete PCM sample\n", stderr);
            break;
        }
        for (size_t i = 0; i < count / 4; i++) {
            const unsigned char *p = bytes + i * 4;
            uint32_t bits = (uint32_t)p[0] | (uint32_t)p[1] << 8 |
                            (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
            memcpy(&samples[i], &bits, sizeof bits);
        }
        tinyasr_file_push(file, samples, count / 4);
        drain(file);
    }
    int failed = count != 0 || ferror(stdin);
    if (!failed) {
        tinyasr_file_finish(file);
        drain(file);
    }
    tinyasr_file_free(file);
    tinyasr_free(model);
    return failed ? 1 : 0;
}

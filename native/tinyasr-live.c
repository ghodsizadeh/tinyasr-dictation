// SPDX-License-Identifier: GPL-3.0-or-later
// Live adapter for the GPL-licensed TinyASR runtime. Reads mono 16 kHz f32le PCM on stdin and
// prints one JSON array of session events per line as soon as they are available.
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "tinyasr.h"

static void emit(const char *events) {
    if (events && strcmp(events, "[]") != 0) { puts(events); fflush(stdout); }
}

int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "--version") == 0) {
        printf("tinyasr-live 1 (TinyASR API %u)\n", tinyasr_version());
        return 0;
    }
    if (argc != 4) {
        fputs("Usage: tinyasr-live MODEL.tzf VAD.onnx LANGUAGE < mono-16khz-f32le.pcm\n", stderr);
        return 2;
    }
    char error[512] = {0};
    tinyasr_models *model = tinyasr_load_file(argv[1], argv[2], error, sizeof error);
    if (!model) { fprintf(stderr, "%s\n", error); return 1; }
    tinyasr_set_threads(model, 2);
    tinyasr_session *session = tinyasr_session_new(model, argv[3], NULL, 0, 0, error, sizeof error);
    if (!session) { fprintf(stderr, "%s\n", error); tinyasr_free(model); return 1; }

    // read() returns whatever has arrived, unlike fread(), which waits for a full buffer.
    float samples[4000]; // macOS is little-endian, like the wire format.
    size_t held = 0;
    ssize_t count;
    while ((count = read(STDIN_FILENO, (char *)samples + held, sizeof samples - held)) > 0) {
        held += (size_t)count;
        size_t whole = held / sizeof(float);
        if (whole == 0) continue;
        emit(tinyasr_session_push(session, samples, whole));
        size_t rest = held % sizeof(float);
        memmove(samples, (char *)samples + whole * sizeof(float), rest);
        held = rest;
    }
    if (count == 0) emit(tinyasr_session_finish(session));
    tinyasr_session_free(session);
    tinyasr_free(model);
    return count == 0 ? 0 : 1;
}

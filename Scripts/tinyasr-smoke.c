/* Standalone TinyASR smoke test used by CI. Reads 16-bit PCM WAV (finds the data chunk). */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include "tinyasr.h"

static int load_wav_f32(const char *path, float **out, size_t *n_out) {
    FILE *f = fopen(path, "rb");
    if (!f) return -1;
    unsigned char riff[12];
    if (fread(riff, 1, 12, f) != 12 || memcmp(riff, "RIFF", 4) != 0 || memcmp(riff + 8, "WAVE", 4) != 0) {
        fclose(f); return -1;
    }
    int have_fmt = 0, channels = 0, bits = 0, rate = 0;
    uint32_t data_bytes = 0;
    long data_pos = -1;
    while (!feof(f)) {
        unsigned char ch[8];
        if (fread(ch, 1, 8, f) != 8) break;
        uint32_t sz = ch[4] | (ch[5] << 8) | (ch[6] << 16) | (ch[7] << 24);
        if (memcmp(ch, "fmt ", 4) == 0) {
            unsigned char fmt[16];
            if (sz < 16 || fread(fmt, 1, 16, f) != 16) { fclose(f); return -1; }
            channels = fmt[2] | (fmt[3] << 8);
            rate = fmt[4] | (fmt[5] << 8) | (fmt[6] << 16) | (fmt[7] << 24);
            bits = fmt[14] | (fmt[15] << 8);
            if (sz > 16) fseek(f, (long)sz - 16, SEEK_CUR);
            have_fmt = 1;
        } else if (memcmp(ch, "data", 4) == 0) {
            data_bytes = sz;
            data_pos = ftell(f);
            break;
        } else {
            fseek(f, (long)sz + (sz & 1), SEEK_CUR);
        }
    }
    if (!have_fmt || data_pos < 0 || channels != 1 || bits != 16 || rate != 16000) {
        fprintf(stderr, "wav must be 16 kHz mono 16-bit PCM (got ch=%d bits=%d rate=%d)\n", channels, bits, rate);
        fclose(f); return -1;
    }
    size_t n = data_bytes / 2;
    int16_t *pcm = malloc(n * sizeof(int16_t));
    if (!pcm) { fclose(f); return -1; }
    if (fread(pcm, 2, n, f) != n) { free(pcm); fclose(f); return -1; }
    fclose(f);
    float *samples = malloc(n * sizeof(float));
    if (!samples) { free(pcm); return -1; }
    for (size_t i = 0; i < n; i++) samples[i] = pcm[i] / 32768.0f;
    free(pcm);
    *out = samples;
    *n_out = n;
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 4) {
        fprintf(stderr, "usage: %s model.tzf silero_vad.onnx audio.wav [lang]\n", argv[0]);
        return 2;
    }
    const char *lang = argc > 4 ? argv[4] : "ru";
    char err[512] = {0};
    tinyasr_models *m = tinyasr_load_file(argv[1], argv[2], err, sizeof err);
    if (!m) { fprintf(stderr, "load failed: %s\n", err); return 1; }
    tinyasr_set_threads(m, 4);

    float *pcm = NULL; size_t n = 0;
    if (load_wav_f32(argv[3], &pcm, &n) != 0) { fprintf(stderr, "wav read failed\n"); tinyasr_free(m); return 1; }

    tinyasr_file *file = tinyasr_file_new(m, lang, 4, err, sizeof err);
    if (!file) { fprintf(stderr, "file_new failed: %s\n", err); tinyasr_free(m); free(pcm); return 1; }
    tinyasr_file_set_context(file, "YapToText, TinyASR", NULL, NULL, 2.5f);

    int pieces = 0;
    const char *json;
    printf("transcript:");
    const size_t chunk = 1600;
    for (size_t off = 0; off < n; ) {
        size_t take = n - off < chunk ? n - off : chunk;
        tinyasr_file_push(file, pcm + off, take);
        off += take;
        while ((json = tinyasr_file_next(file)) != NULL) {
            printf(" %s", json);
            pieces++;
        }
    }
    tinyasr_file_finish(file);
    while ((json = tinyasr_file_next(file)) != NULL) {
        printf(" %s", json);
        pieces++;
    }
    printf("\n");
    tinyasr_file_free(file);
    tinyasr_free(m);
    free(pcm);
    if (pieces == 0) {
        fprintf(stderr, "smoke test produced no transcript pieces\n");
        return 1;
    }
    return 0;
}

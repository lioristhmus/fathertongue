#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <whisper.h>
#include <ggml-backend.h>

// The parent owns capture and segmentation. This process loads one model and
// exchanges length-prefixed PCM requests and UTF-8 replies over anonymous pipes.
static int reply(const char *text, uint32_t length) {
    return fwrite(&length, sizeof length, 1, stdout) == 1
        && fwrite(text, 1, length, stdout) == length && fflush(stdout) == 0;
}

// Only automatic dictation sends an extra two-byte code with each request.
// "--" scores the audio without decoding. Other codes transcribe in that
// language. Fixed-language dictation and video keep the original protocol.
static int score_languages(struct whisper_context *ctx, const float *samples, int frames, int threads) {
    const int count = whisper_lang_max_id() + 1;
    if (count <= 0 || count > 256) return 0;
    float scores[256];
    if (whisper_pcm_to_mel(ctx, samples, frames, threads) != 0
            || whisper_lang_auto_detect(ctx, 0, threads, scores) < 0) return 0;
    char result[8192];
    size_t used = 0;
    for (int i = 0; i < count; ++i) {
        const char *code = whisper_lang_str(i);
        if (!code) continue;
        int n = snprintf(result + used, sizeof result - used, "%s %.7g\n", code, scores[i]);
        if (n < 0 || (size_t)n >= sizeof result - used) return 0;
        used += n;
    }
    return reply(result, (uint32_t)used);
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    if (ggml_backend_dev_count() == 0) return 3;
    struct whisper_context *context = whisper_init_from_file_with_params(
        argv[1], whisper_context_default_params());
    if (!context) return 3;
    struct whisper_full_params options = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    const int automatic = strcmp(argv[2], "auto") == 0;
    if (automatic && !whisper_is_multilingual(context)) {
        whisper_free(context);
        return 3;
    }
    options.language = argv[2];
    options.n_threads = 4;
    options.no_context = true;
    options.no_timestamps = true;
    options.print_progress = false;
    options.print_realtime = false;
    options.print_timestamps = false;
    options.print_special = false;
    options.suppress_blank = true;
    options.temperature_inc = 0;

    static float samples[16000 * 9];
    static char text[16384];
    uint32_t frames;
    int status = 0;
    if (!reply("", 0)) status = 4;
    while (!status && fread(&frames, sizeof frames, 1, stdin) == 1) {
        char language[3] = {0};
        if (!frames || frames > sizeof samples / sizeof *samples
                || (automatic && fread(language, 1, 2, stdin) != 2)
                || fread(samples, sizeof *samples, frames, stdin) != frames) {
            status = 5;
            break;
        }
        if (automatic) {
            if (strcmp(language, "--") == 0) {
                if (!score_languages(context, samples, (int)frames, options.n_threads)) status = 6;
                continue;
            }
            if (whisper_lang_id(language) < 0) { status = 5; break; }
            options.language = language;
        }
        if (whisper_full(context, options, samples, (int)frames) != 0) {
            status = 6;
            break;
        }
        size_t used = 0;
        for (int i = 0; i < whisper_full_n_segments(context); i++) {
            const char *segment = whisper_full_get_segment_text(context, i);
            size_t count = strlen(segment);
            if (count > sizeof text - used) break;
            memcpy(text + used, segment, count);
            used += count;
        }
        if (!reply(text, (uint32_t)used)) status = 4;
    }
    whisper_free(context);
    return status;
}

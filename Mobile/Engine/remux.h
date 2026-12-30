// FFmpeg inside the app: iOS starts no helper programs. Takes the very commands the Mac app gives its ffmpeg and ffprobe, and understands only those.
#pragma once
#ifdef __cplusplus
extern "C" {
#endif
/// `out` stands for the program's standard output. Runs on the calling thread until it is done or `*stop` is no longer 0. Returns what the program would.
int remux_run(int argc, const char *const *argv, int out, const volatile int *stop);
int remux_probe(const char *source, int out, const volatile int *stop);
#ifdef __cplusplus
}
#endif

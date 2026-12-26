// C interface between the Swift app and the torrent engine.
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct { int state; /* 0 finding, 1 ready, 2 failed */ int peers, seeds; int64_t speed, held, peak, size, received, wasted; char name[512], error[256]; } StreamStatus;
/// Starts streaming one file of a torrent. Nothing is written to disk. `trackers` is newline-separated. file < 0 picks the largest video.
void *stream_open(const char *hash, const char *trackers, int file, int64_t capacity, const char *state_file);
/// Local address of the file (this Mac only), available at once; requests wait until data arrives.
int stream_port(void *s);
StreamStatus stream_status(void *s);
/// How much of each byte range is in memory: `bounds` has n + 1 positions, `out` gets n values from 0 to 1.
void stream_have(void *s, const int64_t *bounds, int n, float *out);
/// What will be fetched next, for the same ranges: 1 is being asked for right now, less is planned for later, 0 is already here or not wanted.
void stream_next(void *s, const int64_t *bounds, int n, float *out);
/// How many bytes would arrive uselessly before this position is reached: what is missing at the start of its piece.
int64_t stream_lead(void *s, int64_t pos);
/// The film jumps here now.
void stream_jump(void *s, int64_t pos);
/// Starts fetching a spot before anyone reads it (the user is dragging there). Negative clears it.
/// `length` 0 means a generous default.
void stream_hint(void *s, int64_t pos, int64_t length);
/// Copies what is in memory from `pos` on, without waiting or fetching. Returns how many bytes.
int64_t stream_read(void *s, int64_t pos, int64_t length, char *out);
/// How much of the film may be held from now on. A film that is only being got ready keeps little.
void stream_room(void *s, int64_t capacity);
void stream_close(void *s);
#ifdef __cplusplus
}
#endif

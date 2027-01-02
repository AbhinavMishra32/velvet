// C interface between the Swift app and the torrent engine.
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct { int state; /* 0 finding, 1 ready, 2 failed */ int peers, seeds, giving; /* giving: how many of them let us load from them right now */ int64_t speed, held, peak, size, received, wasted; char name[512], error[256]; } StreamStatus;
/// Starts streaming one file of a torrent. What has arrived is kept in the vault, if there is one. `trackers` is newline-separated. file < 0 picks the largest video.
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
/// How much of the film may be held from now on. 0: only find the people who share it and what is in it, and fetch nothing.
void stream_room(void *s, int64_t capacity);
/// Sends these four letters at this place of the file instead of what is there.
void stream_label(void *s, int64_t at, const char *word);
/// How many bytes in a row are here from this place on, in memory or on the disk.
int64_t stream_run(void *s, int64_t pos);
/// The same, but only what is on the disk and stays when this is closed.
int64_t stream_kept(void *s, int64_t pos);
/// 1 if everything that opens the film is here: its start, its end, and all of the index of an MP4.
int stream_opens(void *s);
/// Nobody watches yet: load this many bytes from `pos` on, further than usual if the disk has room. Negative `pos`: as usual again.
void stream_want(void *s, int64_t pos, int64_t bytes);
/// The name under which the vault keeps this film. Empty if it doesn't.
void stream_key(void *s, char *out, int n);
void stream_close(void *s);

/// The films kept on this Mac. `size` in bytes: 0 off, below 0 chosen by itself.
void vault_setup(const char *dir, int64_t size);
void vault_lean(int64_t floor);
int64_t vault_held(void);
int64_t vault_limit(void);
void vault_clear(void);
void vault_flush(void);
/// What is kept of one film. `run`: bytes in a row from `at` on (below 0: from where it was left). `start`: what opens it at once is here.
typedef struct { int64_t size, here, play, run; int start; } VaultFilm;
int vault_film(const char *id, int64_t at, VaultFilm *out);
/// Where somebody will go on with a film: what lies ahead of it is what is worth keeping. Nothing happens while it is open.
void vault_place(const char *id, int64_t at);
/// Films somebody asked to have ready, one name per line: they go last.
void vault_pin(const char *ids);
/// Reads a link through the kept films. Null if the link can't be read in parts. May take as long as the source needs to answer.
void *link_open(const char *url);
int link_port(void *l);
void link_stats(void *l, int64_t *fetched, int64_t *reused);
void link_label(void *l, int64_t at, const char *word);
void link_key(void *l, char *out, int n);
/// Loads this stretch without anybody reading it.
void link_haul(void *l, int64_t from, int64_t to);
/// For addresses that run out: `link_lost` says that this one was refused, and `link_move` gives a new one for the same file. An empty one: there is none, so reading fails.
void link_mends(void *l);
int link_lost(void *l);
void link_move(void *l, const char *url);
void link_close(void *l);
#ifdef __cplusplus
}
#endif

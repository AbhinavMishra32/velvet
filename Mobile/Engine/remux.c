#include "remux.h"
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/avutil.h>
#include <libavutil/channel_layout.h>
#include <libavutil/dovi_meta.h>
#include <libavutil/mathematics.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int halted(void *p) { return *(const volatile int *)p != 0; }
static void quiet(void) { signal(SIGPIPE, SIG_IGN); av_log_set_level(getenv("AVLOG") ? AV_LOG_INFO : AV_LOG_QUIET); }
static pthread_once_t once = PTHREAD_ONCE_INIT;

static AVFormatContext *enter(const char *src, const volatile int *stop) {
    pthread_once(&once, quiet); AVFormatContext *ic = avformat_alloc_context(); if (!ic) return NULL;
    ic->interrupt_callback = (AVIOInterruptCB){halted, (void *)stop};
    if (avformat_open_input(&ic, src, NULL, NULL) < 0) return NULL;
    if (avformat_find_stream_info(ic, NULL) < 0) { avformat_close_input(&ic); return NULL; }
    return ic;
}

/// What an input stream knows of its time, by the rules of ffmpeg's ist_dts_update.
typedef struct { int seen; int64_t dts, next; } Clock;
static int64_t tick(Clock *c, AVStream *st, AVPacket *p) {
    AVCodecParameters *par = st->codecpar;
    if (!c->seen) { c->seen = 1; c->dts = st->avg_frame_rate.num ? (int64_t)(-par->video_delay * AV_TIME_BASE / av_q2d(st->avg_frame_rate)) : 0; if (p->pts != AV_NOPTS_VALUE) c->dts += av_rescale_q(p->pts, st->time_base, AV_TIME_BASE_Q); c->next = c->dts; }
    if (p->dts != AV_NOPTS_VALUE) c->next = av_rescale_q(p->dts, st->time_base, AV_TIME_BASE_Q);
    c->dts = c->next;
    if (par->codec_type == AVMEDIA_TYPE_AUDIO && par->sample_rate) c->next += (int64_t)AV_TIME_BASE * par->frame_size / par->sample_rate;
    else if (p->duration) c->next += av_rescale_q(p->duration, st->time_base, AV_TIME_BASE_Q);
    else if (par->codec_type == AVMEDIA_TYPE_VIDEO && par->framerate.num) c->next += av_rescale_q(1, av_inv_q(par->framerate), AV_TIME_BASE_Q);
    return c->dts;
}

typedef struct { int in, copy, started, done; AVStream *st; AVCodecContext *dec, *enc; int64_t last, delta; } Lane;
typedef struct { AVFormatContext *oc; Lane lane[8]; int n, open; int64_t to; } Out;

static int put(Out *o, Lane *l, AVPacket *p) {   // ffmpeg's mux_fixup_ts
    AVRational tb = p->time_base, to = l->st->time_base;
    if (l->copy && l->st->codecpar->codec_type == AVMEDIA_TYPE_AUDIO) {
        int d = av_get_audio_frame_duration2(l->st->codecpar, p->size); if (!d) d = l->st->codecpar->frame_size;
        p->dts = av_rescale_delta(tb, p->dts, (AVRational){1, l->st->codecpar->sample_rate}, d, &l->delta, to); p->pts = p->dts; p->duration = av_rescale_q(p->duration, tb, to);
    } else av_packet_rescale_ts(p, tb, to);
    p->time_base = to; p->stream_index = l->st->index; p->pos = -1;
    if (!(o->oc->oformat->flags & AVFMT_NOTIMESTAMPS)) {
        if (p->dts != AV_NOPTS_VALUE && p->pts != AV_NOPTS_VALUE && p->dts > p->pts) { int64_t a = p->pts, b = p->dts, c = l->last + 1; p->pts = p->dts = a + b + c - FFMIN3(a, b, c) - FFMAX3(a, b, c); }
        if (p->dts != AV_NOPTS_VALUE && l->last != AV_NOPTS_VALUE) { int64_t m = l->last + !(o->oc->oformat->flags & AVFMT_TS_NONSTRICT); if (p->dts < m) { if (p->pts >= p->dts) p->pts = FFMAX(p->pts, m); p->dts = m; } }
    }
    l->last = p->dts; return av_interleaved_write_frame(o->oc, p);
}

static int words(Out *o, Lane *l, AVPacket *in) {   // a line of text: read it, write it again as SRT
    AVSubtitle s; int got = 0, r = 0; memset(&s, 0, sizeof s);
    if (avcodec_decode_subtitle2(l->dec, &s, &got, in) < 0 || !got) return 0;
    if (s.pts != AV_NOPTS_VALUE) {
        if (o->to != AV_NOPTS_VALUE && s.pts >= o->to) l->done = 1;
        else { AVPacket *p = av_packet_alloc(); int64_t const at = s.pts; if (p && av_new_packet(p, 1 << 20) >= 0) {
            s.pts += av_rescale_q(s.start_display_time, (AVRational){1, 1000}, AV_TIME_BASE_Q); s.end_display_time -= s.start_display_time; s.start_display_time = 0;
            int n = avcodec_encode_subtitle(l->enc, p->data, p->size, &s);
            if (n > 0) { av_shrink_packet(p, n); p->time_base = AV_TIME_BASE_Q; p->pts = p->dts = at; p->duration = av_rescale_q(s.end_display_time, (AVRational){1, 1000}, AV_TIME_BASE_Q); r = put(o, l, p); } }
            av_packet_free(&p); }
    }
    avsubtitle_free(&s); return r;
}

static int copy(Out *o, Lane *l, AVPacket const *in, AVRational tb, int64_t dts) {   // ffmpeg's of_streamcopy
    if (o->to != AV_NOPTS_VALUE && dts >= o->to) { l->done = 1; return 0; }
    if (!l->started && !(in->flags & AV_PKT_FLAG_KEY)) return 0;
    AVPacket *p = av_packet_clone(in); if (!p) return AVERROR(ENOMEM); p->time_base = tb;
    if (p->dts == AV_NOPTS_VALUE) p->dts = av_rescale_q(dts, AV_TIME_BASE_Q, tb); else if (l->st->codecpar->codec_type == AVMEDIA_TYPE_AUDIO) p->pts = p->dts;
    l->started = 1; int r = put(o, l, p); av_packet_free(&p); return r;
}

static int find(AVFormatContext *ic, const char *spec) {   // "0:3" or "0:V:0"
    if (!strncmp(spec, "0:V:", 4)) { int k = atoi(spec + 4); for (unsigned i = 0; i < ic->nb_streams; i++) if (ic->streams[i]->codecpar->codec_type == AVMEDIA_TYPE_VIDEO && !(ic->streams[i]->disposition & AV_DISPOSITION_ATTACHED_PIC) && k-- == 0) return (int)i; return -1; }
    int i = strncmp(spec, "0:", 2) ? -1 : atoi(spec + 2); return i >= 0 && i < (int)ic->nb_streams ? i : -1;
}

static int lane(Out *o, AVFormatContext *ic, const char *spec, const char *text, const char *tag) {
    int i = find(ic, spec); if (i < 0 || o->n == 8) return AVERROR_STREAM_NOT_FOUND; AVStream *s = ic->streams[i]; Lane *l = &o->lane[o->n++]; l->in = i; l->last = l->delta = AV_NOPTS_VALUE;
    if (!(l->st = avformat_new_stream(o->oc, NULL))) return AVERROR(ENOMEM); AVCodecParameters *par = l->st->codecpar; int r;
    av_dict_copy(&l->st->metadata, s->metadata, 0); av_dict_set(&l->st->metadata, "encoder", NULL, 0); l->st->disposition = s->disposition;
    if (s->codecpar->codec_type == AVMEDIA_TYPE_SUBTITLE && text) {
        const AVCodec *d = avcodec_find_decoder(s->codecpar->codec_id), *e = avcodec_find_encoder_by_name(text); if (!d || !e) return AVERROR_DECODER_NOT_FOUND;
        l->dec = avcodec_alloc_context3(d); l->enc = avcodec_alloc_context3(e); if (!l->dec || !l->enc || (r = avcodec_parameters_to_context(l->dec, s->codecpar)) < 0) return AVERROR(ENOMEM);
        l->dec->pkt_timebase = s->time_base; if ((r = avcodec_open2(l->dec, d, NULL)) < 0) return r;
        if (l->dec->subtitle_header && (l->enc->subtitle_header = av_mallocz(l->dec->subtitle_header_size + 1))) { memcpy(l->enc->subtitle_header, l->dec->subtitle_header, l->dec->subtitle_header_size); l->enc->subtitle_header_size = l->dec->subtitle_header_size; }
        l->enc->time_base = AV_TIME_BASE_Q; if ((r = avcodec_open2(l->enc, e, NULL)) < 0) return r; if ((r = avcodec_parameters_from_context(par, l->enc)) < 0) return r; l->st->time_base = AV_TIME_BASE_Q; return 0;
    }
    l->copy = 1; if ((r = avcodec_parameters_copy(par, s->codecpar)) < 0) return r;
    if (par->codec_type == AVMEDIA_TYPE_VIDEO) { if (tag && strlen(tag) == 4) par->codec_tag = MKTAG(tag[0], tag[1], tag[2], tag[3]); if (s->sample_aspect_ratio.num) par->sample_aspect_ratio = s->sample_aspect_ratio; l->st->sample_aspect_ratio = par->sample_aspect_ratio; l->st->r_frame_rate = s->r_frame_rate; }
    if (par->codec_id == AV_CODEC_ID_AC3) par->block_align = 0;
    l->st->avg_frame_rate = s->avg_frame_rate; l->st->time_base = av_add_q(s->time_base, (AVRational){0, 1}); return 0;
}

int remux_run(int argc, const char *const *argv, int fd, const volatile int *stop) {
    double ss = -1, to = -1; const char *src = NULL, *maps[8], *fmt = NULL, *text = NULL, *tag = NULL; int nm = 0, no = 0, r = 0; char pipe[24]; snprintf(pipe, sizeof pipe, "pipe:%d", fd);
    AVFormatContext *ic = NULL; Out out[4]; memset(out, 0, sizeof out); AVDictionary *opt = NULL; AVPacket *p = NULL; Clock *clock = NULL;
#define TRY(x) do { if ((r = (x)) < 0) goto end; } while (0)
    for (int i = 0; i < argc; i++) { const char *a = argv[i];
        if (!strcmp(a, "-nostdin") || !strcmp(a, "-y") || !strcmp(a, "-copyts")) continue;   // times are always kept as they are
        if (a[0] == '-') { if (++i >= argc) { r = AVERROR(EINVAL); goto end; } const char *v = argv[i]; a++;
            if (!strcmp(a, "v")) {} else if (!strcmp(a, "ss")) ss = atof(v); else if (!strcmp(a, "to")) to = atof(v); else if (!strcmp(a, "i")) { src = v; if (!(ic = enter(src, stop))) { r = AVERROR_INVALIDDATA; goto end; } }
            else if (!strcmp(a, "map")) { if (nm < 8) maps[nm++] = v; } else if (!strcmp(a, "c")) {} else if (!strcmp(a, "c:s")) text = v; else if (!strcmp(a, "tag:v")) tag = v; else if (!strcmp(a, "f")) fmt = v;
            else av_dict_set(&opt, a, strcmp(v, "pipe:1") ? v : pipe, 0);
            continue; }
        if (!ic || no == 4 || !nm) { r = AVERROR(EINVAL); goto end; }   // a bare word is where an output goes
        Out *o = &out[no++]; const char *url = strcmp(a, "pipe:1") ? a : pipe; o->to = to < 0 ? AV_NOPTS_VALUE : (int64_t)llrint(to * AV_TIME_BASE); TRY(avformat_alloc_output_context2(&o->oc, NULL, fmt, url));
        o->oc->interrupt_callback = ic->interrupt_callback; for (int k = 0; k < nm; k++) TRY(lane(o, ic, maps[k], text, tag));
        av_dict_copy(&o->oc->metadata, ic->metadata, 0); av_dict_set(&o->oc->metadata, "creation_time", NULL, 0); if (!(o->oc->oformat->flags & AVFMT_NOFILE)) TRY(avio_open2(&o->oc->pb, url, AVIO_FLAG_WRITE, &o->oc->interrupt_callback, NULL));
        TRY(avformat_write_header(o->oc, &opt)); o->open = 1; av_dict_free(&opt); nm = 0; to = -1; fmt = text = tag = NULL;
    }
    if (!no) { r = AVERROR(EINVAL); goto end; }
    if (!(clock = av_calloc(ic->nb_streams, sizeof *clock)) || !(p = av_packet_alloc())) { r = AVERROR(ENOMEM); goto end; }
    int lead = av_find_best_stream(ic, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0), film = 0;   // the picture tells the time where only text is wanted, so nothing is read beyond the end
    for (unsigned i = 0; i < ic->nb_streams; i++) { int used = (int)i == lead; for (int k = 0; k < no; k++) for (int j = 0; j < out[k].n; j++) if (out[k].lane[j].in == (int)i) { used = 1; film |= out[k].lane[j].copy; } if (!used) ic->streams[i]->discard = AVDISCARD_ALL; }
    if (ss >= 0) { int64_t t = (int64_t)llrint(ss * AV_TIME_BASE); if (ic->start_time != AV_NOPTS_VALUE) t += ic->start_time;
        if (!(ic->iformat->flags & AVFMT_SEEK_TO_PTS)) for (unsigned i = 0; i < ic->nb_streams; i++) if (ic->streams[i]->codecpar->video_delay) { t -= 3 * AV_TIME_BASE / 23; break; }
        avformat_seek_file(ic, -1, INT64_MIN, t, t, 0); }
    while (!*stop) {
        int e = av_read_frame(ic, p); if (e == AVERROR(EAGAIN)) { usleep(10000); continue; } if (e < 0) { if (e != AVERROR_EOF) r = e; break; }
        AVStream *s = ic->streams[p->stream_index]; int64_t const at = tick(&clock[p->stream_index], s, p); int left = 0, main = 0;
        for (int k = 0; k < no && r >= 0; k++) for (int j = 0; j < out[k].n && r >= 0; j++) { Lane *l = &out[k].lane[j];
            if (!l->done && l->in == p->stream_index) r = l->copy ? copy(&out[k], l, p, s->time_base, at) : words(&out[k], l, p);
            if (!film && !l->done && p->stream_index == lead && out[k].to != AV_NOPTS_VALUE && at >= out[k].to + AV_TIME_BASE / 2) l->done = 1;
            if (!l->done) { left++; main += l->copy; } }
        av_packet_unref(p); if (r < 0 || !left || (film && !main)) break;
    }
end:
    for (int k = 0; k < no; k++) if (out[k].oc) { if (out[k].open) { int e = av_write_trailer(out[k].oc); if (r >= 0 && e < 0) r = e; }
        for (int j = 0; j < out[k].n; j++) { avcodec_free_context(&out[k].lane[j].dec); avcodec_free_context(&out[k].lane[j].enc); }
        if (!(out[k].oc->oformat->flags & AVFMT_NOFILE)) avio_closep(&out[k].oc->pb); avformat_free_context(out[k].oc); }
    av_dict_free(&opt); av_packet_free(&p); av_free(clock); avformat_close_input(&ic); return *stop ? 255 : r < 0 ? 1 : 0;
}

static void str(FILE *f, const char *s) { fputc('"', f); for (; s && *s; s++) { unsigned char c = (unsigned char)*s; if (c == '"' || c == '\\') { fputc('\\', f); fputc(c, f); } else if (c < 32) fprintf(f, "\\u%04x", c); else fputc(c, f); } fputc('"', f); }
static void tags(FILE *f, AVDictionary *d) { const AVDictionaryEntry *t = NULL; int n = 0; fputs(",\"tags\":{", f); while ((t = av_dict_iterate(d, t))) { if (n++) fputc(',', f); str(f, t->key); fputc(':', f); str(f, t->value); } fputc('}', f); }
int remux_probe(const char *src, int fd, const volatile int *stop) {
    AVFormatContext *ic = enter(src, stop); if (!ic) return 1; int d = dup(fd); FILE *f = d < 0 ? NULL : fdopen(d, "w"); if (!f) { if (d >= 0) close(d); avformat_close_input(&ic); return 1; }
    fputs("{\"streams\":[", f);
    for (unsigned i = 0; i < ic->nb_streams; i++) { AVStream *s = ic->streams[i]; AVCodecParameters *c = s->codecpar; const char *x;
        fprintf(f, "%s{\"index\":%u,\"codec_name\":", i ? "," : "", i); str(f, avcodec_get_name(c->codec_id)); if ((x = av_get_media_type_string(c->codec_type))) { fputs(",\"codec_type\":", f); str(f, x); } if ((x = avcodec_profile_name(c->codec_id, c->profile))) { fputs(",\"profile\":", f); str(f, x); }
        if (c->codec_type == AVMEDIA_TYPE_VIDEO) { fprintf(f, ",\"width\":%d,\"height\":%d", c->width, c->height); if (c->color_trc != AVCOL_TRC_UNSPECIFIED && (x = av_color_transfer_name(c->color_trc))) { fputs(",\"color_transfer\":", f); str(f, x); } }
        if (c->codec_type == AVMEDIA_TYPE_AUDIO) fprintf(f, ",\"channels\":%d", c->ch_layout.nb_channels);
        fprintf(f, ",\"avg_frame_rate\":\"%d/%d\"", s->avg_frame_rate.num, s->avg_frame_rate.den);
        const AVPacketSideData *v = av_packet_side_data_get(c->coded_side_data, c->nb_coded_side_data, AV_PKT_DATA_DOVI_CONF); if (v) { const AVDOVIDecoderConfigurationRecord *q = (const void *)v->data; fprintf(f, ",\"side_data_list\":[{\"dv_profile\":%d,\"dv_level\":%d,\"dv_bl_signal_compatibility_id\":%d}]", q->dv_profile, q->dv_level, q->dv_bl_signal_compatibility_id); }
        fprintf(f, ",\"disposition\":{\"default\":%d,\"forced\":%d,\"comment\":%d,\"visual_impaired\":%d,\"attached_pic\":%d}", !!(s->disposition & AV_DISPOSITION_DEFAULT), !!(s->disposition & AV_DISPOSITION_FORCED), !!(s->disposition & AV_DISPOSITION_COMMENT), !!(s->disposition & AV_DISPOSITION_VISUAL_IMPAIRED), !!(s->disposition & AV_DISPOSITION_ATTACHED_PIC));
        tags(f, s->metadata); fputc('}', f); }
    fputs("],\"chapters\":[", f); for (unsigned i = 0; i < ic->nb_chapters; i++) { AVChapter *c = ic->chapters[i]; fprintf(f, "%s{\"start_time\":\"%f\",\"end_time\":\"%f\"", i ? "," : "", c->start * av_q2d(c->time_base), c->end * av_q2d(c->time_base)); tags(f, c->metadata); fputc('}', f); }
    fputs("],\"format\":{", f); if (ic->duration != AV_NOPTS_VALUE) fprintf(f, "\"duration\":\"%f\"", ic->duration / (double)AV_TIME_BASE); fputs("}}", f); fclose(f); avformat_close_input(&ic); return 0;
}

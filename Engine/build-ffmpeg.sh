#!/bin/bash
cd /private/tmp/claude-501/s/955411108762/scratchpad/ff2/FFmpeg-n8.0.1 || exit 1
./configure --disable-everything --disable-autodetect --disable-doc --disable-debug --disable-ffplay --enable-securetransport --enable-zlib --extra-cflags=-mmacosx-version-min=26.0 --extra-ldflags=-mmacosx-version-min=26.0 \
 --enable-protocol=file,pipe,http,https,tcp,tls --enable-demuxer=matroska,mov,mpegts,srt,ass --enable-muxer=segment,mp4,mov,webvtt,srt,null --enable-parser=hevc,h264,ac3,aac,dca,mlp,opus,flac \
 --enable-decoder=hevc,h264,eac3,ac3,aac,alac,dca,truehd,flac,opus,subrip,srt,ass,ssa,mov_text --enable-encoder=webvtt,srt,subrip --enable-bsf=hevc_mp4toannexb,h264_mp4toannexb,aac_adtstoasc,extract_extradata > configure.log 2>&1 || { tail -5 configure.log; exit 1; }
nice make -j5 ffmpeg ffprobe > make.log 2>&1 || { grep -iE 'error' make.log | head; exit 1; }
strip ffmpeg ffprobe; ls -la ffmpeg ffprobe; otool -L ffmpeg | tail -n +2; cp ffmpeg ffprobe ~/solin/AtmosCinema/Engine/bin/; echo FF OK

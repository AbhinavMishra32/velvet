#!/bin/bash
# usage: make.sh <source dir> <work dir>. Compiles only what is missing or changed.
cd "$1" || exit 1; W="$2"
one(){ o="$2/obj/$(echo "$1" | tr / _).o"; [ "$o" -nt "$1" ] && exit 0; clang++ $(cat "$2/flags") -w -DTORRENT_BUILDING_LIBRARY -DBOOST_EXCEPTION_DISABLE -DBOOST_ASIO_HAS_STD_CHRONO -Iinclude -Ideps/try_signal -I/opt/homebrew/opt/boost/include -I/opt/homebrew/opt/openssl@4/include -c "$1" -o "$o" 2>> "$2/err.log" || echo "$1" >> "$2/failed"; }
export -f one; : > "$W/err.log"; : > "$W/failed"
ls $(ls src/*.cpp | grep -vE "rtc_|websocket_stream") src/kademlia/*.cpp src/ed25519/*.cpp deps/try_signal/signal_error_code.cpp deps/try_signal/try_signal.cpp | nice xargs -P 5 -I{} bash -c 'one "$1" "$2"' _ {} "$W"
[ -s "$W/failed" ] && { echo FAILED; cat "$W/failed"; grep error: "$W/err.log" | head -12; exit 1; }
rm -f "$W/libtorrent-ac.a"; ar rcs "$W/libtorrent-ac.a" "$W"/obj/*.o 2>/dev/null; echo LIB OK; ls -la "$W/libtorrent-ac.a"

# Compiles what changed of the engine for a real iPhone or iPad. Sourced by phone.sh and install.sh, from the folder they are in.
D=${OUT:-/Volumes/T7_MAC/solinext/ios_dev}; W=$D/engine/ios; E=$PWD/Engine; S=$(xcrun --sdk iphoneos --show-sdk-path); C=$(xcrun --sdk iphoneos -f clang); T=(-target arm64-apple-ios27.0 -isysroot $S)
[[ $W/remux.o -nt $E/remux.c ]] || $C $T -O2 -Wno-deprecated-declarations -I$W/include -c $E/remux.c -o $W/remux.o
[[ $W/curl.o -nt $E/curl.mm && $W/curl.o -nt $E/curl/curl.h ]] || $C++ $T -std=c++20 -fobjc-arc -O2 -I$E -c $E/curl.mm -o $W/curl.o
[[ $W/stream.o -nt ../Engine/stream.cpp && $W/stream.o -nt ../Engine/vault.hpp && $W/stream.o -nt ../Engine/stream.h && $W/stream.o -nt $E/curl/curl.h ]] || $C++ $T $(sed 's/-mmacosx-version-min=[0-9.]*//; s/-std=c++17//' ../Engine/flags) -std=c++20 -w -I$E -I$W/include -I../Engine/include -I/opt/homebrew/opt/boost/include -c ../Engine/stream.cpp -o $W/stream.o

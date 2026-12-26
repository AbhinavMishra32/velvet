// Engine check: start time, straight-through reading, jumps, going back to dropped parts, and memory use.
// usage: test <hash> <buffer MB> <MB to read straight through>
#include "stream.h"
#include <CommonCrypto/CommonDigest.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <unistd.h>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>
using C = std::chrono::steady_clock; static auto t0 = C::now();
static double ms(C::time_point a) { return std::chrono::duration<double, std::milli>(C::now() - a).count(); }
static std::string get(int port, int64_t a, int64_t n, double* first, double* all, int64_t* got) {
	auto b = C::now(); int s = socket(AF_INET, SOCK_STREAM, 0); timeval tv{25, 0}; setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv); sockaddr_in d{}; d.sin_family = AF_INET; d.sin_port = htons(port); d.sin_addr.s_addr = htonl(INADDR_LOOPBACK); connect(s, (sockaddr*)&d, sizeof d);
	std::string q = "GET /v HTTP/1.1\r\nRange: bytes=" + std::to_string(a) + "-" + std::to_string(a + n - 1) + "\r\n\r\n"; send(s, q.data(), q.size(), 0);
	CC_SHA256_CTX c; CC_SHA256_Init(&c); std::vector<char> v(1 << 16); std::string h; bool body = false; *got = 0; *first = -1;
	while (*got < n) { ssize_t k = recv(s, v.data(), v.size(), 0); if (k <= 0) break; char* p = v.data(); if (!body) { h.append(p, k); auto e = h.find("\r\n\r\n"); if (e == std::string::npos) continue; body = true; std::string r = h.substr(e + 4); if (r.empty()) continue; *first = ms(b); CC_SHA256_Update(&c, r.data(), (CC_LONG)r.size()); *got += r.size(); continue; } if (*first < 0) *first = ms(b); CC_SHA256_Update(&c, p, (CC_LONG)k); *got += k; }
	close(s); *all = ms(b); unsigned char o[32]; CC_SHA256_Final(o, &c); char x[17]; for (int i = 0; i < 8; ++i) snprintf(x + 2 * i, 3, "%02x", o[i]); return x;
}
int main(int argc, char** argv) {
	setvbuf(stdout, nullptr, _IOLBF, 0); void* s = stream_open(argv[1], "", -1, atoll(argv[2]) << 20, ""); int port = stream_port(s); StreamStatus st; int64_t MB = 1 << 20;
	while ((st = stream_status(s)).state == 0 && ms(t0) < 40000) usleep(20000);
	printf("file list after %.0f ms: %s, %.0f MB, state %d %s\n", ms(t0), st.name, st.size / 1e6, st.state, st.error); if (st.state != 1) return 1;
	auto show = [&](char const* w, int64_t a, int64_t n) { double f, all; int64_t g; auto h = get(port, a, n, &f, &all, &g); st = stream_status(s); printf("%-22s at %5.1f%%: first byte %5.0f ms, %3lld/%lld MB in %5.0f ms, %s | %d peers, held %lld MB, peak %lld MB\n", w, 100.0 * a / st.size, f, g / MB, n / MB, all, h.c_str(), st.peers, st.held / MB, st.peak / MB); return h; };
	auto a = show("start", 0, 2 * MB); int64_t early = 8 * MB; auto b = show("early part", early, 3 * MB); show("file end (seek index)", st.size - 2 * MB, 2 * MB);
	show("play straight through", 0, atoll(argv[3]) * MB); show("jump forward", st.size * 7 / 10, 3 * MB); show("jump forward", st.size * 9 / 10, 3 * MB);
	auto b2 = show("back to dropped part", early, 3 * MB); auto a2 = show("start again", 0, 2 * MB);
	printf("same bytes after re-download: %s %s\n", b == b2 ? "yes" : "NO", a == a2 ? "yes" : "NO"); st = stream_status(s); printf("downloaded %lld MB, wasted %lld MB\n", st.received / MB, st.wasted / MB); if (argc > 4) { setenv("CLOSE_TRACE", "1", 1); } auto c = C::now(); stream_close(s); printf("closed in %.0f ms\n", ms(c));
}

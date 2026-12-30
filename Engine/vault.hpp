// What has been fetched once stays on this Mac, up to the size chosen in Settings. Every film is one sparse file in equal pieces and a small map beside it, so any single piece can go and give its space back to macOS.
#pragma once
#include <curl/curl.h>
#include <zlib.h>
#include <dispatch/dispatch.h>
#include <CommonCrypto/CommonDigest.h>
#include <fcntl.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <dirent.h>
#include <poll.h>
#include <unistd.h>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <tuple>
#include <vector>
#include <cstring>

namespace vault {
/// Some files name their picture wrongly. The right four letters are sent in that one place; what is kept on the disk stays as it came.
struct Label { std::atomic<int64_t> at{-1}; char word[4] = {};
	void set(int64_t p, char const* w) { memcpy(word, w, 4); at = p; }
	/// Sends `n` bytes that lie at `pos` in the file.
	template <class F> bool send(int64_t pos, char const* b, size_t n, F&& out) const { int64_t const p = at; if (p < 0 || p + 4 <= pos || p >= pos + int64_t(n)) return out(b, n);
		size_t const i = size_t(std::max<int64_t>(0, p - pos)), e = size_t(std::min<int64_t>(int64_t(n), p + 4 - pos)); return (i == 0 || out(b, i)) && out(word + (pos + int64_t(i) - p), e - i) && (e == n || out(b + e, n - e)); } };

struct Head { char magic[8] = {'A', 'T', 'M', 'V', 'L', 'T', '0', '1'}; int64_t size = 0, chunk = 0, used = 0, play = 0; };   // play: how far it has been watched

/// How long a part of an MP4 is, by its first 16 bytes. `rest`: what is left of the file.
inline int64_t box(unsigned char const* h, int64_t rest) { auto n = [&](int a, int k) { uint64_t x = 0; for (int i = 0; i < k; ++i) x = x << 8 | h[a + i]; return x; }; uint64_t s = n(0, 4); if (s == 1) s = n(8, 8); if (s == 0) return rest; return s > uint64_t(1) << 50 ? 0 : int64_t(s); }

struct Film {
	std::string const path; int64_t const size, chunk; int fd = -1; std::vector<std::atomic<uint32_t>> sum;   // a check sum for each piece that is here, 0 for the others
	std::atomic<int64_t> used{0}, play{0}; std::atomic<bool> dirty{false}; std::atomic<int64_t> lead{0}, tail{0};   // so many bytes at the start and at the end open the film: an MP4 keeps its index in one piece, and that can be long. tail below 0: nobody has looked yet
	 std::mutex io; std::set<int> coming;
	Film(std::string p, int64_t s, int64_t c) : path(std::move(p)), size(s), chunk(c), sum(size_t((s + c - 1) / c)) {}
	~Film() { save(); if (fd >= 0) ::close(fd); }
	int count() const { return int(sum.size()); }
	int64_t length(int i) const { return std::min(chunk, size - int64_t(i) * chunk); }
	bool has(int i) const { return i >= 0 && i < count() && sum[size_t(i)].load(std::memory_order_acquire) != 0; }
	/// Everything that opens it is here.
	bool opens() const { if (tail < 0 || !has(0) || !has(count() - 1)) return false; for (int64_t p = 0; p < lead && p < size; p += chunk) if (!has(int(p / chunk))) return false; for (int64_t p = std::max<int64_t>(0, size - tail); p < size; p += chunk) if (!has(int(p / chunk))) return false; return true; }
	static uint32_t check(char const* d, int64_t n) { uint32_t const c = uint32_t(crc32_z(0, reinterpret_cast<Bytef const*>(d), size_t(n))); return c ? c : 1; }
	/// A whole piece, checked. One that was damaged is forgotten and will be fetched again.
	bool load(int i, char* out, bool& lost) { lost = false; uint32_t const want = i >= 0 && i < count() ? sum[size_t(i)].load() : 0; if (!want) return false; int64_t const n = length(i); int64_t done = 0; while (done < n) { ssize_t k = pread(fd, out + done, size_t(n - done), i * chunk + done); if (k <= 0) break; done += k; }
		if (done == n && check(out, n) == want) return true; uint32_t w = want; if (sum[size_t(i)].compare_exchange_strong(w, 0)) dirty = lost = true; return false; }
	void save() { if (!dirty.exchange(false)) return; Head h; h.size = size; h.chunk = chunk; h.used = used; h.play = play; std::vector<uint32_t> v(sum.size()); for (size_t i = 0; i < v.size(); ++i) v[i] = sum[i].load();
		std::string const t = path + ".map.new"; int f = ::open(t.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0600); if (f < 0) return; bool ok = write(f, &h, sizeof h) == ssize_t(sizeof h) && write(f, v.data(), v.size() * 4) == ssize_t(v.size() * 4); int64_t const ends[2] = {lead, tail}; ok = ok && write(f, ends, sizeof ends) == ssize_t(sizeof ends); ::close(f); if (ok) rename(t.c_str(), (path + ".map").c_str()); else unlink(t.c_str()); }
};
using FilmRef = std::shared_ptr<Film>;

struct Vault {
	std::set<std::string> pins;   // full paths of the films somebody asked to have ready
	std::mutex m; std::string dir; int64_t most = 0, held = 0; std::map<std::string, FilmRef> films; std::map<std::string, int> open; std::atomic<int64_t> queued{0}; dispatch_queue_t q = dispatch_queue_create("vault", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0)); std::chrono::steady_clock::time_point saved{};
	static Vault& one() { static Vault* v = new Vault; return *v; }
	int64_t floor = int64_t(4) << 30;   // this much of the disk always stays free
	bool lean = false;   // a phone: only the film you are in stays whole
	mutable std::atomic<int64_t> spare{0}, looked{0};   // asked at most every two seconds: loading would otherwise ask thousands of times a minute
	int64_t free() const { int64_t const now = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count(); if (looked && now - looked < 2000) return spare; int64_t const x = ask(); spare = x; looked = now; return x; }
	int64_t ask() const { struct statfs s; return dir.empty() || statfs(dir.c_str(), &s) != 0 ? 0 : int64_t(s.f_bavail) * int64_t(s.f_bsize); }
	/// `size` 0 turns it off, less than 0 lets it choose: half of what is free, at most 40 GB.
	int64_t limit() const { int64_t const f = free() + held - floor; int64_t const w = most < 0 ? std::min(int64_t(40) << 30, f / 2) : std::min(most, f); return std::max<int64_t>(0, w); }
	bool on() const { return !dir.empty() && most != 0; }

	void setup(std::string const& d, int64_t size) {
		std::lock_guard l(m); bool const fresh = dir != d; dir = d; most = size; if (!fresh) return; mkdir(d.c_str(), 0700); films.clear(); held = 0; std::set<std::string> known; std::vector<std::string> all;
		if (DIR* o = opendir(d.c_str())) { while (auto* e = readdir(o)) all.push_back(e->d_name); closedir(o); }
		for (auto& n : all) if (n.size() > 4 && n.compare(n.size() - 4, 4, ".map") == 0) { std::string const id = n.substr(0, n.size() - 4); if (auto f = read(id)) { films[id] = f; if (f->sum.empty() || std::none_of(f->sum.begin(), f->sum.end(), [](auto& x) { return x.load() != 0; })) { forget(f); films.erase(id); continue; } known.insert(id); for (int i = 0; i < f->count(); ++i) if (f->has(i)) held += f->length(i); } }
		for (auto& n : all) if (n.size() > 8 && n.compare(n.size() - 8, 8, ".torrent") == 0 && !known.count(n.substr(0, n.size() - 8))) unlink((d + "/" + n).c_str());
		for (auto& n : all) if (n.size() > 5 && n.compare(n.size() - 5, 5, ".film") == 0 && !known.count(n.substr(0, n.size() - 5))) unlink((d + "/" + n).c_str());   // without its map nobody knows what is in it
	}
	FilmRef read(std::string const& id) {
		std::string const p = dir + "/" + id; int f = ::open((p + ".map").c_str(), O_RDONLY); if (f < 0) return nullptr; Head h, want; FilmRef r;
		if (::read(f, &h, sizeof h) == ssize_t(sizeof h) && memcmp(h.magic, want.magic, 8) == 0 && h.size > 0 && h.chunk >= 16384 && h.size / h.chunk < 4000000) { auto x = std::make_shared<Film>(p, h.size, h.chunk); std::vector<uint32_t> v(x->sum.size());
			if (::read(f, v.data(), v.size() * 4) == ssize_t(v.size() * 4) && (x->fd = ::open((p + ".film").c_str(), O_RDWR)) >= 0) { for (size_t i = 0; i < v.size(); ++i) x->sum[i] = v[i]; x->used = h.used; x->play = h.play; r = x; int64_t ends[2]; if (::read(f, ends, sizeof ends) == ssize_t(sizeof ends)) { x->lead = ends[0]; x->tail = ends[1]; } else x->tail = -1;
				struct stat t; int64_t here = 0; for (int i = 0; i < x->count(); ++i) if (x->has(i)) here += x->length(i); if (fstat(x->fd, &t) == 0 && int64_t(t.st_blocks) * 512 > here + (1 << 20)) for (int i = 0; i < x->count(); ++i) if (!x->has(i)) punch(*x, i); /* written, but the app ended before its map knew */ } }
		::close(f); return r;
	}
	FilmRef enter(std::string const& id, int64_t size, int64_t chunk) {
		std::lock_guard l(m); if (!on() || size <= 0) return nullptr; auto& f = films[id]; if (f && (f->size != size || f->chunk != chunk)) { forget(f); f = nullptr; }
		if (!f) { auto x = std::make_shared<Film>(dir + "/" + id, size, chunk); x->fd = ::open((x->path + ".film").c_str(), O_RDWR | O_CREAT, 0600); if (x->fd < 0 || ftruncate(x->fd, ((size + 4095) / 4096) * 4096) != 0) { films.erase(id); return nullptr; } f = x; }
		f->used = time(nullptr); f->dirty = true; ++open[f->path]; if (lean) dispatch_async(q, ^{ tidy(); }); return f;
	}
	/// Of every other film stays what opens it at once and what comes next where you left it. The one you saw last stays whole until you open another.
	void tidy() { std::lock_guard l(m); FilmRef last; for (auto& [id, f] : films) if (!last || f->used > last->used) last = f; for (auto& [id, f] : films) if (f != last && !open.count(f->path) && !pins.count(f->path)) { for (int i = 0; i < f->count(); ++i) if (f->has(i) && worth(*f, i).kind <= 2) drop(*f, i); std::lock_guard k(f->io); f->save(); } }
	void leave(FilmRef const& f) { if (!f) return; std::lock_guard l(m); if (--open[f->path] <= 0) open.erase(f->path); f->used = time(nullptr); f->dirty = true; auto x = f; dispatch_async(q, ^{ std::lock_guard k(x->io); x->save(); }); }
	void forget(FilmRef const& f) { for (int i = 0; i < f->count(); ++i) if (f->sum[size_t(i)].exchange(0)) held -= f->length(i); f->dirty = false; unlink((f->path + ".film").c_str()); unlink((f->path + ".map").c_str()); unlink((f->path + ".torrent").c_str()); }

	/// How much a piece is worth keeping: a higher class goes later, and within one class what was used longest ago and lies farthest from where you are goes first.
	struct Worth { int kind; int64_t used, near; bool operator<(Worth const& o) const { return std::tie(kind, used, near) < std::tie(o.kind, o.used, o.near); } };
	Worth worth(Film const& f, int i) const {
		int64_t const a = i * f.chunk, z = a + f.length(i), at = f.play, far = std::max<int64_t>(0, a > at ? a - at : at - z), M = 1 << 20; bool const pin = pins.count(f.path), live = pin || open.count(f.path), seen = at > f.size / 100 * 93;
		if (a < std::max<int64_t>(8 * M, f.lead) || z > f.size - std::max<int64_t>(8 * M, f.tail)) return {seen && !live ? 1 : 5, f.used, -far};   // the start and the index: with them a film opens at once
		if (seen && !live) return {0, f.used, -far};   // watched to the end
		if (z + 48 * M < at) return {live ? 2 : 1, f.used, -far};   // already behind you
		if (far < (pin ? 1024 : 96) * M) return {4, f.used, -far};   // where you go on
		return {live ? 3 : 2, f.used, -far}; }
	/// Makes room for something worth `w`. Says no if everything here is worth more.
	bool room(int64_t need, Worth w) {
		int64_t const top = limit(); if (need > top) return false; if (held + need <= top) return true; struct Part { Worth w; Film* f; int i; }; std::vector<Part> all; for (auto& [id, f] : films) for (int i = 0; i < f->count(); ++i) if (f->has(i)) if (auto x = worth(*f, i); x < w) all.push_back({x, f.get(), i});
		std::sort(all.begin(), all.end(), [](Part const& a, Part const& b) { return a.w < b.w; }); int64_t const goal = std::max<int64_t>(0, top - need - std::min<int64_t>(top / 20, 256 << 20));   // a little more than needed, so this doesn't happen with every piece
		for (auto& p : all) { if (held <= goal) break; drop(*p.f, p.i); } return held + need <= top;
	}
	bool load(FilmRef const& f, int i, char* out) { bool lost; bool const ok = f->load(i, out, lost); if (lost) { std::lock_guard l(m); held -= f->length(i); } return ok; }
	void drop(Film& f, int i) { if (!f.sum[size_t(i)].exchange(0)) return; int64_t const n = f.length(i); held -= n; f.dirty = true; punch(f, i); }
	static void punch(Film& f, int i) { int64_t const n = f.length(i); fpunchhole_t h{}; h.fp_offset = i * f.chunk; h.fp_length = (n + 4095) / 4096 * 4096; fcntl(f.fd, F_PUNCHHOLE, &h); }
	/// Writes a piece in the background. `keep` owns the bytes until then.
	void put(FilmRef const& f, int i, char const* d, std::shared_ptr<void const> keep) {
		if (!f || i < 0 || i >= f->count() || f->has(i) || !on()) return; int64_t const n = f->length(i); if (queued + n > (96 << 20)) return;   // a disk that can't keep up is left alone
		{ std::lock_guard l(f->io); if (!f->coming.insert(i).second) return; } queued += n; auto x = f;
		dispatch_async(q, ^{ bool ok; { std::lock_guard l(m); auto it = films.find(x->path.substr(x->path.rfind('/') + 1)); ok = it != films.end() && it->second == x && !x->has(i) && room(n, worth(*x, i)); if (ok) held += n; }
			if (ok) { int64_t done = 0; while (done < n) { ssize_t k = pwrite(x->fd, d + done, size_t(n - done), i * x->chunk + done); if (k <= 0) break; done += k; } if (done == n) { x->sum[size_t(i)].store(Film::check(d, n), std::memory_order_release); x->dirty = true; } else { std::lock_guard l(m); held -= n; } }
			(void)keep; queued -= n; { std::lock_guard l(x->io); x->coming.erase(i); } auto const now = std::chrono::steady_clock::now(); if (now - saved > std::chrono::seconds(3)) { saved = now; x->save(); } });
	}
	/// What is kept of one film.
	void place(std::string const& id, int64_t at) { std::lock_guard l(m); auto it = films.find(id); if (it == films.end() || !it->second || open.count(it->second->path) || it->second->play == at) return; it->second->play = at; it->second->dirty = true; }
	bool look(std::string const& id, int64_t at, VaultFilm& o) { std::lock_guard l(m); auto it = films.find(id); if (it == films.end() || !it->second) return false; auto& f = *it->second; o = VaultFilm{}; o.size = f.size; o.play = f.play; for (int i = 0; i < f.count(); ++i) if (f.has(i)) o.here += f.length(i);
		if (at < 0) at = f.play; at = std::clamp<int64_t>(at, 0, f.size); int i = int(at / f.chunk); while (f.has(i)) ++i; o.run = std::max<int64_t>(0, std::min(f.size, int64_t(i) * f.chunk) - at); o.start = f.opens(); return true; }
	void clear() { dispatch_sync(q, ^{ std::lock_guard l(m); for (auto it = films.begin(); it != films.end();) if (open.count(it->second->path)) { for (int i = 0; i < it->second->count(); ++i) drop(*it->second, i); ++it; } else { forget(it->second); it = films.erase(it); } }); }
	void flush() { dispatch_sync(q, ^{ std::vector<FilmRef> v; { std::lock_guard l(m); for (auto& [id, f] : films) v.push_back(f); } for (auto& f : v) { std::lock_guard k(f->io); f->save(); } }); }
	void trim() { dispatch_async(q, ^{ std::lock_guard l(m); if (held > limit()) room(0, Worth{9, 0, 0}); }); }
};

/// A film behind a link, read through this Mac: what is here comes from the disk, the rest from its source, and stays. Links change from day to day, so a film is known by its size and its first bytes.
struct Link {
	std::string const url; std::string real, agent = "AtmosCinema"; std::mutex m; int64_t size = 0; FilmRef film; int listener = -1, port = 0; std::atomic<bool> stop{false}; std::set<int> socks; std::vector<std::thread> clients; std::thread accepting; std::atomic<int64_t> fetched{0}, reused{0};
	static int64_t const C = 1 << 20;
	/// A piece that has only come in part so far: players often read a little here and a little there. Whole ones go to the disk.
	struct Scrap { std::shared_ptr<std::vector<char>> buf; std::vector<std::pair<int64_t, int64_t>> here; int64_t turn = 0; }; std::mutex sm; std::map<int, Scrap> scraps; int64_t turns = 0; std::thread filling;
	void keep(int k, int64_t in, char const* d, int64_t n) {
		if (!film || film->has(k)) return; std::shared_ptr<std::vector<char>> whole; { std::lock_guard l(sm); auto& s = scraps[k]; if (!s.buf) s.buf = std::make_shared<std::vector<char>>(size_t(film->length(k))); s.turn = ++turns; memcpy(s.buf->data() + in, d, size_t(n));
			s.here.emplace_back(in, in + n); std::sort(s.here.begin(), s.here.end()); std::vector<std::pair<int64_t, int64_t>> v; for (auto& r : s.here) if (!v.empty() && r.first <= v.back().second) v.back().second = std::max(v.back().second, r.second); else v.push_back(r); s.here = v;
			if (v.size() == 1 && v[0].first == 0 && v[0].second == int64_t(s.buf->size())) { whole = s.buf; scraps.erase(k); } else if (scraps.size() > 24) { auto old = scraps.begin(); for (auto it = scraps.begin(); it != scraps.end(); ++it) if (it->second.turn < old->second.turn) old = it; scraps.erase(old); } }
		if (whole) Vault::one().put(film, k, whole->data(), whole);
	}
	int64_t scrap(int k, int64_t in, std::vector<char>& out) { std::lock_guard l(sm); auto it = scraps.find(k); if (it == scraps.end()) return 0; for (auto& r : it->second.here) if (r.first <= in && in < r.second) { out.assign(it->second.buf->begin() + in, it->second.buf->begin() + r.second); return r.second - in; } return 0; }
	/// The start and the index are read only in part. Once the film runs, the rest of those few pieces is fetched, so it opens at once next time.
	void fill() { for (int i = 0; i < 100 && !stop; ++i) usleep(200000); index(); std::vector<int> v; { std::lock_guard l(sm); for (auto& [k, s] : scraps) if (k < 8 || k >= film->count() - 8) v.push_back(k); }
		for (int k : v) { if (stop) return; if (!film->has(k)) { Pull x{this, -1, k * C, k * C + film->length(k), 0}; x.alone = true; fetch(x); } } }
	Label label; struct Pull;
	explicit Link(std::string u) : url(std::move(u)), real(url), source(url) {}
	/// Some addresses are only good for a few hours. Once one is refused, whoever opened the film can give another one for the same file, and the player just waits a little.
	std::string source; int turned = 0; std::atomic<bool> mends{false}, lost{false};
	void move(std::string u) { std::lock_guard l(m); if (u.empty()) mends = false; else { source = real = std::move(u); ++turned; } lost = false; }
	bool renewed(int had, Pull& x) { for (int i = 0; i < 300 && !stop && mends; ++i) { { std::lock_guard l(m); if (turned != had) return true; lost = true; } if (x.out >= 0 && gone(x.out)) return false; usleep(100000); } return false; }

	struct Pull { Link* l; int out; int64_t at, end, first; int64_t total = -1; long code = 0; bool probe = false, alone = false; std::string got; };
	static size_t header(char* d, size_t s, size_t n, void* p) { auto& x = *static_cast<Pull*>(p); std::string h(d, s * n); if (h.rfind("HTTP/", 0) == 0) { x.code = h.size() > 9 ? strtol(h.c_str() + h.find(' ') + 1, nullptr, 10) : 0; x.total = -1; } for (auto& c : h) c = char(tolower(c)); if (h.rfind("content-range:", 0) == 0) if (auto i = h.find('/'); i != std::string::npos) x.total = strtoll(h.c_str() + i + 1, nullptr, 10); return s * n; }
	static bool sendAll(int s, char const* b, size_t n) { while (n) { ssize_t k = ::send(s, b, n, 0); if (k <= 0) return false; b += k; n -= size_t(k); } return true; }
	static size_t body(char* d, size_t s, size_t n, void* p) {
		auto& x = *static_cast<Pull*>(p); size_t const len = s * n; if (x.l->stop || x.code != 206) return 0; if (x.probe) { x.got.append(d, len); return len; }
		x.l->fetched += int64_t(len); size_t done = 0;
		while (done < len && x.at < x.end) { int64_t const k = x.at / C, in = x.at % C; size_t const w = size_t(std::min<int64_t>(std::min<int64_t>(C - in, int64_t(len - done)), x.end - x.at));
			if (x.out >= 0 && !x.l->label.send(x.at, d + done, w, [&](char const* b, size_t n) { return sendAll(x.out, b, n); })) return 0; x.l->keep(int(k), in, d + done, int64_t(w));
			x.at += int64_t(w); done += w; if (!x.alone && x.at % C == 0 && x.l->run(x.at) >= 4) return 0; }   // from here on it is on the disk
		return x.at >= x.end && done < len ? 0 : len;
	}
	std::thread hauling; std::atomic<int64_t> goal{0};
	/// Fetches a stretch nobody reads yet. What can't be kept is passed over, so it always comes to an end.
	/// An MP4 keeps its index in one place, at the start or at the end. This finds it and brings it here.
	std::atomic<bool> sought{false};
	bool get(int k) { if (film->has(k)) return true; Pull x{this, -1, k * C, k * C + film->length(k), 0}; x.alone = true; fetch(x); for (int i = 0; i < 30 && !film->has(k) && !stop; ++i) usleep(100000); return film->has(k); }
	void index() { if (!film || film->tail >= 0 || sought.exchange(true)) return; int64_t pos = 0; std::vector<char> b;
		for (int n = 0; n < 64 && pos + 16 <= size && !stop; ++n) { unsigned char h[16]; for (int i = 0, had = -1; i < 16; ++i) { int const k = int((pos + i) / C); if (k != had) { b.resize(size_t(film->length(k))); if (!get(k) || !Vault::one().load(film, k, b.data())) { sought = false; return; } had = k; } h[i] = (unsigned char)b[size_t((pos + i) % C)]; }
			int64_t const s = box(h, size - pos); if (s < 8) break; if (memcmp(h + 4, "moov", 4) == 0) { for (int64_t p = pos; p < pos + s && p < size && !stop; p += C) get(int(p / C)); get(int((std::min(size, pos + s) - 1) / C)); if (stop) return; if (pos < size / 2) { film->lead = pos + s; film->tail = 0; } else film->tail = size - pos; film->dirty = true; return; } pos += s; }
		if (!stop) { film->tail = 0; film->dirty = true; } }
	void haul(int64_t from, int64_t to) { goal = std::min(to, size); film->play = from; if (hauling.joinable()) return;
		hauling = std::thread([this, from] { index(); int64_t at = from / C * C; int bad = 0; while (!stop) { if (at >= goal) { usleep(200000); continue; } if (film->has(int(at / C))) { at = (at / C + 1) * C; continue; }
			Pull x{this, -1, at, std::min<int64_t>(size, goal), at}; bool const ok = fetch(x); if (x.at == at) { if (++bad > 40) return; for (int i = 0; i < (ok ? 5 : 20) && !stop; ++i) usleep(100000); } else bad = 0; at = x.at; } }); }
	int run(int64_t at) const { int n = 0; if (film) while (n < 4 && film->has(int(at / C) + n)) ++n; if (film && at / C + n >= film->count()) n = n ? 4 : 0; return n; }
	bool fetch(Pull& x) { while (!stop) { int had; { std::lock_guard l(m); had = turned; } if (pull(x)) return true; if (!mends || x.code < 400 || !renewed(had, x)) return false; } return false; }
	bool pull(Pull& x) {
		std::string u, url; { std::lock_guard l(m); u = real; url = source; } for (int turn = 0; turn < 2 && !stop; ++turn) {
			CURL* c = curl_easy_init(); if (!c) return false; std::string const range = std::to_string(x.at) + "-" + std::to_string(x.end - 1); x.code = 0;
			curl_easy_setopt(c, CURLOPT_URL, u.c_str()); curl_easy_setopt(c, CURLOPT_FOLLOWLOCATION, 1L); curl_easy_setopt(c, CURLOPT_MAXREDIRS, 8L); curl_easy_setopt(c, CURLOPT_PROTOCOLS_STR, "http,https"); curl_easy_setopt(c, CURLOPT_REDIR_PROTOCOLS_STR, "http,https"); curl_easy_setopt(c, CURLOPT_RANGE, range.c_str()); curl_easy_setopt(c, CURLOPT_USERAGENT, agent.c_str()); curl_easy_setopt(c, CURLOPT_NOSIGNAL, 1L);
			curl_easy_setopt(c, CURLOPT_CONNECTTIMEOUT, 15L); curl_easy_setopt(c, CURLOPT_BUFFERSIZE, 262144L); curl_easy_setopt(c, CURLOPT_HEADERFUNCTION, header); curl_easy_setopt(c, CURLOPT_HEADERDATA, &x); curl_easy_setopt(c, CURLOPT_WRITEFUNCTION, body); curl_easy_setopt(c, CURLOPT_WRITEDATA, &x);
			curl_easy_setopt(c, CURLOPT_NOPROGRESS, 0L); curl_easy_setopt(c, CURLOPT_XFERINFODATA, &x); curl_easy_setopt(c, CURLOPT_XFERINFOFUNCTION, +[](void* p, curl_off_t, curl_off_t, curl_off_t, curl_off_t) -> int { auto& y = *static_cast<Pull*>(p); return y.l->stop || (y.out >= 0 && gone(y.out)); });
			int64_t const from = x.at; size_t const had = x.got.size(); CURLcode const r = curl_easy_perform(c); char* e = nullptr; curl_easy_getinfo(c, CURLINFO_EFFECTIVE_URL, &e); if (x.code == 206 && e) { std::lock_guard l(m); real = e; } curl_easy_cleanup(c);
			if (x.code == 206 && (x.at > from || x.got.size() > had || r == CURLE_OK)) return true; if (u == url) return false; u = url; }   // the place it led to has expired: once more from the link itself
		return false;
	}
	static bool gone(int s) { pollfd p{s, POLLIN, 0}; if (poll(&p, 1, 0) <= 0) return false; char c; return (p.revents & (POLLHUP | POLLERR)) || recv(s, &c, 1, MSG_PEEK | MSG_DONTWAIT) == 0; }
	/// Asks what is behind the link. False if it can't be read in parts: then the app reads it directly, as before.
	bool begin() {
		Pull x{this, -1, 0, 65536, 0}; x.probe = true; if (!fetch(x) || x.total < (4 << 20) || x.got.size() < 65536) return false; size = x.total;
		unsigned char h[CC_SHA256_DIGEST_LENGTH]; std::string const key = std::to_string(size) + ":" + x.got.substr(0, 65536); CC_SHA256(key.data(), CC_LONG(key.size()), h); char n[45]; for (int i = 0; i < 20; ++i) snprintf(n + 2 * i, 3, "%02x", h[i]); film = Vault::one().enter(std::string("l-") + n, size, C); if (film && film->tail <= 0 && film->lead <= 0) film->tail = memcmp(x.got.data() + 4, "ftyp", 4) == 0 ? -1 : 0; if (!film) return false;
		listener = socket(AF_INET, SOCK_STREAM, 0); sockaddr_in a{}; a.sin_family = AF_INET; a.sin_addr.s_addr = htonl(INADDR_LOOPBACK); socklen_t k = sizeof a; if (bind(listener, reinterpret_cast<sockaddr*>(&a), k) != 0 || ::listen(listener, 16) != 0 || getsockname(listener, reinterpret_cast<sockaddr*>(&a), &k) != 0) return false; port = ntohs(a.sin_port);
		accepting = std::thread([this] { while (!stop) { int s = accept(listener, nullptr, nullptr); if (s < 0) { if (stop) return; usleep(10000); continue; } int one = 1; setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one); std::lock_guard l(m); if (stop) { ::close(s); return; } socks.insert(s); clients.emplace_back([this, s] { serve(s); std::lock_guard k(m); socks.erase(s); ::close(s); }); } }); filling = std::thread([this] { fill(); }); return true;
	}
	void serve(int s) {
		std::string req; char buf[4096]; std::vector<char> piece; int loaded = -1;
		while (!stop) {
			size_t e; while ((e = req.find("\r\n\r\n")) == std::string::npos) { ssize_t k = recv(s, buf, sizeof buf, 0); if (k <= 0 || req.size() > 65536) return; req.append(buf, size_t(k)); }
			std::string h = req.substr(0, e); req.erase(0, e + 4); bool const only = h.rfind("HEAD", 0) == 0; for (auto& c : h) c = char(tolower(c)); int64_t a = 0, z = size - 1; bool part = false;
			if (auto r = h.find("range: bytes="); r != std::string::npos) { part = true; char const* p = h.c_str() + r + 13; char* q; if (*p == '-') a = std::max<int64_t>(0, size - strtoll(p + 1, nullptr, 10)); else { a = strtoll(p, &q, 10); if (*q == '-' && isdigit(q[1])) z = std::min<int64_t>(size - 1, strtoll(q + 1, nullptr, 10)); } }
			if (a > z) { std::string r = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */" + std::to_string(size) + "\r\nContent-Length: 0\r\n\r\n"; if (!sendAll(s, r.data(), r.size())) return; continue; }
			std::string const kind = url.find(".mp4") != std::string::npos || url.find(".m4v") != std::string::npos ? "video/mp4" : url.find(".mov") != std::string::npos ? "video/quicktime" : "application/octet-stream";
			std::string r = std::string("HTTP/1.1 ") + (part ? "206 Partial Content" : "200 OK") + "\r\nContent-Type: " + kind + "\r\nAccept-Ranges: bytes\r\nContent-Length: " + std::to_string(z - a + 1) + "\r\n" + (part ? "Content-Range: bytes " + std::to_string(a) + "-" + std::to_string(z) + "/" + std::to_string(size) + "\r\n" : "") + "\r\n";
			if (!sendAll(s, r.data(), r.size())) return; if (only) continue; int64_t at = a; int bad = 0;
			while (at <= z && !stop) { int const k = int(at / C); int64_t const in = at % C;
				if (loaded != k && film->has(k)) { piece.resize(size_t(film->length(k))); loaded = Vault::one().load(film, k, piece.data()) ? k : -1; }
				if (loaded == k) { int64_t const n = std::min<int64_t>(int64_t(piece.size()) - in, z - at + 1); if (!label.send(at, piece.data() + in, size_t(n), [&](char const* b, size_t k) { return sendAll(s, b, k); })) return; reused += n; at += n; }
				else { std::vector<char> some; if (int64_t n = std::min(scrap(k, in, some), z - at + 1); n > 0) { if (!label.send(at, some.data(), size_t(n), [&](char const* b, size_t k) { return sendAll(s, b, k); })) return; reused += n; at += n; continue; } Pull x{this, s, at, z + 1, at}; bool const ok = fetch(x); if (x.at == at) { if (gone(s) || ++bad > 3 || !ok) return; usleep(300000); } else bad = 0; at = x.at; }
				if (at - a > (3 << 20) && at < size - (16 << 20)) film->play = at; }   // someone who reads on for a while is the film itself, not a look at its index
		}
	}
	~Link() { { std::lock_guard l(m); stop = true; for (int x : socks) shutdown(x, SHUT_RDWR); } if (listener >= 0) { shutdown(listener, SHUT_RDWR); ::close(listener); } if (accepting.joinable()) accepting.join(); if (filling.joinable()) filling.join(); if (hauling.joinable()) hauling.join(); for (auto& t : clients) t.join(); Vault::one().leave(film); }
};
}

extern "C" void vault_setup(char const* dir, int64_t size) { static std::once_flag f; std::call_once(f, [] { curl_global_init(CURL_GLOBAL_DEFAULT); }); auto& v = vault::Vault::one(); v.setup(dir, size); v.trim(); }
extern "C" void vault_lean(int64_t floor) { auto& v = vault::Vault::one(); std::lock_guard l(v.m); v.floor = floor; v.lean = true; }
extern "C" int64_t vault_held(void) { auto& v = vault::Vault::one(); std::lock_guard l(v.m); return v.held; }
extern "C" int64_t vault_limit(void) { auto& v = vault::Vault::one(); std::lock_guard l(v.m); return v.limit(); }
extern "C" void vault_flush(void) { vault::Vault::one().flush(); }
extern "C" void vault_clear(void) { vault::Vault::one().clear(); }
extern "C" void* link_open(char const* url) { auto* l = new vault::Link(url); if (vault::Vault::one().on() && l->begin()) return l; delete l; return nullptr; }
extern "C" int link_port(void* p) { return static_cast<vault::Link*>(p)->port; }
extern "C" void link_stats(void* p, int64_t* fetched, int64_t* reused) { auto* l = static_cast<vault::Link*>(p); *fetched = l->fetched; *reused = l->reused; }
extern "C" void link_label(void* p, int64_t at, char const* word) { static_cast<vault::Link*>(p)->label.set(at, word); }
extern "C" void vault_place(char const* id, int64_t at) { vault::Vault::one().place(id, at); }
extern "C" int vault_film(char const* id, int64_t at, VaultFilm* out) { return vault::Vault::one().look(id, at, *out); }
extern "C" void vault_pin(char const* ids) { auto& v = vault::Vault::one(); std::lock_guard l(v.m); v.pins.clear(); std::string const t = ids; for (size_t i = 0; i < t.size();) { size_t j = t.find('\n', i); if (j == std::string::npos) j = t.size(); if (j > i) v.pins.insert(v.dir + "/" + t.substr(i, j - i)); i = j + 1; } }
extern "C" void link_key(void* p, char* out, int n) { auto* l = static_cast<vault::Link*>(p); std::string const s = l->film ? l->film->path.substr(l->film->path.rfind('/') + 1) : ""; strlcpy(out, s.c_str(), size_t(n)); }
extern "C" void link_haul(void* p, int64_t from, int64_t to) { static_cast<vault::Link*>(p)->haul(from, to); }
extern "C" void link_mends(void* p) { static_cast<vault::Link*>(p)->mends = true; }
extern "C" int link_lost(void* p) { return static_cast<vault::Link*>(p)->lost; }
extern "C" void link_move(void* p, char const* url) { static_cast<vault::Link*>(p)->move(url); }
extern "C" void link_close(void* p) { delete static_cast<vault::Link*>(p); }

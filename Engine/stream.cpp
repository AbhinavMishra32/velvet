// Streams a torrent from memory. Pieces near the playhead are held; every whole one also goes to the vault on the disk and comes back from there.
#include "stream.h"
#include "vault.hpp"
#include <libtorrent/session.hpp>
#include <libtorrent/session_params.hpp>
#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/alert_types.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/torrent_status.hpp>
#include <libtorrent/torrent_flags.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/disk_interface.hpp>
#include <libtorrent/disk_buffer_holder.hpp>
#include <libtorrent/hasher.hpp>
#include <libtorrent/settings_pack.hpp>

#include <boost/asio/post.hpp>
#include <boost/asio/error.hpp>
#include <dispatch/dispatch.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <poll.h>
#include <unistd.h>
#include <atomic>
#include <condition_variable>
#include <fstream>
#include <functional>
#include <libtorrent/aux_/session_impl.hpp>
#include <libtorrent/aux_/torrent.hpp>
#include <libtorrent/aux_/peer_connection.hpp>
#include <map>
#include <set>
#include <thread>
#include <cstring>

namespace lt = libtorrent;
using Clock = std::chrono::steady_clock;

namespace {

/// One piece in its own memory mapping, so dropping it returns the memory to macOS at once.
struct Piece {
	char* data; size_t size; std::vector<std::atomic<uint8_t>> got; std::atomic<int> blocks{0};   // which 16 KB blocks have arrived
	explicit Piece(size_t n) : data(static_cast<char*>(mmap(nullptr, n, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0))), size(n), got((n + 16383) >> 14) { if (data == MAP_FAILED) throw std::bad_alloc(); }
	~Piece() { munmap(data, size); }
	Piece(Piece const&) = delete;
	void mark(int at, int len) { for (size_t b = size_t(at) >> 14; b < got.size() && b * 16384 < size_t(at + len); ++b) if (!got[b].exchange(1, std::memory_order_acq_rel)) ++blocks; }
	/// How many bytes in a row are here from this position on.
	int64_t run(int64_t at) const { size_t b = size_t(at) >> 14; while (b < got.size() && got[b].load(std::memory_order_acquire)) ++b; return std::max<int64_t>(0, std::min<int64_t>(int64_t(b) << 14, int64_t(size)) - at); }
	float part() const { return float(blocks.load()) / float(std::max<size_t>(1, got.size())); }
};
using PieceRef = std::shared_ptr<Piece>;

struct Store {
	std::mutex m; std::map<int, PieceRef> pieces; int64_t held = 0, peak = 0; std::function<void()> wrote;
	PieceRef get(int i) { std::lock_guard l(m); auto it = pieces.find(i); return it == pieces.end() ? nullptr : it->second; }
	PieceRef make(int i, size_t n) { std::lock_guard l(m); auto& p = pieces[i]; if (!p) { p = std::make_shared<Piece>(n); held += int64_t(n); peak = std::max(peak, held); } return p; }
	void put(int i, PieceRef p) { std::lock_guard l(m); auto& x = pieces[i]; if (x) held -= int64_t(x->size); held += int64_t(p->size); peak = std::max(peak, held); x = std::move(p); }
	void drop(int i) { std::lock_guard l(m); auto it = pieces.find(i); if (it != pieces.end()) { held -= int64_t(it->second->size); pieces.erase(it); } }
	void clear() { std::lock_guard l(m); pieces.clear(); held = 0; }
	std::vector<int> list() { std::lock_guard l(m); std::vector<int> v; for (auto& p : pieces) v.push_back(p.first); return v; }
};

lt::storage_error gone() { lt::storage_error e; e.operation = lt::operation_t::file_read; e.ec = boost::asio::error::eof; return e; }

/// libtorrent's "disk", which is really the Store above. Hashing runs off the network thread.
struct MemoryDisk final : lt::disk_interface, lt::buffer_allocator_interface {
	lt::io_context& io; std::shared_ptr<Store> store; lt::file_storage const* files = nullptr;
	dispatch_queue_t q = dispatch_queue_create("hash", DISPATCH_QUEUE_CONCURRENT); dispatch_group_t g = dispatch_group_create();
	MemoryDisk(lt::io_context& i, std::shared_ptr<Store> s) : io(i), store(std::move(s)) {}
	~MemoryDisk() override { dispatch_group_wait(g, DISPATCH_TIME_FOREVER); dispatch_release(q); dispatch_release(g); }
	template <class F> void later(F f) { boost::asio::post(io, std::move(f)); }
	template <class F> void work(F f) { auto* b = new F(std::move(f)); dispatch_group_async_f(g, q, b, [](void* c) { auto* f = static_cast<F*>(c); (*f)(); delete f; }); }

	lt::storage_holder new_torrent(lt::storage_params const& p, std::shared_ptr<void> const&) override { files = &p.files; return lt::storage_holder(lt::storage_index_t(0), *this); }
	void remove_torrent(lt::storage_index_t) override { store->clear(); }
	void async_read(lt::storage_index_t, lt::peer_request const& r, std::function<void(lt::disk_buffer_holder, lt::storage_error const&)> h, lt::disk_job_flags_t) override {
		char* b = nullptr; if (auto p = store->get(int(r.piece)); p && size_t(r.start + r.length) <= p->size) { b = static_cast<char*>(malloc(size_t(r.length))); memcpy(b, p->data + r.start, size_t(r.length)); }
		later([this, h = std::move(h), b] { h(lt::disk_buffer_holder(*this, b), b ? lt::storage_error() : gone()); });
	}
	bool async_write(lt::storage_index_t, lt::peer_request const& r, char const* buf, std::shared_ptr<lt::disk_observer>, std::function<void(lt::storage_error const&)> h, lt::disk_job_flags_t) override {
		auto p = store->make(int(r.piece), size_t(files->piece_size(r.piece))); memcpy(p->data + r.start, buf, size_t(r.length)); p->mark(r.start, r.length); if (store->wrote) store->wrote();
		later([h = std::move(h)] { h({}); }); return false;
	}
	void async_hash(lt::storage_index_t, lt::piece_index_t i, lt::span<lt::sha256_hash> v2, lt::disk_job_flags_t, std::function<void(lt::piece_index_t, lt::sha1_hash const&, lt::storage_error const&)> h) override {
		auto p = store->get(int(i)); int const n2 = v2.empty() ? 0 : files->piece_size2(i);
		if (!p) { later([=] { h(i, {}, gone()); }); return; }
		work([this, p, i, n2, v2, h = std::move(h)]() mutable {   // `v2` points into what `h` owns: `h` may only be moved, a copy would leave `v2` pointing at memory that is already given back
			for (int k = 0, off = 0; off < n2 && k < int(v2.size()); ++k, off += lt::default_block_size) v2[k] = lt::hasher256(lt::span<char const>(p->data + off, std::min(lt::default_block_size, n2 - off))).final();
			lt::sha1_hash const s = lt::hasher(lt::span<char const>(p->data, std::ptrdiff_t(p->size))).final(); later([h = std::move(h), i, s] { h(i, s, {}); });
		});
	}
	void async_hash2(lt::storage_index_t, lt::piece_index_t i, int off, lt::disk_job_flags_t, std::function<void(lt::piece_index_t, lt::sha256_hash const&, lt::storage_error const&)> h) override {
		auto p = store->get(int(i)); lt::sha256_hash s; if (p) s = lt::hasher256(lt::span<char const>(p->data + off, std::min(lt::default_block_size, files->piece_size2(i) - off))).final();
		later([=] { h(i, s, p ? lt::storage_error() : gone()); });
	}
	void async_clear_piece(lt::storage_index_t, lt::piece_index_t i, std::function<void(lt::piece_index_t)> h) override { store->drop(int(i)); later([=] { h(i); }); }
	void async_move_storage(lt::storage_index_t, std::string p, lt::move_flags_t, std::function<void(lt::status_t, std::string const&, lt::storage_error const&)> h) override { later([=] { h(lt::status_t{}, p, {}); }); }
	void async_release_files(lt::storage_index_t, std::function<void()> h) override { if (h) later(std::move(h)); }
	void async_check_files(lt::storage_index_t, lt::add_torrent_params const*, lt::aux::vector<std::string, lt::file_index_t>, std::function<void(lt::status_t, lt::storage_error const&)> h) override { later([=] { h(lt::status_t{}, {}); }); }
	void async_stop_torrent(lt::storage_index_t, std::function<void()> h) override { if (h) later(std::move(h)); }
	void async_rename_file(lt::storage_index_t, lt::file_index_t i, std::string n, std::function<void(std::string const&, lt::file_index_t, lt::storage_error const&)> h) override { later([=] { h(n, i, {}); }); }
	void async_delete_files(lt::storage_index_t, lt::remove_flags_t, std::function<void(lt::storage_error const&)> h) override { store->clear(); later([=] { h({}); }); }
	void async_set_file_priority(lt::storage_index_t, lt::aux::vector<lt::download_priority_t, lt::file_index_t> p, std::function<void(lt::storage_error const&, lt::aux::vector<lt::download_priority_t, lt::file_index_t>)> h) override { later([=] { h({}, p); }); }
	void update_stats_counters(lt::counters&) const override {}
	std::vector<lt::open_file_state> get_status(lt::storage_index_t) const override { return {}; }
	void abort(bool) override { dispatch_group_wait(g, DISPATCH_TIME_FOREVER); }
	void submit_jobs() override {}
	void settings_updated() override {}
	void free_disk_buffer(char* b) override { free(b); }
	void free_multiple_buffers(lt::span<char*> v) override { for (char* b : v) free(b); }
};

struct Reader { int64_t pos = 0, len = 0; bool waiting = false, peek = false; };

struct Stream {
	std::shared_ptr<Store> store = std::make_shared<Store>(); std::unique_ptr<lt::session> ses; lt::torrent_handle tor; std::string stateFile;
	std::mutex m; std::condition_variable cv; std::set<int> good; std::set<Reader*> readers; Reader peek, soon; std::set<int> socks; std::vector<std::thread> clients;
	std::atomic<bool> stop{false}; int state = 0, wanted = -1, port = 0, listener = -1; std::string name, error; StreamStatus last{};
	int64_t cap = 0, size = 0, offset = 0; int plen = 0, first = 0, end = 0; int64_t play = 0; std::map<int, int> asked; int lead = -1; std::set<int> dated; std::map<int, float> coming; int64_t look = -1; bool started = false; std::thread loop, accepting, seeking; int64_t indexA = -1, indexZ = -1;   // where the index of an MP4 lies; A below 0: not found yet, or none

	bool const trace = getenv("TRACE"); Clock::time_point const born = Clock::now(); long long since() const { return std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - born).count(); }
	vault::FilmRef disk; std::string key; std::set<int> lifted; int64_t reused = 0;   // pieces that came from the disk: the library doesn't know about them
	bool here(int p) const { return good.count(p) || (disk && disk->has(p - first)); }
	/// Brings a piece back from the disk. Never call it while holding `m`.
	bool lift(int p) { vault::FilmRef d; { std::lock_guard l(m); if (state != 1 || !disk || good.count(p)) return false; d = disk; } int const i = p - first; if (!d->has(i)) return false; auto x = std::make_shared<Piece>(size_t(d->length(i))); if (!vault::Vault::one().load(d, i, x->data)) return false; x->mark(0, int(x->size));
		{ std::lock_guard l(m); if (good.count(p)) return true; store->put(p, x); good.insert(p); lifted.insert(p); reused += int64_t(x->size); } cv.notify_all(); return true; }
	int pieceAt(int64_t p) const { return int((offset + p) / plen); }

	std::shared_ptr<lt::torrent_info const> info; vault::Label label;
	/// The list of files from last time. A torrent that starts with it and wants nothing yet counts as finished: it tells the trackers so, and they send nobody. So it introduces itself without the list, like the first time, and gets it a moment later.
	std::shared_ptr<lt::torrent_info const> late; bool whole = false; Clock::time_point called = Clock::now(); int calls = 0;
	/// Something is needed and hardly anybody is there: asks again who shares it, soon at first and then more and more rarely.
	void call() { bool need; { std::lock_guard l(m); need = state == 1 && cap > 0 && last.peers < 4 && !coming.empty(); } if (!need) { if (last.peers >= 8) calls = 0; return; }
		if (Clock::now() - called < std::chrono::seconds(std::min(120, 8 << std::min(calls, 4)))) return; called = Clock::now(); ++calls; tor.force_reannounce(0); tor.force_dht_announce(); }
	bool boxed = false, sought = false;   // boxed: an MP4. sought: its index has been found, or there is none
	bool indexed(int p) const { return indexA >= 0 && p >= pieceAt(indexA) && p <= pieceAt(indexZ - 1); }
	/// Everything that opens the film is here.
	bool opens() const { if (state != 1 || !here(first) || !here(end - 1) || (boxed && !sought)) return false; if (indexA >= 0) for (int p = pieceAt(indexA); p <= pieceAt(indexZ - 1); ++p) if (!here(p)) return false; return true; }
	/// A few bytes from anywhere, as soon as they come. The download of the film stays where it is.
	bool take(int64_t pos, int64_t n, unsigned char* out) { Reader me; me.pos = pos; me.len = n; me.waiting = me.peek = true; { std::lock_guard l(m); readers.insert(&me); } int64_t done = 0; int turn = 0;
		while (done < n && !stop) { int const p = pieceAt(pos + done); lift(p); int64_t const in = (offset + pos + done) % plen; if (auto d = store->get(p)) if (int64_t const k = std::min(n - done, d->run(in)); k > 0) { memcpy(out + done, d->data + in, size_t(k)); done += k; continue; } if (turn++ % 5 == 0) aim(); std::unique_lock l(m); cv.wait_for(l, std::chrono::milliseconds(100)); }
		{ std::lock_guard l(m); readers.erase(&me); } return done == n; }
	/// An MP4 keeps its index in one piece, mostly at the end and often many megabytes long. Without all of it nothing plays, so it is found first and counts as part of the start.
	void seek() {
		{ std::unique_lock l(m); while (!stop && (state != 1 || cap <= 0)) { if (state == 2) return; cv.wait_for(l, std::chrono::milliseconds(200)); } if (stop || !boxed) return; }
		int64_t pos = 0, a = -1, z = -1; for (int n = 0; n < 64 && pos + 16 <= size; ++n) { unsigned char h[16]; if (!take(pos, 16, h)) return; int64_t const s = vault::box(h, size - pos); if (s < 8) break; if (memcmp(h + 4, "moov", 4) == 0) { a = pos; z = std::min(size, pos + s); break; } pos += s; }
		std::lock_guard l(m); sought = true; indexA = a; indexZ = z; if (disk) { int64_t const in = offset - int64_t(first) * plen; if (a < 0) disk->tail = 0; else if (a < size / 2) { disk->lead = in + z; disk->tail = 0; } else disk->tail = disk->size - (in + a); disk->dirty = true; }
		if (trace) printf("  [%5lld ms] index at %lld, %lld KB\n", since(), (long long)a, (long long)(z - a) >> 10); cv.notify_all();
	}
	/// Pieces that are only in memory go to the disk too. The first time there was no room for them, or it was too busy.
	void mend(int most) { std::vector<std::pair<int, PieceRef>> l; vault::FilmRef d; { std::lock_guard g(m); if (!disk || state != 1) return; d = disk; for (int p : store->list()) if (p >= first && p < end && good.count(p) && !d->has(p - first)) if (auto x = store->get(p); x && int64_t(x->size) >= d->length(p - first)) { l.emplace_back(p - first, x); if (int(l.size()) >= most) break; } } for (auto& [i, x] : l) vault::Vault::one().put(d, i, x->data, x); }
	/// A place on the disk, only once the film is really opened. Call it holding `m`.
	void settle() {
		auto const& ti = info; if (!ti || disk) return; disk = vault::Vault::one().enter(key, std::min(ti->layout().total_size(), int64_t(end) * plen) - int64_t(first) * plen, plen);
		if (disk) { if (!boxed) disk->tail = 0; else if (disk->tail == 0 && disk->lead == 0) disk->tail = -1; }
		if (disk && access((disk->path + ".torrent").c_str(), F_OK) != 0) { auto const in = ti->info_section(); std::ofstream o(disk->path + ".torrent", std::ios::binary); o << "d4:info"; o.write(in.data(), long(in.size())); o << "e"; o.close(); chmod((disk->path + ".torrent").c_str(), 0600); }   // the list of files, so next time it opens without asking anyone
	}
	/// Only got ready: it knows who shares the film, is connected and has asked them for a turn, but fetches nothing of it. When Play comes, they answer at once.
	void greet() { auto sim = ses->native_handle(); std::weak_ptr<lt::aux::torrent> weak = tor.native_handle(); boost::asio::post(sim->get_context(), [weak] { if (auto t = weak.lock()) { int n = 0; for (auto* c : std::vector<lt::aux::peer_connection*>(t->begin(), t->end())) if (!c->is_disconnecting() && !c->is_connecting() && !c->in_handshake() && !c->is_interesting() && ++n <= 30) c->send_interested(); } }); }

	void ready(std::shared_ptr<lt::torrent_info const> ti) {   // the torrent's file list has arrived
		auto const& fs = ti->layout(); int best = -1; int64_t most = -1;
		auto video = [&](lt::file_index_t i) { std::string n(fs.file_name(i)); for (auto& c : n) c = char(tolower(c)); for (char const* e : {".mkv", ".mp4", ".m4v", ".mov", ".webm", ".avi", ".ts"}) if (n.size() > strlen(e) && n.compare(n.size() - strlen(e), strlen(e), e) == 0) return true; return false; };
		for (auto i : fs.file_range()) if (!fs.pad_file_at(i) && video(i) && fs.file_size(i) > most) { best = int(i); most = fs.file_size(i); }
		if (wanted >= 0 && wanted < fs.num_files()) best = wanted;
		std::lock_guard l(m); if (best < 0) { state = 2; error = "This torrent has no video."; cv.notify_all(); return; }
		lt::file_index_t const f(best); size = fs.file_size(f); offset = fs.file_offset(f); plen = fs.piece_length(); name = std::string(fs.file_name(f)); first = pieceAt(0); end = pieceAt(size - 1) + 1; { std::string n = name; for (auto& c : n) c = char(tolower(c)); for (char const* e : {".mp4", ".m4v", ".mov"}) if (n.size() > 4 && n.compare(n.size() - 4, 4, e) == 0) boxed = true; } info = ti; if (cap > 0) settle();
		state = 1; cv.notify_all();
	}

	// MARK: exact aim. The library fills a piece from its start, up to 16 MB before the byte the film needs. This asks for the needed blocks themselves, in order.
	struct Aim { int64_t last = -1, look = -1; std::map<lt::piece_block, Clock::time_point> when; std::atomic<bool> queued{false}; std::atomic<int> giving{0}; }; std::shared_ptr<Aim> aiming = std::make_shared<Aim>();
	void aim() {
		std::vector<std::pair<int64_t, int64_t>> spans; bool waits = false, glance = false; int64_t front = -1, look = -1;
		{
			std::lock_guard l(m); if (state != 1) return; look = this->look; std::vector<Reader> all; for (auto* r : readers) all.push_back(*r);
			auto rank = [](Reader const& r) { return r.waiting && !r.peek ? 0 : r.peek ? 1 : 2; };   // a picture for the timeline is small, so it goes before read-ahead, but never before a film that waits
			std::stable_sort(all.begin(), all.end(), [&](auto& a, auto& b) { return rank(a) < rank(b); });
			for (auto& r : all) { if (r.pos >= size || (r.peek && (waits || !r.len))) continue; if (!r.peek && r.waiting) waits = true; if (r.peek) glance = true; else if (front < 0) front = offset + r.pos; spans.emplace_back(offset + r.pos, offset + std::min(size, r.pos + (r.peek ? std::min<int64_t>(r.len, 2 << 20) : 4 << 20))); }
		}
		if (spans.empty() || aiming->queued.exchange(true)) return;
		auto sim = ses->native_handle(); std::weak_ptr<lt::aux::torrent> weak = tor.native_handle(); auto a = aiming; auto st = store; auto dk = disk; int const pl = plen, f0 = first;
		boost::asio::post(sim->get_context(), [=] { a->queued = false; if (auto t = weak.lock()) steer(*t, *a, *st, dk.get(), f0, spans, waits, glance && !waits, front, look, pl); });
	}
	/// Runs on the network thread.
	static void steer(lt::aux::torrent& t, Aim& a, Store& st, vault::Film const* disk, int first, std::vector<std::pair<int64_t, int64_t>> const& spans, bool waits, bool glance, int64_t front, int64_t look, int plen) {
		if (!t.has_picker() || !t.valid_metadata()) return; auto& picker = t.picker(); int const B = 16384; auto const now = Clock::now();
		std::vector<lt::piece_block> need; std::set<lt::piece_block> keep;
		for (auto& [from, to] : spans) for (int64_t at = from / B * B; at < to; at += B) { int const p = int(at / plen), b = int(at % plen) / B; lt::piece_index_t const pi(p); if ((disk && disk->has(p - first)) || picker.have_piece(pi) || b >= picker.blocks_in_piece(pi)) continue;
			if (auto r = st.get(p); r && r->got[size_t(b)].load()) continue; lt::piece_block const k(pi, b); if (picker.is_downloaded(k) || !keep.insert(k).second) continue; need.push_back(k); }
		if (need.empty()) return;
		struct Peer { lt::aux::peer_connection* c; double rate; int load; bool sent = false; }; std::vector<Peer> peers;
		for (auto* c : std::vector<lt::aux::peer_connection*>(t.begin(), t.end())) { if (c->is_disconnecting() || c->is_connecting() || c->has_peer_choked() || c->no_download()) continue; double const rate = double(std::max(c->statistics().download_payload_rate(), 48 << 10)); c->max_out_request_queue(std::clamp(int(rate * .4 / B) + 1, 4, 200)); peers.push_back({c, rate, 0}); }   // nobody is asked for more than .4 s ahead, so a jump never waits long
		a.giving = int(peers.size()); if (peers.empty()) return;
		bool const jumped = waits && (a.last < 0 || front < a.last || front > a.last + (12 << 20)); if (front >= 0 && (waits || front > a.last)) a.last = front;
		bool const turned = glance && look >= 0 && look != a.look; if (turned || look < 0) a.look = look;
		if (jumped || turned) { a.when.clear();   // everything asked for elsewhere is called off, so the new place has the whole connection
			for (auto& p : peers) { std::vector<lt::piece_block> drop; for (auto& q : p.c->download_queue()) if (!q.not_wanted && !q.timed_out && !keep.count(q.block)) drop.push_back(q.block); for (auto& q : p.c->request_queue()) if (!keep.count(q.block)) drop.push_back(q.block); for (auto& k : drop) if (!p.c->is_disconnecting()) p.c->cancel_request(k, true); } }
		std::map<lt::piece_block, std::vector<lt::aux::peer_connection*>> has; int off = 0; for (auto& p : peers) { p.load = int(p.c->request_queue().size()); for (auto& x : p.c->download_queue()) if (x.not_wanted || x.timed_out) ++off; else ++p.load; for (auto* q : {&p.c->download_queue(), &p.c->request_queue()}) for (auto& x : *q) if (!x.not_wanted && !x.timed_out) has[x.block].push_back(p.c); }
		static bool const trace = getenv("TRACE"); int added = 0; int n = 0; for (auto& k : need) { bool const first = n++ < 12; auto h = has.find(k); bool const asked = h != has.end() || picker.is_requested(k), late = (waits || glance) && first && asked && h != has.end() && h->second.size() < 2 && a.when.count(k) && now - a.when[k] > std::chrono::milliseconds(350);
			if (asked && !late) { a.when.try_emplace(k, now); if ((waits || glance) && n <= 24 && h != has.end()) for (auto& p : peers) if (p.c == h->second.front() && !p.c->is_disconnecting() && p.c->make_time_critical(k)) p.sent = true; continue; }
			Peer* best = nullptr; double soon = 1e9; for (auto& p : peers) { if (p.c->is_disconnecting() || !p.c->has_piece(k.piece_index) || p.load >= std::clamp(int(p.rate * .5 / B), 3, 200)) continue; if (late && std::find(h->second.begin(), h->second.end(), p.c) != h->second.end()) continue; double const e = (p.load + 1) / p.rate; if (e < soon) { soon = e; best = &p; } }
			if (!best) { if (late) continue; break; }
			if (best->c->add_request(k, late ? lt::aux::peer_connection::time_critical | lt::aux::peer_connection::busy : lt::aux::peer_connection::time_critical)) { ++best->load; ++added; best->sent = true; a.when[k] = now; } else best->load += 1; }
		if (trace && waits) printf("      aim%s: %d peers, %d blocks needed, %d asked now, %d called off still coming\n", jumped ? " JUMPED" : "", int(peers.size()), int(need.size()), added, off);
		if (trace && waits) { auto& k = need[0]; printf("        %5lld front %d/%d req %d:", (long long)std::chrono::duration_cast<std::chrono::milliseconds>(now.time_since_epoch()).count() % 100000, int(k.piece_index), k.block_index, int(picker.is_requested(k))); for (auto& p : peers) { int i = 0, at = -1, rq = -1; for (auto& x : p.c->download_queue()) { if (x.block == k) at = i; ++i; } i = 0; for (auto& x : p.c->request_queue()) { if (x.block == k) rq = i; ++i; } printf(" [%d+%d/%d %dK%s%s]", int(p.c->download_queue().size()), int(p.c->request_queue().size()), p.c->desired_queue_size(), int(p.rate) >> 10, at >= 0 ? (" AT " + std::to_string(at)).c_str() : "", rq >= 0 ? (" RQ " + std::to_string(rq)).c_str() : ""); } printf("\n"); }
		for (auto& p : peers) if (p.sent && !p.c->is_disconnecting()) p.c->send_block_requests();
		for (auto it = a.when.begin(); it != a.when.end();) if (!keep.count(it->first)) it = a.when.erase(it); else ++it;
	}

	std::atomic<int64_t> beyond{0};   // how much of the film lies ready without a gap, from where it is being read
	int64_t wish = 0;   // somebody wants this film ready for later: so much from `play` on
	bool resting = false;   // a phone: load a long stretch at once, then leave the network alone until a third of it is left. Topping up without end keeps the radio awake for a whole film
	/// Decides what to keep, what to fetch and what to drop. Runs whenever something changes.
	void plan() {
		if (std::vector<int> off; [&] { std::lock_guard l(m); if (cap > 0 || asked.empty()) return false; for (auto& a : asked) off.push_back(a.first); asked.clear(); lead = -1; dated.clear(); coming.clear(); return true; }()) {   // laid aside: what is here stays, nothing more comes
			tor.clear_piece_deadlines(); std::vector<std::pair<lt::piece_index_t, lt::download_priority_t>> none; for (int p : off) none.emplace_back(lt::piece_index_t(p), lt::dont_download); tor.prioritize_pieces(none); }
		if (!whole) return;   // nothing can be asked for before the library has the list too
		std::map<int, int> want; std::vector<int> urgent; int leadNow; int64_t speed;
		{
			std::lock_guard l(m); if (state != 1 || cap <= 0) return; speed = last.speed;
			int const head = std::max(1, int((4 << 20) / plen)), tail = std::max(1, int((6 << 20) / plen)), budget = std::max(8, int(cap / plen));
			auto pinned = [&](int p) { return p < first + head || p >= end - tail || indexed(p) || (boxed && !sought); };   // whoever reads the index isn't watching there
			for (auto* r : readers) if (int p = pieceAt(r->pos); !r->peek && !pinned(p)) play = r->pos;
			auto const heldList = store->list(); std::set<int> const held(heldList.begin(), heldList.end());
			if (!started) { started = true; for (int64_t b = 0; b < (2 << 20); b += plen) for (int p : {first + int(b / plen), end - 1 - int(b / plen)}) if (p >= first && p < end && !here(p)) started = false; }
			bool hungry = !started; for (auto* r : readers) if (!r->peek && r->waiting && !here(pieceAt(r->pos))) hungry = true;   // someone is waiting: put all bandwidth into the next few pieces
			look = -1; if (!hungry && peek.len && readers.count(&peek)) { bool enough = true; for (int64_t b = 0; b <= (24 << 20) && play + b < size; b += plen) if (!here(pieceAt(play + b))) enough = false; if (enough) { look = peek.pos; hungry = true; } }   // the film has plenty, so a picture for the timeline may have the whole connection for a moment
			int const at = pieceAt(play), room = std::max(4, budget - head - tail), back = room / 5, ahead = room - back;
			for (int i = 0; i < head; ++i) want[first + i] = 6;                  // file header and seek index stay in memory
			for (int i = 0; i < tail; ++i) want[end - 1 - i] = 6;
			if (indexA >= 0) for (int p = pieceAt(indexA); p <= pieceAt(indexZ - 1); ++p) want[p] = 6;
			for (int p = std::max(first, at - back); p < at; ++p) want[p] = 1;   // a little of the past, for short rewinds
			int64_t const most = disk ? vault::Vault::one().limit() : 0, reach = disk && cap > (100 << 20) || disk && wish > 0 ? std::max(std::min<int64_t>(int64_t(1) << 30, most / (vault::Vault::one().lean ? 2 : 4)), std::min(wish, most / 10 * 9)) : 0;   // with room on the disk it reads on far beyond what memory holds
			if (disk) disk->play = offset + play - int64_t(first) * plen;
			if (vault::Vault::one().lean && reach > (96 << 20)) { int64_t run = 0; for (int p = at; p < end && run < reach && here(p); ++p) run += plen; beyond = run; bool const done = at + run / plen >= end; if (hungry || (!done && run < (wish > 0 ? reach - 4 * int64_t(plen) : reach / 3))) resting = false; else if (done || run >= reach - 2 * int64_t(plen)) resting = true; } else resting = false;
			for (int i = 0, used = 0; used < ahead && at + i < end && (i < ahead || i * int64_t(plen) < reach); ++i) { if (disk && disk->has(at + i - first) && (!held.count(at + i) || i * int64_t(plen) > (48 << 20))) continue; if (resting && !here(at + i)) continue; ++used; if (hungry && i * int64_t(plen) >= (4 << 20) && !held.count(at + i)) continue; want[at + i] = i * int64_t(plen) < (24 << 20) ? 7 : i < ahead / 2 ? 5 : 3; if (look >= 0 && !here(at + i)) want[at + i] = 0; }
			bool real = false; for (auto* r : readers) if (!r->peek && r->waiting && !here(pieceAt(r->pos))) real = true;   // the player's own requests always beat a guess
			std::set<int> seen; for (auto* r : readers) if (r->waiting && !(r->peek && real)) for (int i = 0; i < (!r->peek ? 2 : r->len ? pieceAt(std::min(size - 1, r->pos + r->len - 1)) - pieceAt(r->pos) + 1 : std::max(2, int((3 << 20) / plen))); ++i) { int p = pieceAt(r->pos) + i; if (p < end && seen.insert(p).second) { want[p] = 7; if (!here(p)) urgent.push_back(p); } }
			for (int i = 0; i * int64_t(plen) < (4 << 20) || i < 2; ++i) { int p = at + i; if (p < end && !here(p) && seen.insert(p).second) urgent.push_back(p); }
			for (int i = 0; i * int64_t(plen) < (2 << 20) || i < 1; ++i) { int p = end - 1 - i; if (p > at && !here(p) && seen.insert(p).second) urgent.insert(urgent.begin() + std::min<long>(1 + i, long(urgent.size())), p); }   // the seek index is at the end: fetch both ends together
			if (indexA >= 0) for (int p = pieceAt(indexA), k = 0; p <= pieceAt(indexZ - 1) && k < 12; ++p) if (!here(p) && seen.insert(p).second) urgent.insert(urgent.begin() + std::min<long>(1 + k++, long(urgent.size())), p);   // all of an MP4's index, before anything further on
			leadNow = urgent.empty() ? -1 : urgent.front();
			coming.clear(); for (auto& [p, v] : want) if (!here(p)) coming[p] = v >= 7 ? .8f : v >= 3 ? .55f : .3f; for (int p : urgent) coming[p] = 1;   // for the pulse under the timeline
			for (int p : heldList) if (!want.count(p)) { good.erase(p); if (lifted.erase(p)) store->drop(p); else tor.evict_piece(lt::piece_index_t(p)); asked.erase(p); }
			for (auto it = want.begin(); it != want.end();) if (lifted.count(it->first) || (!good.count(it->first) && here(it->first))) it = want.erase(it); else ++it;   // what is on the disk isn't asked for
		}
		std::vector<std::pair<lt::piece_index_t, lt::download_priority_t>> change;
		for (auto& [p, v] : want) if (auto it = asked.find(p); it == asked.end() || it->second != v) { change.emplace_back(lt::piece_index_t(p), lt::download_priority_t(uint8_t(v))); asked[p] = v; }
		for (auto it = asked.begin(); it != asked.end();) if (!want.count(it->first)) { change.emplace_back(lt::piece_index_t(it->first), lt::dont_download); it = asked.erase(it); } else ++it;
		if (!change.empty()) tor.prioritize_pieces(change);
		if (leadNow != lead) {   // the most urgent pieces are asked for from the fastest peers, several at once if needed
			lead = leadNow; std::set<int> now(urgent.begin(), urgent.end()); for (int p : dated) if (!now.count(p) && want.count(p)) tor.reset_piece_deadline(lt::piece_index_t(p)); dated = now;
			int const each = int(std::clamp<int64_t>(int64_t(plen) * 1000 / std::max<int64_t>(speed, 1 << 20), 100, 4000)); int ms = each; if (!started) for (int p : urgent) { tor.set_piece_deadline(lt::piece_index_t(p), ms); ms += each; }   // realistic times: hopeless ones make libtorrent fetch things twice
			for (int p : urgent) if (auto it = want.find(p); it != want.end()) asked[p] = 7;
		}
	}

	// A phone pays for every packet. TCP is left to the system, while uTP is taken apart packet by packet in here. To begin with everybody is welcome, or a film would take seconds longer to start; once a good stretch of the film lies ready, nobody new comes in over uTP. And while loading rests, next to nothing is sent out either, or the radio would never sleep.
	int mode = -1, well = 0; bool packets = true; Clock::time_point planned{};
	bool pressed() { std::lock_guard l(m); if (!started || (!resting && beyond < (48 << 20))) return true; for (auto* r : readers) if (r->waiting) return true; return false; }
	void ease(bool pressing) {
		if (!vault::Vault::one().lean) return; { std::lock_guard l(m); well = !pressing && last.peers >= 20 && (resting || beyond > (64 << 20)) ? std::min(well + 1, 40) : pressing ? 0 : std::max(0, well - 1); }
		if (bool const open = well < (packets ? 20 : 4); open != packets) { packets = open; lt::settings_pack p; p.set_bool(lt::settings_pack::enable_outgoing_utp, open); p.set_bool(lt::settings_pack::enable_incoming_utp, open); ses->apply_settings(p); }
		int const now = resting ? 1 : 0; if (now != mode) { mode = now; lt::settings_pack p; p.set_int(lt::settings_pack::upload_rate_limit, resting ? 16 << 10 : 192 << 10); ses->apply_settings(p); }
	}
	void run() {
		auto stats = Clock::now(); bool const lean = vault::Vault::one().lean;
		while (!stop) {
			bool const pressing = !lean || pressed(); if (!pressing) std::this_thread::sleep_for(std::chrono::milliseconds(60));   // nobody waits: take the news in handfuls
			ses->wait_for_alert(std::chrono::milliseconds(resting ? 250 : 30)); std::vector<lt::alert*> v; ses->pop_alerts(&v);
			for (auto* a : v) {
				if (auto* p = lt::alert_cast<lt::piece_finished_alert>(a)) { std::lock_guard l(m); int const i = int(p->piece_index); if (auto x = store->get(i)) { good.insert(i); lifted.erase(i); if (disk && i >= first && i < end && int64_t(x->size) >= disk->length(i - first)) vault::Vault::one().put(disk, i - first, x->data, x); } if (trace && since() < 14000) printf("  [%5lld ms] piece %d (of %d-%d, %d KB each)\n", since(), int(p->piece_index), first, end - 1, plen >> 10); cv.notify_all(); }
				else if (lt::alert_cast<lt::metadata_received_alert>(a)) { whole = true; if (auto ti = tor.torrent_file()) ready(ti); }
				else if (auto* e = lt::alert_cast<lt::torrent_error_alert>(a)) { std::lock_guard l(m); state = 2; error = e->message(); cv.notify_all(); }
				else if (auto* s = lt::alert_cast<lt::state_update_alert>(a)) for (auto& t : s->status) { std::lock_guard l(m); last.peers = t.num_peers; last.seeds = t.num_seeds; last.speed = t.download_payload_rate; last.received = t.total_payload_download; last.wasted = t.total_redundant_bytes + t.total_failed_bytes; if (trace && since() < 14000) printf("  [%5lld ms] %d connected, %d known, %d KB/s, %lld KB in, %d good pieces\n", since(), t.num_peers, t.list_peers, t.download_payload_rate >> 10, (long long)t.total_payload_download >> 10, int(good.size())); }
			}
			if (Clock::now() - stats > std::chrono::milliseconds(trace ? 250 : 500)) { stats = Clock::now(); ses->post_torrent_updates(); if (whole) call(); mend(4); ease(pressing); bool idle; { std::lock_guard l(m); idle = cap <= 0 && state == 1; } if (idle) greet(); }
			if (late && since() > 400) { auto const in = late->info_section(); if (!whole) tor.set_metadata(lt::span<char const>(in.data(), in.size())); late = nullptr; }
			if (!pressing && Clock::now() - planned < std::chrono::milliseconds(300)) continue;
			planned = Clock::now(); plan(); if (whole) aim();
		}
	}

	// MARK: local server
	static bool sendAll(int s, char const* b, size_t n) { while (n) { ssize_t k = ::send(s, b, n, 0); if (k <= 0) return false; b += k; n -= size_t(k); } return true; }
	static bool hungUp(int s) { pollfd p{s, POLLIN, 0}; if (poll(&p, 1, 0) <= 0) return false; char c; return (p.revents & (POLLHUP | POLLERR)) || recv(s, &c, 1, MSG_PEEK | MSG_DONTWAIT) == 0; }
	void serve(int s) {
		std::string req; char buf[4096];
		while (!stop) {
			size_t e; while ((e = req.find("\r\n\r\n")) == std::string::npos) { ssize_t k = recv(s, buf, sizeof buf, 0); if (k <= 0 || req.size() > 65536) return; req.append(buf, size_t(k)); }
			std::string h = req.substr(0, e); req.erase(0, e + 4); bool const headOnly = h.rfind("HEAD", 0) == 0, quiet = h.find(" /peek/") < 8; for (auto& c : h) c = char(tolower(c));
			{ std::unique_lock l(m); while (state == 0 && !stop) { cv.wait_for(l, std::chrono::milliseconds(200)); if (hungUp(s)) return; } if (state != 1 || stop) { l.unlock(); char const* r = "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"; sendAll(s, r, strlen(r)); return; } }
			int64_t a = 0, z = size - 1; bool part = false; if (auto r = h.find("range: bytes="); r != std::string::npos) { part = true; char const* p = h.c_str() + r + 13; char* q; if (*p == '-') a = std::max<int64_t>(0, size - strtoll(p + 1, nullptr, 10)); else { a = strtoll(p, &q, 10); if (*q == '-' && isdigit(q[1])) z = std::min(z, int64_t(strtoll(q + 1, nullptr, 10))); } }
			if (a > z) { std::string r = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */" + std::to_string(size) + "\r\nContent-Length: 0\r\n\r\n"; if (!sendAll(s, r.data(), r.size())) return; continue; }
			std::string r = std::string("HTTP/1.1 ") + (part ? "206 Partial Content" : "200 OK") + "\r\nContent-Type: application/octet-stream\r\nAccept-Ranges: bytes\r\nContent-Length: " + std::to_string(z - a + 1) + "\r\n" + (part ? "Content-Range: bytes " + std::to_string(a) + "-" + std::to_string(z) + "/" + std::to_string(size) + "\r\n" : "") + "\r\n";
			if (!sendAll(s, r.data(), r.size())) return; if (headOnly) continue;
			auto const asked = Clock::now(); if (trace) printf("  [%5lld ms] wants %lld-%lld of %lld\n", since(), (long long)a, (long long)z, (long long)size);
			Reader me; me.pos = a; me.peek = quiet; me.len = quiet ? 256 << 10 : 0;   // a quiet reader never moves the download away from the film
			 { std::lock_guard l(m); readers.insert(&me); } bool ok = true;
			while (ok && me.pos <= z && !stop) {
				int const p = pieceAt(me.pos); PieceRef data; int64_t const start = (offset + me.pos) % plen; int64_t here = 0;   // each block is used as it arrives
				if (!store->get(p)) lift(p);
				{ std::unique_lock l(m); while (!stop) { if ((data = store->get(p))) { here = good.count(p) ? int64_t(data->size) - start : data->run(start); if (here > 0) break; } if (disk && !good.count(p) && disk->has(p - first)) { l.unlock(); lift(p); l.lock(); if (good.count(p)) continue; }   // dropped from memory in between: the disk still has it
					if (!me.waiting) { me.waiting = true; if (!quiet) { l.unlock(); aim(); l.lock(); continue; } } cv.wait_for(l, std::chrono::milliseconds(100)); if (hungUp(s)) { ok = false; break; } } me.waiting = false; }
				if (trace && !quiet && me.pos == a) printf("  [%5lld ms] first bytes at %lld after %lld ms, %lld KB into piece %d, %d of %d blocks here\n", since(), (long long)a, (long long)std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - asked).count(), (long long)start >> 10, p, data ? data->blocks.load() : 0, data ? int(data->got.size()) : 0);
				if (!ok || !data || here <= 0) break; int64_t const n = std::min<int64_t>(std::min<int64_t>(here, z - me.pos + 1), 1 << 20);
				ok = label.send(me.pos, reinterpret_cast<char const*>(data->data + start), size_t(n), [&](char const* b, size_t k) { return sendAll(s, b, k); }); std::lock_guard l(m); me.pos += n;
			}
			{ std::lock_guard l(m); readers.erase(&me); } if (trace) printf("  [%5lld ms] got %lld KB from %lld in %lld ms%s\n", since(), (long long)(me.pos - a) >> 10, (long long)a, (long long)std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - asked).count(), ok ? "" : " (closed early)"); if (!ok) return;
		}
	}
	void listen() {
		while (!stop) { int s = accept(listener, nullptr, nullptr); if (s < 0) { if (stop) return; usleep(10000); continue; } int one = 1; setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
			std::lock_guard l(m); if (stop) { ::close(s); return; } socks.insert(s); clients.emplace_back([this, s] { serve(s); std::lock_guard l(m); socks.erase(s); ::close(s); }); }
	}
};

lt::settings_pack settings() {
	using S = lt::settings_pack; S p;
	p.set_int(S::alert_mask, int(uint32_t(lt::alert_category::error | lt::alert_category::status | lt::alert_category::piece_progress)));
	p.set_int(S::connections_limit, 220); p.set_int(S::connection_speed, 250); p.set_int(S::torrent_connect_boost, 200); p.set_bool(S::smooth_connects, false);
	p.set_int(S::peer_connect_timeout, 4); p.set_int(S::handshake_timeout, 6); p.set_int(S::request_timeout, 8); p.set_int(S::piece_timeout, 6); p.set_int(S::min_reconnect_time, 5);
	p.set_int(S::max_out_request_queue, 24);   // what was asked for before a jump still arrives first, so little is asked for ahead
	 p.set_int(S::request_queue_time, 1); /* short queues, so urgent pieces never wait behind read-ahead */ p.set_int(S::whole_pieces_threshold, 5); p.set_bool(S::strict_end_game_mode, false);
	p.set_int(S::upload_rate_limit, 1 << 20); p.set_bool(S::close_redundant_connections, false); p.set_bool(S::announce_to_all_trackers, true); p.set_bool(S::announce_to_all_tiers, true);
	p.set_bool(S::enable_upnp, false); p.set_bool(S::enable_natpmp, false);   // never changes the router
	if (getenv("TEST_PEERS")) p.set_bool(S::allow_multiple_connections_per_ip, true);
	p.set_int(S::stop_tracker_timeout, 0); p.set_int(S::max_queued_disk_bytes, 32 << 20);
	p.set_str(S::dht_bootstrap_nodes, "dht.libtorrent.org:25401,router.bittorrent.com:6881,router.utorrent.com:6881,dht.transmissionbt.com:6881");
	return p;
}
}

extern "C" void* stream_open(char const* hash, char const* trackers, int file, int64_t capacity, char const* state_file) {
	auto* s = new Stream; s->cap = capacity; s->wanted = file; s->stateFile = state_file ? state_file : "";
	try {
		lt::session_params sp;
		if (std::ifstream f(s->stateFile, std::ios::binary); f) { std::vector<char> b((std::istreambuf_iterator<char>(f)), {}); try { sp = lt::read_session_params(b, lt::session::save_dht_state); } catch (...) {} }   // known DHT nodes make starting faster
		sp.settings = settings(); if (capacity <= 0) sp.settings.set_int(lt::settings_pack::connections_limit, 60); else if (vault::Vault::one().lean) sp.settings.set_int(lt::settings_pack::connections_limit, 90); if (vault::Vault::one().lean) { using S = lt::settings_pack; sp.settings.set_int(S::upload_rate_limit, 192 << 10); sp.settings.set_int(S::unchoke_slots_limit, 4); }
		auto store = s->store; store->wrote = [s] { s->cv.notify_all(); }; sp.disk_io_constructor = [store](lt::io_context& io, lt::settings_interface const&, lt::counters&) { return std::make_unique<MemoryDisk>(io, store); };
		s->ses = std::make_unique<lt::session>(std::move(sp));
		lt::add_torrent_params p = lt::parse_magnet_uri(std::string("magnet:?xt=urn:btih:") + hash); p.save_path = "/nonexistent";
		std::shared_ptr<lt::torrent_info const> known; { std::string h; for (char const* c = hash; *c && h.size() < 64; ++c) if (isalnum((unsigned char)*c)) h += char(tolower(*c)); s->key = "t-" + h + "-" + (file < 0 ? std::string("x") : std::to_string(file)); auto& v = vault::Vault::one();
			if (v.on()) if (std::ifstream f(v.dir + "/" + s->key + ".torrent", std::ios::binary); f) { std::vector<char> b((std::istreambuf_iterator<char>(f)), {}); lt::error_code ec; auto ti = std::make_shared<lt::torrent_info>(lt::span<char const>(b.data(), long(b.size())), ec, lt::from_span); if (!ec && ti->info_hashes().get_best() == p.info_hashes.get_best()) known = ti; } }   // seen before: its list of files is here
		std::string t = trackers ? trackers : ""; size_t i = 0; while (i < t.size()) { size_t j = t.find('\n', i); if (j == std::string::npos) j = t.size(); std::string x = t.substr(i, j - i); if (x.rfind("tracker:", 0) == 0) x = x.substr(8); if (x.rfind("udp://", 0) == 0 || x.rfind("http", 0) == 0) p.trackers.push_back(x); i = j + 1; }
		if (p.trackers.empty()) p.trackers = {"udp://tracker.opentrackr.org:1337/announce", "udp://open.stealth.si:80/announce", "udp://tracker.torrent.eu.org:451/announce"};
		p.flags |= lt::torrent_flags::default_dont_download; p.flags |= lt::torrent_flags::sequential_download; p.flags &= ~(lt::torrent_flags::auto_managed | lt::torrent_flags::paused);
		s->tor = s->ses->add_torrent(p); if (known) { s->late = known; s->ready(known); }
		if (char const* e = getenv("TEST_PEERS")) for (int i = 0; i < atoi(e); ++i) s->tor.connect_peer(lt::tcp::endpoint(lt::make_address("127.0.0.1"), std::uint16_t(47100 + i)));   // the private test film
	} catch (std::exception const& e) { s->state = 2; s->error = e.what(); }
	s->listener = socket(AF_INET, SOCK_STREAM, 0); sockaddr_in a{}; a.sin_family = AF_INET; a.sin_addr.s_addr = htonl(INADDR_LOOPBACK); socklen_t n = sizeof a;
	if (bind(s->listener, reinterpret_cast<sockaddr*>(&a), n) == 0 && ::listen(s->listener, 16) == 0 && getsockname(s->listener, reinterpret_cast<sockaddr*>(&a), &n) == 0) s->port = ntohs(a.sin_port);
	s->accepting = std::thread([s] { s->listen(); }); if (s->state != 2) s->loop = std::thread([s] { s->run(); }), s->seeking = std::thread([s] { s->seek(); });   // also when the list of files is known from the start: this thread is what fetches the film
	return s;
}
extern "C" void stream_room(void* p, int64_t capacity) { auto* s = static_cast<Stream*>(p); bool woke; { std::lock_guard l(s->m); woke = s->cap <= 0 && capacity > 0; s->cap = capacity; if (woke && s->state == 1) s->settle(); } if (woke && s->ses) { lt::settings_pack p; p.set_int(lt::settings_pack::connections_limit, vault::Vault::one().lean ? 90 : 220); s->ses->apply_settings(p); } }
extern "C" int stream_port(void* p) { return static_cast<Stream*>(p)->port; }
extern "C" StreamStatus stream_status(void* p) {
	auto* s = static_cast<Stream*>(p); std::lock_guard l(s->m); StreamStatus r = s->last; r.received += s->reused; r.state = s->state; r.size = s->size; r.giving = s->aiming->giving; { std::lock_guard k(s->store->m); r.held = s->store->held; r.peak = s->store->peak; }
	strlcpy(r.name, s->name.c_str(), sizeof r.name); strlcpy(r.error, s->error.c_str(), sizeof r.error); return r;
}
extern "C" void stream_have(void* p, int64_t const* b, int n, float* out) {
	auto* s = static_cast<Stream*>(p); std::lock_guard l(s->m); auto v = s->store->list(); std::set<int> const some(v.begin(), v.end());
	for (int i = 0; i < n; ++i) { out[i] = 0; if (s->state != 1) continue; int const a = std::clamp(s->pieceAt(b[i]), s->first, s->end - 1), z = std::clamp(s->pieceAt(std::max(b[i], b[i + 1] - 1)), a, s->end - 1); float sum = 0; for (int k = a; k <= z; ++k) { if (s->here(k)) sum += 1.f; else if (some.count(k)) if (auto r = s->store->get(k)) sum += r->part(); } out[i] = sum / float(z - a + 1); }
}
extern "C" void stream_next(void* p, int64_t const* b, int n, float* out) {
	auto* s = static_cast<Stream*>(p); std::lock_guard l(s->m); auto v = s->store->list(); std::set<int> const some(v.begin(), v.end());   // begun but not whole: arriving right now
	for (int i = 0; i < n; ++i) { out[i] = 0; if (s->state != 1) continue; int const a = std::clamp(s->pieceAt(b[i]), s->first, s->end - 1), z = std::clamp(s->pieceAt(std::max(b[i], b[i + 1] - 1)), a, s->end - 1); for (auto it = s->coming.lower_bound(a); it != s->coming.end() && it->first <= z; ++it) if (!s->here(it->first)) out[i] = std::max(out[i], some.count(it->first) ? 1.f : it->second); }
}
/// The film jumps here now. Fetching starts at once, before the player has asked.
extern "C" void stream_jump(void* p, int64_t pos) {
	auto* s = static_cast<Stream*>(p); { std::lock_guard l(s->m); if (s->state != 1 || pos < 0 || pos >= s->size) return; s->soon = Reader{pos, 0, true, false}; s->readers.insert(&s->soon); s->play = pos; } s->aim();
}
extern "C" int64_t stream_lead(void* p, int64_t pos) {
	auto* s = static_cast<Stream*>(p); std::lock_guard l(s->m); if (s->state != 1 || pos < 0 || pos >= s->size) return 0; int const i = s->pieceAt(pos); if (s->here(i)) return 0; int64_t const in = (s->offset + pos) % s->plen;
	if (auto r = s->store->get(i)) { if (r->run(in) > 0) return 0; return std::max<int64_t>(0, in - r->run(0)); } return in;
}
extern "C" void stream_hint(void* p, int64_t pos, int64_t length) {
	auto* s = static_cast<Stream*>(p); { std::lock_guard l(s->m); if (pos < 0) s->readers.erase(&s->soon); if (pos < 0 || pos >= s->size) { s->readers.erase(&s->peek); return; }
	s->peek.pos = pos; s->peek.len = length; s->peek.waiting = s->peek.peek = true; s->readers.insert(&s->peek); if (s->state != 1) return; } s->aim();
}
extern "C" int64_t stream_read(void* p, int64_t pos, int64_t length, char* out) {
	auto* s = static_cast<Stream*>(p); int64_t done = 0;
	while (done < length) {
		int back = -1; { std::lock_guard l(s->m); if (s->state == 1 && pos + done < s->size) if (int const i = s->pieceAt(pos + done); !s->good.count(i) && s->here(i)) back = i; } if (back >= 0) s->lift(back);
		PieceRef data; int64_t start = 0; { std::lock_guard l(s->m); if (s->state != 1 || pos + done >= s->size) break; int const i = s->pieceAt(pos + done); if (!(data = s->store->get(i))) break; start = (s->offset + pos + done) % s->plen; length = std::min(length, s->size - pos); }
		int64_t const n = std::min<int64_t>(data->run(start), length - done); if (n <= 0) break; memcpy(out + done, data->data + start, size_t(n)); done += n;
	}
	return done;
}
extern "C" int64_t stream_run(void* p, int64_t pos) {
	auto* s = static_cast<Stream*>(p); std::lock_guard l(s->m); if (s->state != 1 || pos < 0 || pos >= s->size) return 0; int64_t at = pos;
	while (at < s->size) { int const i = s->pieceAt(at); int64_t const in = (s->offset + at) % s->plen; if (s->here(i)) { at += s->plen - in; continue; } if (auto r = s->store->get(i)) at += r->run(in); break; }
	return std::min(at, s->size) - pos;
}
extern "C" int64_t stream_kept(void* p, int64_t pos) {
	auto* s = static_cast<Stream*>(p); std::lock_guard l(s->m); if (s->state != 1 || !s->disk || pos < 0 || pos >= s->size) return 0; int64_t at = pos; while (at < s->size && s->disk->has(s->pieceAt(at) - s->first)) at += s->plen - (s->offset + at) % s->plen; return std::min(at, s->size) - pos;
}
extern "C" int stream_opens(void* p) { auto* s = static_cast<Stream*>(p); std::lock_guard l(s->m); return s->opens() ? 1 : 0; }
extern "C" void stream_want(void* p, int64_t pos, int64_t bytes) { auto* s = static_cast<Stream*>(p); std::lock_guard l(s->m); if (pos < 0) { s->wish = 0; return; } s->wish = bytes; if (s->state == 1 && pos < s->size) s->play = pos; }
extern "C" void stream_key(void* p, char* out, int n) { strlcpy(out, static_cast<Stream*>(p)->key.c_str(), size_t(n)); }
extern "C" void stream_label(void* p, int64_t at, char const* word) { static_cast<Stream*>(p)->label.set(at, word); }
extern "C" void stream_close(void* p) {
	auto* s = static_cast<Stream*>(p); auto t0 = Clock::now(); bool const trace = getenv("CLOSE_TRACE"); auto mark = [&](char const* w) { if (trace) printf("  close: %s at %lld ms\n", w, (long long)std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - t0).count()); };
	{ std::lock_guard l(s->m); s->stop = true; for (int x : s->socks) shutdown(x, SHUT_RDWR); } s->cv.notify_all();
	shutdown(s->listener, SHUT_RDWR); ::close(s->listener); if (s->accepting.joinable()) s->accepting.join(); mark("listener"); if (s->loop.joinable()) s->loop.join(); if (s->seeking.joinable()) s->seeking.join(); mark("loop"); s->mend(64); for (auto& t : s->clients) t.join(); mark("clients");
	if (s->ses) {
		if (!s->stateFile.empty()) try { auto b = lt::write_session_params_buf(s->ses->session_state(lt::session::save_dht_state), lt::session::save_dht_state); std::ofstream(s->stateFile, std::ios::binary).write(b.data(), long(b.size())); } catch (...) {}
		mark("state"); if (s->tor.is_valid()) s->ses->remove_torrent(s->tor); auto rest = s->ses->abort(); s->ses.reset(); mark("abort"); { auto wait = std::move(rest); } mark("session");
	}
	vault::Vault::one().leave(s->disk); delete s;
}

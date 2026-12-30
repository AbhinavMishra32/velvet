#!/usr/bin/env python3
"""Takes the parts of the Mac app that the phone shares, straight from ../Sources, into Shared/. Never edit Shared/ by hand.
Stops with an error when something it looks for is gone, so a change on the Mac never goes missing here unnoticed."""
import pathlib, re, sys
here = pathlib.Path(__file__).resolve().parent; mac = here.parent / "Sources"; out = here / "Shared"; out.mkdir(exist_ok=True)

def block(text, start, nth=0):
    """A whole declaration, with the comments right above it. Braces inside strings and comments don't count."""
    hits = [m.start() for m in re.finditer("^" + re.escape(start), text, re.M)]
    if len(hits) <= nth: sys.exit(f"port: '{start}' ({nth}) not found")
    a = i = hits[nth]; depth = 0; begun = False; n = len(text)
    while i < n:
        c = text[i]
        if text.startswith("//", i): i = text.find("\n", i); continue
        if c == '"': i = string(text, i); continue
        if c == "{": depth += 1; begun = True
        elif c == "}":
            depth -= 1
            if begun and depth == 0: i += 1; break
        i += 1
    while True:
        p = text.rfind("\n", 0, a - 1) + 1
        if a > 0 and text[p:a].startswith("///"): a = p
        else: break
    return text[a:i]

def string(t, i):
    i += 1
    while t[i] != '"':
        if t[i] == "\\":
            if t[i + 1] == "(":
                i += 2; d = 1
                while d:
                    if t[i] == '"': i = string(t, i); continue
                    d += (t[i] == "(") - (t[i] == ")"); i += 1
                continue
            i += 2; continue
        i += 1
    return i + 1

plan = {
    "Catalog.swift": ["struct Title:", "extension Title {", "struct Loose:", "enum Catalog {", ("extension CGImage {", 0), "final class Images {", "extension Images {", "final class ImageBox:", "enum Motion {", ("extension CGImage {", 1)],
    "Shelf.swift": ["struct Row:", "extension Title {"],
    "Shelves.swift": ["enum Shelves {"], "Alike.swift": None, "Wiki.swift": None,
    "Clips.swift": ["struct Short:", "enum Shorts {"],
    "Preview.swift": ["enum Trailers {"],
    "Honours.swift": ["struct Honour:"], "Refill.swift": ["@MainActor final class Cushion:"],
    "Page.swift": ["struct Facts:", "extension CGImage {"],
    "Sources.swift": ["struct Source:", "struct Raw:", "struct Version:", "struct Kin:", "struct Episode:", "final class Finder:", "private extension String {"],
    "Episodes.swift": ["final class Guide:", "extension Episode {", "enum Seasons {"],
    "Library.swift": None, "Debrid.swift": None, "Tmdb.swift": None, "Asker.swift": None,   # services of your own: where films come from, and what is known about them
    "Diary.swift": ["struct Visit:", "extension Last {", "final class Diary:"],
    "Player.swift": ["struct Last:", "struct DoubleD:", "final class Torrent:"], "Tracks.swift": ["struct Track:", "struct Cue:", "final class Captions:"], "Media.swift": None, "Engine.swift": None, "Kept.swift": None,
    "Light.swift": None, "Depth.swift": None, "Dolby.swift": None, "Dawn.swift": ["struct Coil", "final class Sky {"], "Swell.swift": None, "Tape.swift": ["final class Ear {", "final class Voice {"],
    "Usher.swift": None, "Pass.swift": None, "Lantern.swift": None, "Reverie.swift": None, "Chime.swift": None, "Salon.swift": None,   # asking for a film
    "Home.swift": ["struct Press:"], "Sidebar.swift": ["struct Smoke<"],
    "Bench.swift": None, "Splice.swift": None, "Table.swift": None, "Score.swift": None, "Stems.swift": None, "Scope.swift": None, "Foley.swift": None, "Director.swift": None, "Hearsay.swift": None, "Making.swift": None, "Loom.swift": None, "Projector.swift": None, "Screening.swift": None, "Foyer.swift": None,   # the film pieces, live in the talk
    "Pages.swift": None,   # a page of its own for every film that was found
    "Disc.swift": None, "Tongues.swift": None, "Ledger.swift": None, "TrueHD.swift": None, "Atmos.swift": None,   # discs, languages, and what a service was asked
    "Later.swift": None,   # films that get ready while you look around
    "Reel.swift": None, "Onward.swift": ["struct Part:", "enum Parts {"], "Warm.swift": None,
}
swaps = [
    ("NSWorkspace.shared.accessibilityDisplayShouldReduceMotion", "UIAccessibility.isReduceMotionEnabled"),
    ("FileManager.default.homeDirectoryForCurrentUser", "URL(fileURLWithPath: NSHomeDirectory())"),
    ("(Browser.shared?.coming.first { $0.id == t.id }?.show ?? t, e)", "(t, e)"), ("Premiere.forget(); ", ""),
    ("Not supported on this Mac", "Not supported yet"), ("Application Support/AtmosCinema", "Application Support/VelvetMobile"), ("AtmosCinema/pictures", "VelvetMobile/pictures"),   # never the Mac app's own history and sources
    ("macOS 27.0, *", "iOS 27.0, *"), ("AnyShapeStyle(Paper.ink)", "AnyShapeStyle(.white)"),
    ("r.timeoutInterval = 60;", "r.timeoutInterval = 900;"),   # a torrent may still be looking for people; who gives up is decided in the player, by whether anything arrives
    # a phone holds fewer pictures than a Mac, and lets go of them when a film starts
    ("init() { cache.totalCostLimit = 96 << 20 }", "func empty() { cache.removeAllObjects() }\n    init() { cache.totalCostLimit = Lean.old ? 96 << 20 : Lean.pictures }\n    func slim(_ on: Bool) { cache.totalCostLimit = on ? 40 << 20 : Lean.pictures }"), ("diskCapacity: 400 << 20", "diskCapacity: 120 << 20"), ("up to 400 MB", "up to 120 MB"),
]
used = set()
for f, parts in plan.items():
    t = (mac / f).read_text(); heads = "\n".join(re.findall(r"^import (?!AppKit).*$", t, re.M))
    body = re.sub(r"^import .*$", "", t, flags=re.M) if parts is None else "\n".join(block(t, *(p if isinstance(p, tuple) else (p,))) for p in parts)
    if f == "Episodes.swift":   # a wheel over the seasons: only the Mac has one
        k = body.index("    /// A sideways swipe turns"); body = body[:k] + body[body.index("    // MARK: room on the page"):]
    if f in ("Swell.swift", "Tape.swift"): heads += "\nimport CoreAudio"
    body = re.sub(r"\bBench\b", "Lanes", body)   # on the phone that is the name of the test stand
    if f == "Reel.swift": body = re.sub(r"\bReel\b", "Strip", body)   # the phone's player has that name already
    RICH = """/// An iPad with a chip of the M2's kind or newer has the room of a Mac, so there the lens works in full resolution and with more light in every disc.
    static let able: Bool = { var u = utsname(); uname(&u); let m = withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }; return (m.hasPrefix("iPad") || ProcessInfo.processInfo.environment["FINE"] == "1") && ProcessInfo.processInfo.environment["FINE"] != "0" && shared.device.supportsFamily(.apple8) }()
    static var rich = able, cost = 0.0   // cost: how long the chip took for a frame of the last change
    /// Asked before each change, never during one: a hot iPad, or one that could not keep up, gets the lighter lens.
    static func weigh() { let p = ProcessInfo.processInfo; if cost > 0.0135 { late += 1 } else if cost > 0 { late = 0 }; cost = 0; rich = able && late < 2 && p.thermalState.rawValue < 2 && !p.isLowPowerModeEnabled }
    private static var late = 0   // one slow change can have had other reasons, two in a row don't
    static var wide: Int { rich ? 2560 : 1920 }"""
    if f == "Light.swift":   # a phone's screen is smaller and its memory too, so the lens works on smaller sheets
        dim = " - 0.42 * b.glow * (1.0 - s);"   # the lamp only ever adds light: the picture keeps its exposure through every change
        if dim not in body: sys.exit("port: the lamp's dimming moved in Light.swift")
        body = body.replace(dim, ";")
        for a, b in [("static let wide = 2560", RICH), ("min(1920, Int(e.width))", "min(Self.rich ? 1920 : 1440, Int(e.width))"), ("W = min(1600, t.width)", "W = min(Self.rich ? 1920 : 1280, t.width)"), ("min(1920, t.width)", "min(Self.rich ? 2560 : 1440, t.width)"),
                     ("let w = b.focus > 3.2 ? 640 : 1024,", "let w = Self.rich ? (b.focus > 3.2 ? 1024 : 1536) : b.focus > 3.2 ? 640 : 1024,"), ('size = w == 1024 ? "" : "s"', 'size = b.focus > 3.2 ? "s" : ""'),
                     ("W > 800.0 ? 104.0 : 64.0", "W > 1200.0 ? 176.0 : W > 800.0 ? 104.0 : 64.0"), ("film.get_width() > 800 ? 0.150 : 0.185", "film.get_width() > 1200 ? 0.115 : film.get_width() > 800 ? 0.150 : 0.185")]:
            if a not in body: sys.exit(f"port: Light.swift no longer has '{a}'")
            body = body.replace(a, b)
    for a, b in swaps:
        if a in body: used.add(a); body = body.replace(a, b)
    new = f"// Made by port.py from Sources/{f}. Change it there.\n{heads}\nimport UIKit\n\n{body}\n"; p = out / ("Mac" + f)
    if not p.exists() or p.read_text() != new: p.write_text(new)
for a, _ in swaps:
    if a not in used: sys.exit(f"port: nothing left to replace for '{a}'")
import shutil
model = here / "Phone" / "depth.mlmodelc"   # how near everything in a picture is: Apple's small model, the same as on the Mac
if not model.exists(): shutil.copytree(mac.parent / "Resources" / "depth.mlmodelc", model)

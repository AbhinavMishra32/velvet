# Velvet: plan and design notes

A native Mac app with an Apple TV-style interface, real Dolby Atmos, and add-ons in the open Stremio format.

## Rules
- **Lightweight.** No Electron and no built-in browser. SwiftUI and Apple's own player only.
- Video is decoded in hardware and never re-encoded when Apple's player supports the format.
- Helper processes (FFmpeg, streaming server) run only during playback and stop with it.
- What has been fetched stays on this Mac, in one folder in Caches with a size limit set in Settings (`Engine/vault.hpp`, `Kept.swift`). Nothing is fetched twice, and 4 GB of the disk always stay free.
- **Everything inside the app.** libtorrent, OpenSSL and FFmpeg ship inside AtmosCinema.app. Running it never needs Homebrew, Stremio or any other install. The build fails if anything links outside the app or macOS.
- **One window.** The player opens over the current page in the same window. Back returns to the same place. No separate player window.
- **Only movement.** No fades, dissolves or page transitions. Everything travels from one place to another, and goes back the way it came.
- Memory and CPU use are measured at every step, and a step isn't done if they get worse without a good reason.
- The badge shows what is really playing, read from the audio itself, never from the file name.

## Direction
Its own app, not a Stremio client. No account, no Stremio branding, nothing synced. It understands the open Stremio add-on format, so any add-on works by pasting its link.

## Steps
1. **Player** (seeking done; subtitles, Atmos and Dolby Vision checks to do)
2. **Add-ons, version list, smart Play**
3. **Torrent engine (working, Sintel tested; larger 4K files to test):** libtorrent, pieces held in a small memory buffer around the playhead, and every whole one also in the store on the disk. Personal, non-commercial project, so TorrServer's (GPL) cache design can be reused; if the app is ever shared, GPL terms apply to any code taken from it.
4. **Library:** Continue Watching, resume, next episode, own folders. Stored only on this Mac.
5. **Sound panel** and polish

## Known limits
- Apple controls speaker placement for Atmos, so distance and immersion only apply to 5.1 and 7.1.
- Apple has no TrueHD decoder. Those tracks play as 7.1 without height.
- Rebuilding the engine needs Homebrew's boost and openssl headers on this Mac. Running the app doesn't.

## Testing
Use generated clips and freely available Atmos and HDR demo clips.

## Design now
- Home is the `Wall`, full window, with the name of each row in white at the corner of its film. The even rows (`Shelf`) are gone and kept in `Ideas/home-3-shelf`.
- **Sidebar** (`Sidebar.swift`): one surface with two shapes, our own, in the look of macOS 27: edge to edge, the Mac's `.sidebar` material sampled from the films beneath it, never floating with a gap (that was Tahoe) and never grey glass. Sizes measured on Apple's TV app: 220 wide, rows 32, text 13, headings 17. ⌃⌘S or its button lets it roll up and flow to the top, where Home opens into the four kinds of films; the bar follows the wall. Over a film it is away and comes back from its edge. The left form has places and what you haven't finished, never categories. Earlier looks, all rejected: `Ideas/dock-1` (glass bubbles), `strip-1` (pictures), `panel-1` (picture behind it), `words-1` (large words on black).
- **A film's page** (`Page.swift`) scrolls. The picture stays behind all of it and melts into its own colours from below (`glow`, made once per film, dark enough for white and grey text). First screen: title, kind, story, Play, versions, and right under them Trailers & Clips (`Clips.swift`; a click switches, a click on the running one opens it in the whole window; the old clip rests on what is nearest until the new one is loaded), or the episode strip, which is liked and stays as it is. Below: cast and crew with photos (a click finds everything they made), ratings and awards, More Like This, about, information, and what the chosen version gives you. No boxes, no second background.
- **Trailers** (`Preview.swift`): the film in front of you, on the wall and on its page, changes from artwork into its trailer through the same real lens as the player (`Pull.swift`), only quicker, after a moment of rest. Sound is one answer for all trailers. Sound and more room are at the top right. Black bars that are part of the video are cropped, the first seconds and the credits are skipped. It never stops: it goes round again with a pull of focus, tries other sources when one stands still, and runs again after a film. It is one player for the whole app and it holds still when the window is covered. Off in Settings under Video, Autoplay Trailers.
- **Name and icon**: the app is called Velvet. The identifier `local.atmoscinema` and the folder `Application Support/AtmosCinema` keep the old name, so settings, history and sources stay. The icon is a curved screen of dark glass with one sweep of light in it, drawn by `Design/Icon.swift`; no ribs, no scenery, no play button (all rejected).
- **Opening** (`Opening.swift`): the app opens out of its icon. A spark draws the light into the glass, the light parts, the films are behind it. 4.8 s with the name the first time, 1.6 s after that, not on the way back into a film and not with reduced motion. It has its own thread, catches no clicks, and any key or click goes straight in. "Play Opening" in the menu shows it again.
- **History** (`Diary.swift`): every sitting with title, episode, place, time and the version it was played in, only on this Mac (`history/`). Continuing uses the same version. The next episode is looked up near the end of the one before, in the copy that carries on best: same pack, then the add-on's own series mark, then the same makers, then the same formats and size.
- **The History page** (`Past.swift`) is evenings, not a list. One evening fills the window (it lasts until five in the morning), and a film is in it once, however often you left and came back. The films stand in a strip in the order you saw them, each as the frame you left it at, wider for the time you gave it; the one under the pointer unfolds and the picture behind comes into focus. Scrolling, or up and down, leads to other evenings; sideways goes along the strip. The lights at the top right are all evenings, taller for longer ones. Dark frames are developed brighter and lose their black bars; a black one is replaced by the film's artwork. Clearing everything is in Settings.
- Episodes go by their own names: "A Tricki Case" large, "All Creatures Great & Small · Season 1 · Episode 4" small. Seasons use their real names where they have one (TVmaze).
- Settings and History are pages of their own. Settings (`Settings.swift`) are in the app's own look: everything on one scrolling page on black in the light of the last film, drawn like a cinema app and not like System Settings: names of the parts large on the left, open lines on the right with what is chosen said in a word, the line under the pointer lit. No cards, no icon tiles, no switches, no pages behind it, no second sidebar. The glass always follows macOS; there is no setting for it.
- **Wall and search** (`Shelves.swift`): up to 18 rows of 30 titles out of the whole catalogue, no title twice, refreshed every 12 hours. Search understands names, people, kinds and years ("90s horror", "tom hanks").
- Where things come from: titles, pictures and people from Stremio's catalogue (its newer half, `cinemeta-live`, has photos and roles; the older one dates and awards), trailers by Trailerio, a public Stremio add-on. Only the number of the title is sent.
- Glass: Liquid Glass only on small floating controls, always with a dark layer beneath it (`Smoke`). The app is always dark, whatever the Mac is set to: in light mode the glass turned pale grey (rejected).
- **Versions** (the round button beside Play): a short panel. One word per choice (Recommended, Sharpest, Best Sound, Fastest, Smaller, Your Pick), format badges under it, size and peers on the right. No sentences. More opens the full list: six and a half rows, fixed columns, no Surround badge. Taller was rejected as too long. The synopsis leaves to the left and the cast to the right, whole, before the panel stands there. Copies are sorted once, when they arrive. Earlier panels: `Ideas/versions-1` to `versions-3`, all rejected.
- Play turns into Apple's Continue button when a title is unfinished: play sign, small bar, time left, no words.
- **Continue** (`goOn` in `main.swift`, `Warm.swift`): plays the same file at the same place at once, without asking the add-ons first. An unfinished torrent is made ready while you rest on it or open its page. Its list of files and what was already loaded come from the store; only what is missing needs the network. Films played before the store existed start the normal way once. A direct link still waits for its server to answer once.
- **Continue Watching in the sidebar:** the row opens the page, at the episode you were in. Only the play sign on the picture goes straight on.
- **Opening** (`Overture.swift`, `arrive` and `emerge` in `Player.swift`): the trailer goes on playing behind the loading words, or the artwork stands there, both clear and gently dimmed, for as long as the film loads. Only when the film really runs, the lens of the jump carries the running trailer into it. Black first pictures are passed over. Back leaves the trailer running on the page. Format logos no longer fly in (rejected, `Ideas/logos-1`), they are only at their place in the player. Earlier: `Ideas/opening-1`.
- **Back into the page** (`homeward` in `Player.swift`): the same lens the other way round. The film goes out of focus, the page's trailer clears out of it from near to far, and the words rise into place. As soon as the page stands there itself (`net.landed`), nothing more is drawn behind it.
- **Sound of the change** (`Swell.swift`): made on the spot from the film or trailer itself, from its music and room, never its voices (centre channel in surround, macOS voice isolation in stereo). The trailer stays loud until the change has risen out of it, then melts away, voices first. No pitch moves up or down anywhere (`Play.bend`, 0; the vinyl slowdown and the falling deep tone were rejected). Along the timeline the same, much quieter, with no boom and no swoop. At full blur, before the new scene is here, it draws back into an even bed; after about 3 s it recedes into silence and the new scene breathes it back in. MKV and stereo MP4.
- **Sheen**: exposure in stops with a film-like roll-off into the room above white, the rest of the scene a little darker. Films in pure Dolby Vision (profile 5) are turned into ordinary light first (`Dolby.swift`), or they would be green and purple.
- **Slow lines** (`pump` in `Player.swift`): the film starts with the first piece, about 4 s, instead of waiting until Apple's player trusts the line. After running dry it waits for a bigger cushion. The trailer goes back over what is loaded instead of standing still, and rests while another app is in front.
- **What is kept** (`Engine/vault.hpp`): one sparse file per film in equal pieces, each with a check sum, and a small map beside it. A piece that goes gives its space back at once (hole punching). Torrents by hash, links by size and first bytes, because links change; no link is ever written down. Who goes first when it is full: films watched to the end, then what lies behind you, then films not used for longest; where you go on, and every film's beginning and index, go last. Torrents read ahead up to 1 GB when there is room. A known torrent opens with nobody sharing it. Automatic is half of what is free, at most 40 GB. Direct links are read through this Mac's own small server, which keeps them on the way.
- **Ready before Play** (`Warm.swift`): the film in front of you has its sharers found and connected and its file list read, one film at a time, nothing of the film fetched or written. Going on lets go of it.
- **The new place first** (`listen(ahead:)`, `Swell.room`): up to 10 s of the background of where you jump to, without voices, is heard under the blur before the picture is there. In the change itself there are no voices at all: only moments between the words are used, because the echo of a removed voice sounded dreamy (rejected). A trailer fades with its voices untouched. The sound of a jump has its full weight for 3 s, then steps back to about a third. A jump within 2 s of the last one is at 30 %, all there after 5 s. Each change differs (`Mood`), never in pitch.
- **Knocks and clicks** (`Voice.soften`): sudden hits are taken down to the level around them before a sound is stretched or repeated for the change, so nothing ticks. The film's own sound is never touched.
- **When the film stops by itself, or a jump takes longer than 4 s** (`Refill.swift`): one piece of glass comes down from the top edge with a few words and one line of light, and leaves the same way, in one movement. Under the pointer it opens: the last 20 s of what comes in as a curve, a fine line for what the film uses, speed and peers.
- **A better version** (`Better.swift`): after 3 s of standing still it asks the add-ons again, ranks (picture and sound against what can really be delivered; when the line itself is the limit, only what fits it), and opens the best ones out of sight at the very second, one after the other. Only one that is proven ready is offered. Switch or Return crosses at once, a chevron opens the others. Other cuts of a film are refused, their seconds don't match. Never by itself.
- **Episodes in the player** (`Reach.swift`): an Apple TV shelf over the film. The one in front is told by light alone, the others a stop darker (tilting and growing was rejected). **Skip and next** (`Onward.swift`): skip recap, intro and credits, from the file's own chapters, introdb.app and TheIntroDB (what Stremio Enhanced's plugin reads; its format only, none of its GPL code). Films too, but their credits only when it is known where they end, because of scenes after them. When the two lists disagree, what several people sent wins, then TheIntroDB. The next episode is loaded before the end and comes in through the lens.
- Player shows the output device icon and format logos directly on the picture, without explanations.
- Small panels open in about a quarter of a second.
- Player: large title and controls directly on the picture; only small pieces are glass.
- Audio: switching prepares the new track first, then swaps at the same moment.
- Subtitles: read from the film along with the video, or from add-ons. OpenSubtitles is built in and is asked only when the list is opened.
- Converted video goes through named pipes, never files. The early fetch while dragging never competes with the player's own requests.

## Still to do
- Picture subtitles (PGS), TrueHD and DTS sound, faster jumps to parts that aren't loaded.
- Try audio and subtitle switching on a real 4K torrent; trackpad feel.
- Age ratings: none of the open sources used has them.

## Player, 25 Dec
- Window takes the film's own shape while it plays (no black areas), and its old shape back afterwards. Full screen keeps the screen's shape. Black bars recorded into a file are found from the timeline pictures (several must agree; the narrowest seen wins) and cropped.
- Top: Back. Lower left: title with format logos. Lower right: download (torrents), audio and subtitles as plain icons like the playback ones (a glass pill was rejected). Below: playback and timeline. No output device (removed on request). Hovering the timeline moves nothing.
- `Reel.swift`: timeline pictures. One keyframe read at its seek position, decoded by VideoToolbox at 480 px, kept as JPEG in memory (max 900 per film). Torrents: loaded parts are saved as they pass; others are fetched only with 12 s in reserve.
- After a click in the timeline, a button above the old spot goes back there. It leaves after 8 s.
- Timeline shading: loaded film is bright, moments with only a saved picture glow softly. Files on this Mac show neither.
- No knob on the timeline (tried, rejected): a plain bar that fills up to where you are.
- Hover preview of torrents shows vertical bars filling up (a thin line felt dead).
- Formats: one line of matching letters beside the title, Dolby symbol drawn as a shape. They show only what is really used.
- Settings: HDR on/off (Apple tone-maps to standard), Atmos and surround or stereo, spoken language, subtitles.
- In the player, HDR is switched on its own label, the voice track is chosen beside the subtitles (speech bubble), and the Atmos label opens the sound stage.
- The formats stand on the right with the other controls; what you get is also where you change it. The title stands alone.
- Loading has no bar. The words rise letter by letter and fill with light as the film loads; numbers roll.
- The version you choose is the one that plays. It is never swapped automatically; if it does not start, another is offered by name.
- Series: no menus. A season lies across the page as slices, one per episode; the one under the pointer unfolds. Seasons slide sideways. Old menu kept in Ideas/episodes-1-menu.
- Loading bars: light runs forward through what the engine is really asking for (stream_next); strong now, faint later, still when not wanted.
- Catching up: no spinner and no card. Dusk over the frame, light fills it as data arrives, then the film moves on (Dawn.swift). The preview card opens only for the pointer.
- Springs are named by purpose in Motion (push/lift, reach, panel/tuck, jump, rise/sink, travel). Leaving is always quicker and calmer than coming. First set kept in Ideas/springs-1.
- Only proud formats are badges (4K, HDR, Dolby). Stereo, surround and HD are only named inside the panels.
- No error screen. A version that fails brings the film's page back, one sentence says why, and Play holds the closest one. Nothing starts by itself.

## The jump, 26 Dec (the main show)
- Look (Abhinav's choice, 26 Dec): one camera lens. Focus walks slowly from the background towards you, then everything sinks into a deep blur with lamps opening into discs of light. In there the new scene comes in through the depth, farthest places first, its glowing parts a little earlier. The new scene is sharp first at its nearest thing, and the sharpness opens from there into the distance until it is the film itself: what is sharp stays sharp (27 Dec). The blur is one real lens (`pack`, `thick`, `fill` in Light.swift): lamps get back the strength the film cut off, every place throws a disc as large as it is out of focus, distances follow the picture's own outlines, discs narrow like a cat's eye towards the edges, the picture grows by up to 3 % as focus comes nearer, and the grain stays sharp. The old scene comes to rest on what is nearest and stays there until the new place is loaded; only then it drops into the deep blur. If there is a face, the last look rests on the largest one and follows it. The camera drifts by a hair as if held by hand, near things more than far ones (`held`), and bright lamps glow a little (`halo`). A sheen glides from front to back and catches on lit surfaces.
- One place for each control: `Sky.speed` (whole journey, 1.12), `walk` (0.20 a second while loading, 0.33 once the new scene is there), `loop` (sheen), `gain` in the shader (sheen strength, 0.38), `ring` / `defocus` (softness), `turned` (the change through the depth), `separation` in `ring` (how far near and far come apart).
- The depth must be seen working: focus takes its time inside the scene, what is far stays softer than what is near also in the deep blur, and the new scene comes in clearly from far to near.
- The trailer's distances are read live as well, like the film's.
- The players change places only once the picture is deep in the blur (`Sky.heavy`, at most 2.6 s), so the old scene never freezes in sight. This costs a quick jump about 0.4 s (4K film: 2.3 to 2.5 s until it moves, 1.95 s before).
- Rejected: cut-outs along the depth map, zoom or camera movement, grain, frames made by ML, blur everywhere at once (also one spring for the whole picture), a blur that hurries, slow motion, a low-to-high pitch at the start, bleached faces from too much sheen.
- Depth: Apple's small Depth Anything V2 (19 MB) on the Neural Engine, about 40 ms a frame, only during a jump, at one fixed place in Caches. A cut in the film resets its scale. New readings glide in over a few frames, otherwise the sheen flickers.
- Lens: Apple's own Cinematic lens (macOS 27) up to its limit, beyond that our own round, linear-light defocus at 960 wide, 640 in the deep blur.
- Black bars recorded into a film are taken off the picture and its distances before any blur (`trim` in `Light.swift`), otherwise their black runs into the top and bottom and the discs come out too tall. A disc takes the shape of the picture it is drawn on, never of the window.
- Our defocus takes 128 samples from finer copies (0.18 of the radius), so a lamp ends in a clear edge. `fill` closes the gaps between the samples, otherwise discs show a honeycomb. Past focus 3.2 the sheet is 640 wide instead of 960, to stay in time. Apple's lens is told which things stand in front of the focus (`side`), and their soft edge may lie over what is sharp (`seen`).
- Known and open: the smaller copies are averaged in screen values, not in real light. Small lamps lose about 70 % of their light in the deep blur, and it flickers as they move.
- Two players, also for MP4: the next one gets ready out of sight with its own layer under the picture from the start. A layer given to a running player often stays black. `Surface.look` replaces a layer that still has no picture.
- Sound (`Tape.swift`): only the film's own. The old scene sinks in pitch to silence, the new one starts muffled at its normal pitch and clears.
- Earlier looks are kept in `Ideas/`; `slow-focus-1-liked` is the first one Abhinav called nice.
- Open: timeline pictures where nothing is loaded still take 2 to 3 s on a slow connection.

## The light in the lens, 26 Dec
- **Sheen** (`lamp` in `Light.swift`): one soft lamp that travels through the scene, not a band at one distance. Every place gets a position in space from the soft depth. Surfaces catch the lamp by how near it is and which way they face; the air around it glows, added up exactly along the line of sight, and ends where something stands in front. That shows where it is without lines around things. It plays along what is already bright compared with the rest of the scene; dark things let it pass. Contrast follows it, taken only from the picture's own brightness. Highlights go above white where the screen can, on every film.
- Rejected: a band at one distance and anything that compares a place with its neighbours (`Ideas/sheen-edges-1`), both draw outlines.
- **Breathing** (`Sky.sigh`): where it has to wait fully blurred, only the softest part of the blur opens and closes, by about a twentieth over 6.4 s, with a touch of light. No single frame may stand out (`TEST_PART=breath TEST_JUMPS=1` finds the worst one; a cut in the film itself shows up there too).
- `TEST_PART=sheen` draws the lamp on still pictures, `TEST_SHADER` reads the light program from a file.

## Freezes to avoid
- Never ask Apple's player for the time, the chosen tracks or its state on the main thread while it loads. It can answer after a second.
- The sound output must be awake before the player starts (`Tape.warm`). Otherwise the player waits for it, and the app waits for the player.
- Ten seconds left or right in loaded film come out of memory, picture and sound, while the player catches up behind (`Relay`, `Quick`).
- On the timeline only the played part is bright. What is loaded is just a shade lighter than the empty bar, so it is never mistaken for where you are.
- The screen stays on while a film plays or loads (`Awake.swift`), and may sleep again when it is paused, over or minimised.
- Ten seconds left or right, when that part is loaded, is a clean cut with no blur at all. Only when it isn't loaded does the lens help over the wait.
- Far jumps, skipping intro or credits, and the next episode: the lens leaves focus slowly and finds it slowly, so both can be followed. Only the deep blur between is quick.
- When a film stops by itself because data is missing, its last picture stays sharp. A slow band of light glides over it again and again; the small glass says what is still needed. When the film goes on, the band on its way is finished over the running picture. Only a jump goes out of focus.
- **Jumps**: a place that is loaded is a plain cut, picture and sound, at any distance (`nip`). One that only the torrent has gets up to 1.2 s while the film runs on (`near`), then it is a cut too. Blur, light and sound of their own belong only to places that have to be fetched, and to the next episode.
- The light opens a change and closes it: one pass as the old scene leaves focus, one more (`last` in `Sky`) while the new picture still comes into focus, carried by the lens itself: strongest in the soft picture, with only a last glimmer as everything turns sharp.
- **A film begins** (`gatherFirst`) when its next 10 s are here, on a slow line up to 30 s; after 40 s of waiting it goes with 10.
- **Dolby Vision profile 5 in MP4** is often labelled `hvc1`, and macOS then shows green and purple. `Dolby.pure` finds the label, the local server sends `dvh1` in its place (`Label` in vault.hpp), the file on the disk stays as it is. Our own frames of such films use the curves in the RPU that macOS attaches to every frame.
- After reopening, `follow` must come after `open`: opening clears what belonged to the film before. The other way round there is no next episode and no Skip.
- The new place's own sound under the blur is only a breath until the new picture begins to show, and swells with it.
- The next episode is only got ready while this one has two minutes in reserve, and it gives the line back as soon as fewer than 45 seconds are left.
- **Sound stage** (`Room.swift`, `Stage.swift`): Dolby Atmos placed by Apple is the default. Ours (Cinema, Close, Hall, Dialogue, or moved by hand: Yours) takes the same 12 channels, adds a room, closeness and clear voices, and lets Apple's player do ears and head tracking. A streaming film doesn't give out its channels, so its sound runs a second time in step beside it (measured 0.0 ms apart), unheard while Apple's is chosen. That costs about a tenth of one core more, and makes changing instant and listening while paused possible.
- It never gives up on a film because too little has arrived yet: it tries again, and the panel says so while Apple's sound is still what you hear. Its player wants only 2 s in reserve (`preferredForwardBufferDuration`), otherwise it doesn't start on a slow line.
- **Listening to one sound** (`Room.alone`): paused, pointing at a sound plays up to its last 10 s from its place; the ring is its waveform and burns down. The stage feels the pointer itself (`Halo.Pane`), SwiftUI's hover let go too early.
- **The stage's picture** (`Halo.swift`): one Metal shader, built ahead of time so that opening the panel never waits for it.
- **Panels** (`Popout`, `Drop`): a drop of glass lifts off the button and widens into the panel. Only the glass changes shape; what is on it comes into focus.
- The blur at both ends of a change is slow: about 2.5 s out of focus and 4 s back.

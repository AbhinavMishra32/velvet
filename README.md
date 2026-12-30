<div align="center">

<img src=".github/media/icon.png" width="128" alt="Velvet's icon: a curved glass screen glowing in the dark">

# Velvet

**The Mac media player that feels like a cinema.**<br>
Native, open source, and works with Stremio add-ons.

[**Download for Mac**](https://github.com/AbhinavMishra32/velvet/releases/latest/download/Velvet.dmg) · [Website](https://abhinavmishra32.github.io/velvet/) · [Install](#install) · [How it works](#how-it-works)

[![Release](https://img.shields.io/github/v/release/AbhinavMishra32/velvet?style=flat-square&color=b3202c&label=release)](https://github.com/AbhinavMishra32/velvet/releases/latest)
![macOS 26 or later](https://img.shields.io/badge/macOS-26_or_later-111?style=flat-square&logo=apple)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-111?style=flat-square&logo=swift)
[![License: GPL-3.0](https://img.shields.io/github/license/AbhinavMishra32/velvet?style=flat-square&color=111)](LICENSE)

<img src=".github/media/transition.webp" width="100%" alt="Skipping ahead in Charade: the picture comes apart into layers by depth, blurs from back to front, and the next scene comes into focus">

*Skip ahead in any film, and Velvet racks focus into the next scene. This is what it sees while it does.*

</div>

<br>

Most players cut to black or show a spinner when you skip. Velvet works out how far away everything in the frame is, on your Mac, in real time, and pulls focus through the scene like a camera would.

That's the idea behind the whole app: **nothing should remind you that you're using software.**

<br>

<img src=".github/media/home.webp" width="100%" alt="Velvet's Home on a Mac, filled edge to edge with the artwork of Dune: Part Two">

<br><br>

<img src=".github/media/trailer.webp" width="100%" alt="The page of Dune: Part Two with its trailer running behind the title">

<br><br>

<img src=".github/media/film.webp" width="100%" alt="The page of Blade Runner 2049, with trailers and clips below the artwork">

<br><br>

<img src=".github/media/iphone.webp" width="100%" alt="Velvet on three iPhones, showing Spider-Man: Across the Spider-Verse, Blade Runner 2049 and Dune: Part Two">

<br>

## What makes it different

- **It pulls focus instead of cutting.** Skips, trailers and the way into a film all go through one depth-aware lens.
- **It plays the sound Apple can't.** Velvet has its own Dolby TrueHD decoder, written in Swift, and turns Atmos tracks from Blu-ray files into Apple's spatial format.
- **The room is yours.** Place the front, sides, back and ceiling around your head, or pick Cinema, Close, Hall or Dialogue.
- **Badges don't lie.** Dolby Vision and Atmos appear when they're really playing, not because the file name says so.
- **You can just ask.** Say what kind of evening it is, and Ask Velvet comes back with films and trailers. It uses your own ChatGPT account.
- **It's a real Mac app.** SwiftUI, Metal and the Neural Engine. No Electron, no web view, no Velvet account.

## Install

1. [Download Velvet](https://github.com/AbhinavMishra32/velvet/releases/latest/download/Velvet.dmg) and drag it to Applications.
2. Open it. Velvet isn't notarized by Apple yet, so macOS will stop you the first time. Click **Done**.
3. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**. That's only needed once.

You need a Mac with Apple silicon and macOS 26 or later.

### Add something to watch

Velvet comes without any films or shows. You bring them:

- **Your own files.** Drop an MKV or MP4 on the window.
- **Add-ons.** Paste the link to any Stremio-compatible add-on in **Settings > Add-ons**.

Only play what you have the right to watch.

## How it works

<details>
<summary><b>The lens</b></summary>
<br>

A small Core ML model (Depth Anything V2) runs on the Neural Engine and maps the depth of each frame, in about 26 ms on an M2. A Metal shader uses that map to let go of focus from back to front, hold while the next scene loads, and find focus again on whatever is closest. The graphics chip stays free for the film. See [Depth.swift](Sources/Depth.swift) and [Light.swift](Sources/Light.swift).

</details>

<details>
<summary><b>The sound</b></summary>
<br>

macOS has no TrueHD decoder, so Mac apps have to bring their own. Velvet decodes the stream itself, reads where each Atmos object is in the room, and hands the result to Apple's player in its own spatial format, a second at a time. See [TrueHD.swift](Sources/TrueHD.swift), [Atmos.swift](Sources/Atmos.swift) and [Disc.swift](Sources/Disc.swift).

</details>

<details>
<summary><b>The engine</b></summary>
<br>

Films play while they load, from direct links or torrents. libtorrent fetches the pieces around the playhead first, FFmpeg repackages the video without re-encoding it, and what's loaded stays in one folder with a size limit you set. Everything is inside the app: the build fails if anything links to a library outside it. See [stream.cpp](Engine/stream.cpp), [vault.hpp](Engine/vault.hpp) and [Engine.swift](Sources/Engine.swift).

Debrid services (TorBox, Real-Debrid, Premiumize and AllDebrid) are supported with your own key. This part is new and still experimental.

</details>

<details>
<summary><b>Privacy</b></summary>
<br>

There's no Velvet account and no Velvet server. Your history stays on your Mac, and your keys stay on your device. Artwork, trailers and ratings come from public services, which see the title you're looking at. If you use Ask Velvet, what you type, the films it considers and what you watched lately go to OpenAI, through your own account.

</details>

## Build it yourself

You need Xcode or its command line tools, and two sets of headers from Homebrew:

```bash
brew install boost openssl@4
```

```bash
git clone https://github.com/AbhinavMishra32/velvet.git
```

```bash
cd velvet && ./build.sh
```

That makes `build/Velvet.app`, usually in a minute or two.

| Folder | What's inside |
| --- | --- |
| [`Sources`](Sources) | The Mac app |
| [`Engine`](Engine) | Streaming and storage |
| [`Mobile`](Mobile) | The iPhone and iPad app |
| [`Design`](Design) | The icon |
| [`Ideas`](Ideas) | Versions that didn't make it, kept on purpose |

**iPhone and iPad:** the app isn't in the App Store. It needs Xcode, a free Apple Account and some patience, because the engine is compiled for iOS first. Start with [Mobile/Engine/libs.sh](Mobile/Engine/libs.sh) and [Mobile/phone.sh](Mobile/phone.sh).

## Contributing

Bug reports, ideas and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) is short.

If Velvet made your movie night better, a star helps other people find it.

## Credits

Velvet stands on [FFmpeg](https://ffmpeg.org), [libtorrent](https://libtorrent.org), [OpenSSL](https://www.openssl.org), [Boost](https://www.boost.org), [Depth Anything V2](https://github.com/DepthAnything/Depth-Anything-V2), [truehdd](https://github.com/truehdd/truehdd) and [SpatialAudioBridge](https://github.com/kristofferR/SpatialAudioBridge). Their notices are in [Resources/Licenses](Resources/Licenses/Notices.txt). Some sounds were made with [ElevenLabs](https://elevenlabs.io). Velvet can use the TMDB API but isn't endorsed or certified by TMDB.

Velvet is an independent project and isn't affiliated with Apple, Dolby, Stremio, OpenAI or any studio. The films, shows and trademarks in the pictures belong to their owners and are only there to show the app. The animation shows *Charade* (1963), which is in the public domain in the United States.

[GPL-3.0](LICENSE) © 2026 Abhinav Mishra

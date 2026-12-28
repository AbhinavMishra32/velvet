<p align="center"><img src="Site/img/icon.png" width="160" alt="Velvet icon"></p>
<h1 align="center">Velvet</h1>
<p align="center"><b>The cinematic media player for Mac.</b><br>Requires macOS 26 or later and Apple silicon.</p>

![Velvet showing the film Sintel](Site/img/mac-sintel.jpg)

Velvet brings edge-to-edge artwork, instant trailers and Dolby Vision playback together in one native Mac app. There's a version for iPhone and iPad, too.

## Highlights

- **Depth-aware transitions.** On-device machine learning maps the depth of a scene, so focus moves through the picture like a film camera when you skip.
- **Dolby Vision, Dolby Atmos and 4K HDR.** Hardware-accelerated playback on supported devices.
- **Verified format badges.** Badges show what's actually playing, not what's in the file name.
- **Trailers that play in place.** Pause on a film and its artwork turns into the trailer automatically.
- **Fast start.** Playback can begin with about 10 seconds of video ready, while the rest loads in the background.
- **Skip intros and credits.** Powered by IntroDB and TheIntroDB.
- **Continue Watching.** Pick up exactly where you left off.
- **Ask Velvet.** Describe what you're in the mood for and get films to match. Requires a ChatGPT account.
- **Private by design.** There's no Velvet account, and your watch history is stored on your Mac.

## Install

1. Open `Velvet.dmg` and drag Velvet to the Applications folder.
2. Open Velvet. It isn't notarized by Apple yet, so your Mac shows a warning. Click **Done**.
3. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**. You only need to do this once.

## Add your media

Velvet doesn't include any films or shows. Go to **Settings > Add-ons** and paste the link to a Stremio-compatible add-on. To play an MKV file from your Mac, open the title's versions, click **More**, then **Open a File**.

Only play content you have the right to watch.

## Build from source

You need an Apple silicon Mac with macOS 26 or later, Xcode or its command line tools, and the Homebrew headers for `boost` and `openssl@4`.

```bash
./build.sh
```

This creates `build/Velvet.app`. The app itself doesn't need Homebrew or anything else installed.

| Folder | What's inside |
| --- | --- |
| `Sources` | The Mac app, in SwiftUI |
| `Engine` | Streaming and storage, with FFmpeg, libtorrent and OpenSSL |
| `Mobile` | The iPhone and iPad app |
| `Design` | The icon and design studies |
| `Site` | The website |

`Design/icon.sh` redraws and compiles the Liquid Glass icon. It needs Icon Composer, which comes with Xcode.

To preview the website:

```bash
python3 -m http.server 8794 -d Site
```

### iPhone and iPad

Velvet isn't in the App Store yet. `Mobile/phone.sh` builds it with Xcode and installs it with your own Apple Account:

```bash
TEAM=<your team ID> DEVICE=<your device> Mobile/phone.sh
```

## Credits

Velvet uses FFmpeg (LGPL 2.1 or later), libtorrent (BSD), OpenSSL (Apache 2.0), Boost and Depth Anything V2 Small (Apache 2.0). The full notices are in [Resources/Licenses](Resources/Licenses/Notices.txt). Some sounds were made with [ElevenLabs](https://elevenlabs.io).

Pictures show *Sintel*, *Tears of Steel* and *Cosmos Laundromat*, © Blender Foundation, licensed under [CC BY](https://creativecommons.org/licenses/by/3.0/). The website's transition shows *Charade* (1963), directed by Stanley Donen, which is in the public domain in the United States.

Velvet isn't affiliated with Apple, Dolby, Stremio, OpenAI or the Blender Foundation. Dolby, Dolby Atmos and Dolby Vision are trademarks of Dolby Laboratories.

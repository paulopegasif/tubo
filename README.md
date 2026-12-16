<p align="center"><img src="docs/icon.png" width="128" alt=""></p>
<h1 align="center">Tubo</h1>
<p align="center">A free, open-source YouTube downloader for Mac. Small, native and one click away in your menu bar.<br><a href="README.pt-BR.md">Português</a></p>

<p align="center">
  <img src="docs/window-light.png" width="48%" alt="Tubo window in light mode">
  <img src="docs/window-dark.png" width="48%" alt="Tubo window in dark mode">
</p>

- **One click from the menu bar.** Press ⌥⌘Y and Tubo finds the video open in Safari, Chrome, Arc, Brave, Edge, Vivaldi or Opera.
- **Video** in MP4 up to 4K, converted when needed so it plays in QuickTime.
- **Audio** in MP3, M4A or WAV.
- **Playlists**, or just the one video.
- **Download queue.** Keep adding videos while one is downloading.
- **Light and dark mode**, in English and Portuguese.
- **No tracking.** Tubo has no accounts, ads or analytics. It asks GitHub once a day whether there is a new version, which you can turn off in Settings.

## Install

Requires macOS 14 or later, on Apple silicon or Intel.

1. Download `Tubo-x.y.z.pkg` from [Releases](https://github.com/paulopegasif/tubo/releases/latest) and open it.
2. The package isn't notarized by Apple, so macOS blocks it the first time. Go to **System Settings → Privacy & Security** and click **Open Anyway**.
3. Open Tubo. If yt-dlp is missing, click **Install**.

MP3, WAV and high-resolution video also need FFmpeg, and YouTube needs a JavaScript runtime. With [Homebrew](https://brew.sh):

```sh
brew install ffmpeg deno
```

## If a download fails

YouTube changes often. Go to **Settings → Components** and click **Update yt-dlp**. If the video needs sign-in, choose your browser in **Settings → Cookies**.

## Support

Tubo is free. If it's useful to you, you can [buy me a coffee on Ko-fi](https://ko-fi.com/paulopegasif).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) to build Tubo or help with it.

## Legal

Download only content you own or have permission to save, and follow the site's terms and your local law. Tubo isn't affiliated with or endorsed by YouTube or Google.

Built on [yt-dlp](https://github.com/yt-dlp/yt-dlp) and [FFmpeg](https://ffmpeg.org), which are installed separately. [MIT License](LICENSE).

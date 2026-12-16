# Changelog

## 3.2.0

- Tubo tells you when a new version is available. It checks GitHub once a day, and you can turn this off in Settings.

## 3.1.0

- Download queue: keep adding videos while one is downloading. They run one at a time, and a failure doesn't stop the rest.
- Security: a malicious page can no longer make Tubo convert a video outside the download folder.
- Only web addresses are accepted as thumbnails, and Tubo no longer reads tab titles.
- "Try Again" is always available, and so is "Retry with Cookies" when a site asks for sign-in.
- Node is used for YouTube when Deno isn't installed.

## 3.0.0

First release as Tubo (formerly YouTube Downloader Pro).

- New native interface, in light and dark mode, with a Settings window and a new icon.
- The menu bar icon no longer disappears when its panel opens. The panel also leaves your current app in front.
- Tubo recognises an outdated yt-dlp, updates it with a verified checksum and retries the download.
- The Dock icon can be hidden, leaving Tubo only in the menu bar.
- Errors explain what happened and offer a fix.
- Long conversions no longer hang, and cancelling always stops the download.
- A frozen browser can no longer freeze the app.
- TLS certificates are now always verified.
- File names include the quality and video ID, so different versions don't collide.
- `cookies.txt` is used only when selected in Settings.

# Contributing

Issues and pull requests are welcome in English or Portuguese.

You need macOS 26 or later with Xcode 26 or later. There are no dependencies and no Xcode project.

```sh
Scripts/test.sh          # checks
Scripts/build.sh --app   # dist/Tubo.app
Scripts/build.sh         # app and installer
```

| Path | Contents |
| --- | --- |
| `Sources/AppMain.swift` | App lifecycle, windows, global shortcut |
| `Sources/MenuBarController.swift` | Menu bar icon and its panel |
| `Sources/DownloaderService.swift` | State, yt-dlp and FFmpeg |
| `Sources/Failure.swift` | Turns tool errors into messages |
| `Sources/ProcessRunner.swift` | Runs tools with timeouts and cancellation |
| `Packaging/` | Info.plist, icon generator, installer |
| `cli/` | The original Python script |

- Write every UI string in both languages with `lang.t("pt", "en")`.
- When yt-dlp reports an error that Tubo doesn't recognise, add it to `Failure.classify` with a case in `Tests/main.swift`.

## Releasing

Update the version in `Packaging/Info.plist` and `CHANGELOG.md`, then push a matching tag, such as `v3.0.1`. GitHub Actions opens a draft release with the installer.

To sign with a Developer ID, set `SIGN_IDENTITY` and `INSTALLER_SIGN_IDENTITY` when running `Scripts/build.sh`, then notarize the package with `xcrun notarytool`.

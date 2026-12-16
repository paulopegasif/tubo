import Foundation
import SwiftUI
import AppKit
import CryptoKit

@MainActor
final class DownloaderService: ObservableObject {
    static let shared = DownloaderService()

    @Published private(set) var dependencies = DependencyStatus()
    /// False until the first lookup finishes, so the UI doesn't flash "not installed" at launch.
    @Published private(set) var hasCheckedDependencies = false
    @Published private(set) var isInstallingDeps = false
    @Published private(set) var installLog = ""

    @Published var currentURL = ""
    @Published private(set) var detectedSource: DetectedYouTubeSource?
    @Published private(set) var permissionDeniedBrowser: String?
    @Published private(set) var isDetecting = false
    @Published private(set) var metadata: VideoMetadata?
    @Published private(set) var lookup: LookupState = .idle
    @Published private(set) var queue: [DownloadItem] = []

    @Published var language: AppLanguage {
        didSet { defaults.set(language.rawValue, forKey: DefaultsKey.language) }
    }
    @Published private(set) var outputDirectory: URL {
        didSet { defaults.set(outputDirectory.path, forKey: DefaultsKey.outputDirectory) }
    }
    @Published var selectedPreset: DownloadPreset {
        didSet { defaults.set(selectedPreset.rawValue, forKey: DefaultsKey.preset) }
    }
    @Published var selectedCookie: BrowserCookieOption {
        didSet { defaults.set(selectedCookie.rawValue, forKey: DefaultsKey.cookies) }
    }
    @Published var formatFilter: FormatFilter = .all {
        didSet { ensureValidPreset() }
    }
    @Published var downloadFullPlaylist = false

    private let defaults: UserDefaults
    private let customSearchPaths: [String]?
    private let appSupportBinDir: URL
    private var lastFetchedURL: String?
    private var lookupTask: Task<Void, Never>?
    /// Identifies the running lookup. The result of an older one is ignored.
    private var lookupID = UUID()
    /// Stays set until the tool has really stopped, so two downloads never overlap.
    private var downloadTask: Task<Void, Never>?
    private var activeID: DownloadItem.ID?
    /// No download starts while this is true.
    private var isReplacingYtDlp = false {
        didSet { if !isReplacingYtDlp { startNextDownload() } }
    }
    private let customInstaller: (() async throws -> Void)?

    /// Tests pass their own settings, folder of tools and yt-dlp installer.
    init(defaults: UserDefaults = .standard, searchPaths: [String]? = nil, installer: (() async throws -> Void)? = nil) {
        customInstaller = installer
        self.defaults = defaults
        customSearchPaths = searchPaths
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let movies = fm.urls(for: .moviesDirectory, in: .userDomainMask).first ?? home.appendingPathComponent("Movies")
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Library/Application Support")
        appSupportBinDir = support.appendingPathComponent("Tubo/bin", isDirectory: true)

        outputDirectory = defaults.string(forKey: DefaultsKey.outputDirectory)
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? movies.appendingPathComponent("YouTube", isDirectory: true)
        selectedPreset = defaults.string(forKey: DefaultsKey.preset).flatMap(DownloadPreset.init) ?? .videoBest
        selectedCookie = defaults.string(forKey: DefaultsKey.cookies).flatMap(BrowserCookieOption.init) ?? .none
        language = defaults.string(forKey: DefaultsKey.language).flatMap(AppLanguage.init)
            ?? (Locale.preferredLanguages.first?.lowercased().hasPrefix("pt") == true ? .pt : .en)

        Task { await refreshDependencies() }
    }

    // MARK: - Presets

    var filteredPresets: [DownloadPreset] {
        switch formatFilter {
        case .video: return DownloadPreset.allCases.filter(\.isVideo)
        case .audio: return DownloadPreset.allCases.filter { !$0.isVideo }
        case .all: return DownloadPreset.allCases
        }
    }

    func isAvailable(_ preset: DownloadPreset) -> Bool {
        metadata?.isPresetAvailable(preset) ?? true
    }

    /// The Download button must never use a preset that is hidden or unavailable.
    private func ensureValidPreset() {
        let usable = filteredPresets.filter(isAvailable)
        if !usable.contains(selectedPreset), let first = usable.first { selectedPreset = first }
    }

    /// False for links that only point at a playlist, where "just this video" has no meaning.
    var canChooseSingleVideo: Bool {
        BrowserDetector.pointsToSingleVideo(lastFetchedURL ?? currentURL)
    }

    // MARK: - Dependencies

    private func searchPaths() -> [String] {
        if let customSearchPaths { return customSearchPaths }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let python = (12...15).map { "/Library/Frameworks/Python.framework/Versions/3.\($0)/bin" }
        let inherited = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let all = [appSupportBinDir.path, "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.deno/bin", "\(home)/.local/bin"]
            + python + ["/usr/bin", "/bin"] + inherited
        var seen = Set<String>()
        return all.filter { $0.hasPrefix("/") && seen.insert($0).inserted }
    }

    private func findBinary(_ name: String) -> String? {
        searchPaths().lazy.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func processEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPaths().joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONUTF8"] = "1"
        return env
    }

    func refreshDependencies() async {
        var found = DependencyStatus(
            ytDlpPath: findBinary("yt-dlp"),
            ffmpegPath: findBinary("ffmpeg"),
            ffprobePath: findBinary("ffprobe"),
            denoPath: findBinary("deno"),
            nodePath: findBinary("node")
        )
        dependencies = found
        hasCheckedDependencies = true
        if let path = found.ytDlpPath {
            let result = await ProcessRunner.run(path, ["--version"], environment: processEnvironment(), timeout: 60)
            if result.succeeded, !result.text.isEmpty {
                found.ytDlpVersion = result.text
                dependencies = found
            }
        }
    }

    /// Installs what is missing. With `updateYtDlp`, also fetches the latest yt-dlp into
    /// Tubo's own folder, which takes priority over any other copy on this Mac.
    /// `onUpdate` runs once the new yt-dlp is in place, even if its version is the same.
    func installMissingDependencies(updateYtDlp: Bool = false, onUpdate: (() -> Void)? = nil) {
        guard !isInstallingDeps else { return }
        isInstallingDeps = true
        Task {
            installLog = await performInstall(updateYtDlp: updateYtDlp, onUpdate: onUpdate)
            await refreshDependencies()
            isInstallingDeps = false
        }
    }

    private func performInstall(updateYtDlp: Bool, onUpdate: (() -> Void)?) async -> String {
        if updateYtDlp || dependencies.ytDlpPath == nil {
            // Let running tools finish with the version they started with.
            isReplacingYtDlp = true
            defer { isReplacingYtDlp = false }
            await lookupTask?.value
            if let downloadTask {
                installLog = language.t("Esperando o download atual terminar…", "Waiting for the current download to finish…")
                await downloadTask.value
            }
            installLog = language.t("Baixando o yt-dlp…", "Downloading yt-dlp…")
            do {
                if let customInstaller { try await customInstaller() } else { try await installYtDlp() }
            } catch {
                return language.t("Não foi possível instalar o yt-dlp: ", "Couldn't install yt-dlp: ") + error.localizedDescription
            }
            await refreshDependencies()
            onUpdate?()
        }

        var packages: [String] = []
        if dependencies.ffmpegPath == nil || dependencies.ffprobePath == nil { packages.append("ffmpeg") }
        if !dependencies.hasJSSolver { packages.append("deno") }
        guard !packages.isEmpty else { return language.t("Tudo pronto.", "All set.") }

        let names = packages.joined(separator: " ")
        guard let brew = findBinary("brew") else {
            return language.t("Para instalar \(names), instale o Homebrew (brew.sh) e tente de novo.",
                              "To install \(names), install Homebrew (brew.sh) and try again.")
        }
        installLog = language.t("Instalando \(names) com o Homebrew…", "Installing \(names) with Homebrew…")
        let result = await ProcessRunner.run(brew, ["install"] + packages, environment: processEnvironment(), timeout: 1800)
        return result.succeeded
            ? language.t("Tudo pronto.", "All set.")
            : language.t("O Homebrew falhou. No Terminal, execute: brew install \(names)",
                         "Homebrew failed. In Terminal, run: brew install \(names)")
    }

    private struct InstallError: LocalizedError {
        let errorDescription: String?
    }

    /// The new binary replaces the old one only after its checksum matches and it runs.
    private func installYtDlp() async throws {
        let base = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/"
        let fm = FileManager.default
        try fm.createDirectory(at: appSupportBinDir, withIntermediateDirectories: true)

        func check(_ response: URLResponse) throws {
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        }
        let (sums, sumsResponse) = try await URLSession.shared.data(from: URL(string: base + "SHA2-256SUMS")!)
        try check(sumsResponse)
        let expected = String(decoding: sums, as: UTF8.self)
            .components(separatedBy: .newlines)
            .first { $0.hasSuffix(" yt-dlp_macos") }?
            .components(separatedBy: " ").first

        let (download, response) = try await URLSession.shared.download(from: URL(string: base + "yt-dlp_macos")!)
        defer { try? fm.removeItem(at: download) }
        try check(response)
        let digest = SHA256.hash(data: try Data(contentsOf: download, options: .mappedIfSafe))
            .map { String(format: "%02x", $0) }.joined()
        guard let expected, expected.lowercased() == digest else {
            throw InstallError(errorDescription: language.t("o arquivo baixado não passou na verificação.",
                                                            "the downloaded file failed verification."))
        }

        let staged = appSupportBinDir.appendingPathComponent("yt-dlp.new")
        try? fm.removeItem(at: staged)
        try fm.moveItem(at: download, to: staged)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
        guard await ProcessRunner.run(staged.path, ["--version"], timeout: 90).succeeded else {
            try? fm.removeItem(at: staged)
            throw InstallError(errorDescription: language.t("o yt-dlp baixado não abriu neste Mac.",
                                                            "the downloaded yt-dlp didn't run on this Mac."))
        }
        _ = try fm.replaceItemAt(appSupportBinDir.appendingPathComponent("yt-dlp"), withItemAt: staged)
    }

    // MARK: - Finding the link

    func detectOpenYouTubeVideoAndFetch(forceRefresh: Bool = false) {
        guard !isLookingUp, !isDetecting else { return }
        isDetecting = true
        permissionDeniedBrowser = nil
        let urlBefore = currentURL

        Task {
            let outcome = await BrowserDetector.shared.detectActiveYouTubeURL()
            isDetecting = false
            // The user may have typed a link or started something while we were looking.
            guard !isLookingUp, currentURL == urlBefore else { return }
            switch outcome {
            case .found(let source):
                if forceRefresh || source.url != lastFetchedURL || metadata == nil {
                    fetchMetadata(for: source.url)
                }
                detectedSource = source
            case .permissionDenied(let browser):
                permissionDeniedBrowser = browser
            case .notFound:
                break
            }
        }
    }

    func pasteAndFetch() {
        guard !isLookingUp, let clip = NSPasteboard.general.string(forType: .string), !clip.isEmpty else { return }
        fetchMetadata(for: String(clip.prefix(2048)))
    }

    func clear() {
        cancelLookup()
        currentURL = ""
        detectedSource = nil
        metadata = nil
        lastFetchedURL = nil
    }

    // MARK: - Metadata

    func fetchMetadata(for rawURL: String) {
        cancelLookup()
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        currentURL = trimmed
        detectedSource = nil
        permissionDeniedBrowser = nil
        metadata = nil
        lastFetchedURL = nil

        guard let url = BrowserDetector.webURL(from: trimmed)?.absoluteString else { return fail(.invalidURL) }
        guard let ytDlp = dependencies.ytDlpPath else { return fail(.missingYtDlp) }
        guard let cookies = cookieArguments(selectedCookie) else { return fail(.missingCookiesFile) }

        currentURL = url
        lastFetchedURL = url
        lookup = .fetching
        let id = lookupID
        let env = processEnvironment()
        let args = commonArguments() + ["--dump-single-json", "--flat-playlist", "--socket-timeout", "20"]
            + cookies + ["--", url]

        lookupTask = Task {
            let result = await ProcessRunner.run(ytDlp, args, environment: env, timeout: 180)
            let parsed = await Task.detached { VideoMetadata(json: result.stdout) }.value
            guard id == lookupID else { return }
            if result.timedOut {
                fail(.timeout)
            } else if result.succeeded, let parsed {
                metadata = parsed
                downloadFullPlaylist = parsed.isPlaylist && !canChooseSingleVideo
                ensureValidPreset()
                lookup = .idle
            } else {
                fail(Failure.classify(result.stderr, ytDlpVersion: dependencies.ytDlpVersion), details: result.stderr)
            }
        }
    }

    /// `--ignore-config` keeps a personal yt-dlp config from changing the output we parse.
    private func commonArguments() -> [String] {
        var args = ["--ignore-config", "--no-warnings", "--remote-components", "ejs:github"]
        // yt-dlp looks only for Deno unless told otherwise.
        if dependencies.denoPath == nil, let node = dependencies.nodePath { args += ["--js-runtimes", "node:\(node)"] }
        return args
    }

    /// Nil when cookies.txt is selected but doesn't exist.
    private func cookieArguments(_ source: BrowserCookieOption) -> [String]? {
        switch source {
        case .none:
            return []
        case .cookieFile:
            let path = outputDirectory.appendingPathComponent("cookies.txt").path
            return FileManager.default.fileExists(atPath: path) ? ["--cookies", path] : nil
        case .chrome, .safari, .firefox, .brave:
            return ["--cookies-from-browser", source.rawValue]
        }
    }

    // MARK: - Queue

    /// What needs attention first: the active download, failures, waiting items, then the latest results.
    var sortedQueue: [DownloadItem] {
        queue.filter { $0.state.isActive } + queue.filter { $0.state.isFailed }
            + queue.filter { $0.state == .waiting }
            + queue.reversed().filter { !$0.state.isPending && !$0.state.isFailed }
    }

    var pendingCount: Int { queue.filter { $0.state.isPending }.count }
    var hasPendingDownloads: Bool { pendingCount > 0 }
    var isLookingUp: Bool { lookup == .fetching }

    /// The text field's link in the form used everywhere else, or nil if it isn't a web link.
    private var normalizedURL: String? { BrowserDetector.webURL(from: currentURL)?.absoluteString }

    /// True when the current link is already waiting or downloading in this format.
    func isQueued(_ preset: DownloadPreset) -> Bool {
        guard let url = normalizedURL else { return false }
        let wholePlaylist = wantsWholePlaylist(url)
        return queue.contains {
            $0.state.isPending && $0.url == url && $0.preset == preset
                && $0.wholePlaylist == wholePlaylist && $0.folder == outputDirectory
        }
    }

    private func wantsWholePlaylist(_ url: String) -> Bool {
        if url == lastFetchedURL, let metadata { return metadata.isPlaylist && downloadFullPlaylist }
        // Not looked up: only a link to a playlist itself asks for all of it.
        return BrowserDetector.isYouTubeVideoURL(url) && !BrowserDetector.pointsToSingleVideo(url)
    }

    private func makeItem(url: String, preset: DownloadPreset) -> DownloadItem {
        // The link may have been edited since the last lookup.
        let meta = url == lastFetchedURL ? metadata : nil
        return DownloadItem(
            url: url, title: meta?.title ?? url, thumbnailURL: meta?.thumbnailURL, preset: preset,
            wholePlaylist: wantsWholePlaylist(url), folder: outputDirectory, cookies: selectedCookie
        )
    }

    /// Adds the current link to the queue. It starts right away when nothing else is downloading.
    func enqueueDownload() {
        guard !isLookingUp else { return }
        guard let url = normalizedURL else { return fail(.invalidURL) }
        guard !isQueued(selectedPreset) else { return }
        queue.append(makeItem(url: url, preset: selectedPreset))
        startNextDownload()
    }

    /// Cancels the item if it is downloading and takes it off the queue.
    func remove(_ id: DownloadItem.ID) {
        if id == activeID { downloadTask?.cancel() }
        queue.removeAll { $0.id == id }
    }

    func clearFinished() {
        queue.removeAll { !$0.state.isPending }
    }

    func cancelAll() {
        cancelLookup()
        downloadTask?.cancel()
        queue.removeAll { $0.state.isPending }
    }

    /// Runs a failed item again in its original place, optionally with a browser's cookies.
    /// Those cookies are for this item only; Settings and the other items stay as they are.
    func retry(_ id: DownloadItem.ID, with cookie: BrowserCookieOption? = nil) {
        guard let index = queue.firstIndex(where: { $0.id == id }),
              case .failed(let failure) = queue[index].state else { return }
        if let cookie {
            queue[index].cookies = cookie
        } else if queue[index].cookies == .none || [.cookiesUnreadable, .missingCookiesFile].contains(failure.kind) {
            // The user may have fixed the problem in Settings.
            queue[index].cookies = selectedCookie
        }
        if failure.kind == .folderUnavailable { queue[index].folder = outputDirectory }
        queue[index].state = .waiting
        startNextDownload()
    }

    /// After a yt-dlp update, every item that failed because of the old version deserves another try.
    func retryAfterUpdate(_ id: DownloadItem.ID) {
        for item in queue {
            if case .failed(let failure) = item.state, item.id == id || failure.kind == .outdatedTool { retry(item.id) }
        }
    }

    /// Downloads run one at a time. A failed item doesn't hold back the ones after it.
    private func startNextDownload() {
        guard downloadTask == nil, !isReplacingYtDlp,
              let item = queue.first(where: { $0.state == .waiting }) else { return }
        activeID = item.id
        downloadTask = Task {
            // Keep the Mac from idle-sleeping in the middle of a long download.
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Downloading"
            )
            let outcome = await download(item)
            ProcessInfo.processInfo.endActivity(activity)
            // No effect if the item was cancelled, since it already left the queue.
            setState(outcome, of: item.id)
            activeID = nil
            downloadTask = nil
            startNextDownload()
        }
    }

    private func setState(_ state: DownloadState, of id: DownloadItem.ID) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        queue[index].state = state
    }

    // MARK: - Download

    private func download(_ item: DownloadItem) async -> DownloadState {
        func failed(_ kind: Failure.Kind, details: String = "") -> DownloadState {
            .failed(Failure(kind: kind, details: String(details.suffix(4000))))
        }
        let preset = item.preset
        let tools = dependencies
        guard let ytDlp = tools.ytDlpPath else { return failed(.missingYtDlp) }
        guard let cookies = cookieArguments(item.cookies) else { return failed(.missingCookiesFile) }
        guard prepareDirectory(item.folder) else { return failed(.folderUnavailable) }
        guard preset.isVideo || (tools.ffmpegPath != nil && tools.ffprobePath != nil) else { return failed(.missingFFmpeg) }

        let id = item.id
        let env = processEnvironment()
        // The codec comes from the site. Printed as JSON, it can't break the line and fake another one.
        var args = commonArguments() + [
            "--newline", "--progress", "--ignore-errors",
            "--retries", "10", "--fragment-retries", "10", "--socket-timeout", "30",
            "--windows-filenames",
            "--paths", "home:\(item.folder.path)",
            "-o", preset.outputTemplate,
            "--progress-template", "download:DLPROG|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s|%(info.vcodec)j",
            "--progress-template", "postprocess:PPROG|%(progress.postprocessor)s",
            "--print", "after_move:FINALPATH:%(filepath)s",
            item.wholePlaylist ? "--yes-playlist" : "--no-playlist"
        ]
        if let ffmpeg = tools.ffmpegPath { args += ["--ffmpeg-location", ffmpeg] }
        args += preset.formatArguments(hasFFmpeg: tools.ffmpegPath != nil) + cookies + ["--", item.url]

        setState(.downloading(progress: 0, speed: "", eta: "", downloaded: "", total: "",
                              stage: language.t("Preparando…", "Preparing…")), of: id)

        let saved = SavedFiles()
        let result = await ProcessRunner.run(ytDlp, args, environment: env) { line in
            if line.hasPrefix("FINALPATH:") {
                saved.append(String(line.dropFirst("FINALPATH:".count)))
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self.handleProgress(line, of: id) }
                }
            }
        }

        // These files may be converted in place, so accept only what is really in the chosen folder.
        let files = saved.paths.filter { item.folder.directlyContains($0) && FileManager.default.fileExists(atPath: $0) }
        // A playlist with a few unavailable videos is still a success for the rest.
        guard let last = files.last, result.succeeded || item.wholePlaylist else {
            return failed(Failure.classify(result.stderr, ytDlpVersion: tools.ytDlpVersion), details: result.stderr)
        }

        if let ffmpeg = tools.ffmpegPath, let ffprobe = tools.ffprobePath {
            for file in files where file.lowercased().hasSuffix(".mp4") && !Task.isCancelled {
                await ensureQuickTimeCompatible(file, ffmpeg: ffmpeg, ffprobe: ffprobe, env: env, item: id)
            }
        }
        return completed(files: files, last: last, skipped: !result.succeeded)
    }

    private func completed(files: [String], last: String, skipped: Bool) -> DownloadState {
        let bytes = files.reduce(0.0) { total, path in
            let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int64
            return total + Double(size ?? 0)
        }
        let name = files.count == 1
            ? (last as NSString).lastPathComponent
            : language.t("\(files.count) arquivos", "\(files.count) files")
        return .completed(filePath: last, fileName: name, fileSize: Formatters.bytes(bytes), skipped: skipped)
    }

    private func handleProgress(_ line: String, of id: DownloadItem.ID) {
        // Output can still arrive after the item was cancelled or finished.
        guard queue.contains(where: { $0.id == id && $0.state.isActive }) else { return }
        let parts = line.components(separatedBy: "|")

        if parts[0] == "PPROG", parts.count >= 2 {
            switch parts[1] {
            case "Merger":
                setState(.postProcessing(stage: language.t("Juntando vídeo e áudio…", "Merging video and audio…")), of: id)
            case "ExtractAudio":
                setState(.postProcessing(stage: language.t("Convertendo áudio…", "Converting audio…")), of: id)
            default:
                break
            }
        } else if parts[0] == "DLPROG", parts.count >= 7 {
            func number(_ index: Int) -> Double? {
                Double(parts[index]).flatMap { $0.isFinite && $0 >= 0 && $0 < 1e15 ? $0 : nil }
            }
            let done = number(1) ?? 0
            let total = number(2) ?? number(3) ?? 0
            let eta = number(5).map(Int.init)
            setState(.downloading(
                progress: total > 0 ? min(1, done / total) : 0,
                speed: number(4).map { Formatters.bytes($0) + "/s" } ?? "",
                eta: eta.map { String(format: "%d:%02d", $0 / 60, $0 % 60) } ?? "",
                downloaded: Formatters.bytes(done),
                total: total > 0 ? Formatters.bytes(total) : "",
                stage: parts[6] == "\"none\""
                    ? language.t("Baixando áudio", "Downloading audio")
                    : language.t("Baixando vídeo", "Downloading video")
            ), of: id)
        }
    }

    /// Converts VP9/AV1/Opus files so QuickTime can play them.
    /// The original is replaced only after a successful conversion.
    private func ensureQuickTimeCompatible(
        _ file: String, ffmpeg: String, ffprobe: String, env: [String: String], item id: DownloadItem.ID
    ) async {
        let probe = await ProcessRunner.run(
            ffprobe, ["-v", "quiet", "-print_format", "json", "-show_streams", file], environment: env, timeout: 60
        )
        guard !Task.isCancelled, probe.succeeded,
              let json = try? JSONSerialization.jsonObject(with: probe.stdout) as? [String: Any],
              let streams = json["streams"] as? [[String: Any]] else { return }

        func codec(_ type: String) -> String? {
            streams.first { $0["codec_type"] as? String == type }?["codec_name"] as? String
        }
        let convertVideo = codec("video").map { !["h264", "hevc"].contains($0) } ?? false
        let convertAudio = codec("audio").map { !["aac", "alac", "mp3"].contains($0) } ?? false
        guard convertVideo || convertAudio else { return }

        setState(.postProcessing(stage: language.t("Convertendo para o QuickTime…", "Converting for QuickTime…")), of: id)
        let temp = (file as NSString).deletingPathExtension + ".converting.mp4"
        let args = ["-nostdin", "-v", "error", "-y", "-i", file]
            + (convertVideo ? ["-c:v", "libx264", "-preset", "fast", "-crf", "20", "-pix_fmt", "yuv420p"] : ["-c:v", "copy"])
            + (convertAudio ? ["-c:a", "aac", "-b:a", "192k"] : ["-c:a", "copy"])
            + ["-movflags", "+faststart", temp]
        let result = await ProcessRunner.run(ffmpeg, args, environment: env)
        // ffmpeg can exit cleanly when interrupted, leaving a cut-off file.
        if result.succeeded, !Task.isCancelled {
            _ = try? FileManager.default.replaceItemAt(URL(fileURLWithPath: file), withItemAt: URL(fileURLWithPath: temp))
        }
        try? FileManager.default.removeItem(atPath: temp)
    }

    // MARK: - Lookup state

    private func fail(_ kind: Failure.Kind, details: String = "") {
        lookup = .failed(Failure(kind: kind, details: String(details.suffix(4000))))
    }

    func retryLookup(with cookie: BrowserCookieOption? = nil) {
        guard case .failed = lookup else { return }
        if let cookie { selectedCookie = cookie }
        fetchMetadata(for: currentURL)
    }

    private func cancelLookup() {
        lookupID = UUID()
        lookupTask?.cancel()
        lookupTask = nil
        lookup = .idle
    }

    // MARK: - Folder

    private func prepareDirectory(_ folder: URL) -> Bool {
        let fm = FileManager.default
        // Don't recreate the folder of an ejected drive as a plain directory in /Volumes.
        let parts = folder.pathComponents
        if parts.count > 2, parts[1] == "Volumes", !fm.fileExists(atPath: "/Volumes/\(parts[2])") { return false }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return fm.isWritableFile(atPath: folder.path)
    }

    func chooseOutputFolder() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = outputDirectory
        panel.prompt = language.t("Escolher", "Choose")
        if panel.runModal() == .OK, let url = panel.url { outputDirectory = url }
    }

    func showOutputFolder() {
        if prepareDirectory(outputDirectory) { NSWorkspace.shared.open(outputDirectory) }
    }

    func revealInFinder(path: String) {
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else {
            showOutputFolder()
        }
    }
}

extension URL {
    func directlyContains(_ path: String) -> Bool {
        URL(fileURLWithPath: path).deletingLastPathComponent().resolvingSymlinksInPath().path
            == resolvingSymlinksInPath().path
    }
}

private final class SavedFiles: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    var paths: [String] { lock.withLock { storage } }
    func append(_ path: String) { lock.withLock { storage.append(path) } }
}

extension DownloadPreset {
    /// The id and quality keep two videos, or two qualities of one video, from
    /// sharing a file name, which yt-dlp would treat as "already downloaded".
    var outputTemplate: String {
        switch self {
        case .videoBest, .video1080, .video720, .video480: return "%(title).150B (%(height)sp) [%(id)s].%(ext)s"
        case .audioMp3High: return "%(title).150B (320 kbps) [%(id)s].%(ext)s"
        case .audioMp3Std: return "%(title).150B (192 kbps) [%(id)s].%(ext)s"
        case .audioM4a, .audioWav: return "%(title).150B [%(id)s].%(ext)s"
        }
    }

    func formatArguments(hasFFmpeg: Bool) -> [String] {
        func video(_ maxHeight: Int?) -> [String] {
            let limit = maxHeight.map { "[height<=\($0)]" } ?? ""
            // Without ffmpeg, separate video and audio streams can't be merged.
            guard hasFFmpeg else { return ["-f", "best\(limit)[ext=mp4]/best\(limit)/best"] }
            return ["-S", "res,ext:mp4:m4a,vcodec:h264,acodec:m4a", "--merge-output-format", "mp4",
                    "-f", "bestvideo\(limit)+bestaudio/best\(limit)/best"]
        }
        switch self {
        case .videoBest: return video(nil)
        case .video1080: return video(1080)
        case .video720: return video(720)
        case .video480: return video(480)
        case .audioMp3High: return ["-f", "bestaudio/best", "-x", "--audio-format", "mp3", "--audio-quality", "320K"]
        case .audioMp3Std: return ["-f", "bestaudio/best", "-x", "--audio-format", "mp3", "--audio-quality", "192K"]
        case .audioM4a: return ["-f", "bestaudio[ext=m4a]/bestaudio/best", "-x", "--audio-format", "m4a"]
        case .audioWav: return ["-f", "bestaudio/best", "-x", "--audio-format", "wav"]
        }
    }
}

extension VideoMetadata {
    /// Tolerates missing or null fields, which yt-dlp emits for removed playlist items.
    init?(json data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let entries = (json["entries"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        let heights = (json["formats"] as? [Any] ?? [])
            .compactMap { $0 as? [String: Any] }
            .filter { ($0["vcodec"] as? String ?? "none") != "none" }
            .compactMap { ($0["height"] as? NSNumber)?.intValue }
            .filter { $0 > 0 }

        func lastThumbnail(_ object: [String: Any]?) -> String? {
            (object?["thumbnails"] as? [Any])?.compactMap { ($0 as? [String: Any])?["url"] as? String }.last
        }
        let thumbnail = (json["thumbnail"] as? String) ?? lastThumbnail(entries.first) ?? lastThumbnail(json)

        self.init(
            title: json["title"] as? String ?? "Video",
            uploader: json["uploader"] as? String ?? json["channel"] as? String ?? "YouTube",
            durationSeconds: (json["duration"] as? NSNumber)?.intValue,
            viewCount: (json["view_count"] as? NSNumber)?.intValue,
            thumbnailURL: thumbnail.flatMap(BrowserDetector.webURL),
            isPlaylist: !entries.isEmpty,
            playlistCount: entries.count,
            maxVideoHeight: heights.max(),
            availableHeights: Array(Set(heights)).sorted(by: >)
        )
    }
}

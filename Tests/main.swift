import Foundation

// Dependency-free checks. Run with Scripts/test.sh.
var failures = 0
func expect(_ condition: Bool, _ name: String) {
    print(condition ? "ok   \(name)" : "FAIL \(name)")
    if !condition { failures += 1 }
}

// Links
for url in ["https://www.youtube.com/watch?v=abc", "youtu.be/abc", "https://youtube.com/shorts/x",
            "https://music.youtube.com/watch?v=abc&list=RD", "https://www.youtube.com/playlist?list=PL1"] {
    expect(BrowserDetector.isYouTubeVideoURL(url), "accepts \(url)")
}
for url in ["https://youtube.com.evil.com/watch?v=a", "https://notyoutube.com/watch?v=a", "https://www.youtube.com/", ""] {
    expect(!BrowserDetector.isYouTubeVideoURL(url), "rejects '\(url)'")
}
for text in ["--exec=rm", "file:///etc/passwd", "-o x", "hello world", "javascript:alert(1)", "https://"] {
    expect(BrowserDetector.webURL(from: text) == nil, "not a web link: \(text)")
}
expect(BrowserDetector.pointsToSingleVideo("https://www.youtube.com/watch?v=a&list=b"), "video inside playlist")
expect(!BrowserDetector.pointsToSingleVideo("https://www.youtube.com/playlist?list=b"), "playlist only")

// Error classification
let samples: [(String, Failure.Kind)] = [
    ("ERROR: unable to download video data: HTTP Error 403: Forbidden", .signInRequired),
    ("ERROR: [youtube] x: Sign in to confirm you’re not a bot. Use --cookies-from-browser", .signInRequired),
    ("ERROR: [youtube] x: Video unavailable", .unavailable),
    ("ERROR: Unable to download API page: Failed to resolve 'www.youtube.com'", .network),
    ("ERROR: unable to write data: [Errno 28] No space left on device", .diskFull),
    ("yt-dlp: error: no such option: --remote-components", .outdatedTool),
    ("ERROR: [youtube] x: Requested format is not available", .outdatedTool),
    ("ERROR: Postprocessing: ffprobe and ffmpeg not found", .missingFFmpeg),
    ("ERROR: could not find chrome cookies database in '/x'", .cookiesUnreadable),
    ("ERROR: [generic] 'x' is not a valid URL", .invalidURL),
    ("", .unknown)
]
for (text, kind) in samples { expect(Failure.classify(text) == kind, "classifies \(kind): \(text.prefix(50))") }

let old = "ERROR: [youtube] x: This video is not available"
let day = ISO8601DateFormatter().date(from: "2026-12-08T00:00:00Z")!
expect(Failure.classify(old, ytDlpVersion: "2026.08.19", now: day) == .outdatedTool, "old yt-dlp is blamed first")
expect(Failure.classify(old, ytDlpVersion: "2026.12.06", now: day) == .unavailable, "current yt-dlp is trusted")

// Metadata
let json = #"{"title":null,"entries":[null,{"title":"a"}],"duration":12.7}"#
let meta = VideoMetadata(json: Data(json.utf8))
expect(meta?.playlistCount == 1 && meta?.durationSeconds == 12, "tolerates null fields")
expect(VideoMetadata(json: Data("oops".utf8)) == nil, "rejects invalid JSON")
expect(Formatters.bytes(.nan) == "0 KB" && Formatters.bytes(.infinity) == "0 KB", "formats non-finite sizes")

// Processes
let big = await ProcessRunner.run("/bin/sh", ["-c", "head -c 3000000 /dev/zero >&2; head -c 3000000 /dev/zero"], timeout: 20)
expect(big.succeeded && big.stdout.count == 3_000_000, "drains large output on both pipes")
var start = Date()
let slow = await ProcessRunner.run("/bin/sleep", ["30"], timeout: 1)
expect(slow.timedOut && Date().timeIntervalSince(start) < 8, "timeout stops a hung tool")
start = Date()
let stubborn = await ProcessRunner.run("/bin/sh", ["-c", "trap '' INT; while :; do :; done"], timeout: 1)
expect(stubborn.timedOut && Date().timeIntervalSince(start) < 12, "kills a tool that ignores SIGINT")
start = Date()
let job = Task { await ProcessRunner.run("/bin/sleep", ["30"]) }
try await Task.sleep(for: .milliseconds(300))
job.cancel()
let cancelled = await job.value
expect(!cancelled.succeeded && Date().timeIntervalSince(start) < 8, "cancellation stops the tool")
expect(await !ProcessRunner.run("/nonexistent", []).succeeded, "missing tool is an error, not a crash")

// Download queue, with a stand-in for yt-dlp that logs when it starts and ends
let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("tubo-tests-\(UUID().uuidString)")
let toolsFolder = sandbox.appendingPathComponent("bin"), outputFolder = sandbox.appendingPathComponent("out")
let log = sandbox.appendingPathComponent("log")
try FileManager.default.createDirectory(at: toolsFolder, withIntermediateDirectories: true)
try #"""
#!/bin/sh
[ "$1" = "--version" ] && { echo 2099.01.01; exit 0; }
for last; do :; done
name="${last##*/}"
case "$*" in *cookies.txt*) echo "cookies $name" >> "\#(log.path)" ;; esac
echo "start $name" >> "\#(log.path)"
echo "DLPROG|50|100|NA|10|5|h264"
case "$name" in
    bad) echo "ERROR: Video unavailable" >&2; exit 1 ;;
    private) echo "ERROR: Sign in to confirm your age" >&2; exit 1 ;;
    evil) echo "FINALPATH:\#(sandbox.path)/victim.mp4" ;;
    "playlist?list=partial") echo data > "\#(outputFolder.path)/p.txt"; echo "FINALPATH:\#(outputFolder.path)/p.txt"; exit 1 ;;
    slow) trap 'echo "end slow" >> "\#(log.path)"; exit 130' INT; while :; do sleep 0.1; done ;;
esac
sleep 0.3
echo data > "\#(outputFolder.path)/$name.txt"
echo "FINALPATH:\#(outputFolder.path)/$name.txt"
echo "end $name" >> "\#(log.path)"
"""#.write(to: toolsFolder.appendingPathComponent("yt-dlp"), atomically: true, encoding: .utf8)
try FileManager.default.setAttributes(
    [.posixPermissions: 0o755], ofItemAtPath: toolsFolder.appendingPathComponent("yt-dlp").path)

extension String {
    func append(to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(utf8))
    }
}

let suite = "tubo-tests"
let testDefaults = UserDefaults(suiteName: suite)!
testDefaults.removePersistentDomain(forName: suite)
testDefaults.set(outputFolder.path, forKey: DefaultsKey.outputDirectory)
let service = DownloaderService(defaults: testDefaults, searchPaths: [toolsFolder.path, "/usr/bin", "/bin"],
                                installer: { try "install\n".append(to: log) })
await service.refreshDependencies()

@MainActor func add(_ name: String) {
    service.currentURL = "https://example.com/\(name)"
    service.enqueueDownload()
}
@MainActor func wait(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<150 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(100))
    }
    return false
}
func logLines() -> [String] {
    ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
}

["a", "bad", "b"].forEach(add)
add("b")
expect(service.queue.count == 3, "ignores a download that is already queued")
expect(service.lookup == .idle, "downloading leaves the link field free")
expect(await wait { !service.hasPendingDownloads }, "queue finishes")
expect(logLines() == ["start a", "end a", "start bad", "start b", "end b"], "downloads one at a time, in order")
if case .failed(let failure) = service.queue[1].state {
    expect(failure.kind == .unavailable, "a failed item doesn't stop the queue")
} else { expect(false, "a failed item doesn't stop the queue") }

service.retry(service.queue[1].id)
expect(await wait { logLines().filter { $0 == "start bad" }.count == 2 && !service.hasPendingDownloads }, "retries a failed item")
service.clearFinished()
expect(service.queue.isEmpty, "clears finished items")

try FileManager.default.removeItem(at: log)
["slow", "c", "d"].forEach(add)
expect(await wait { logLines() == ["start slow"] }, "starts the first item")
try await Task.sleep(for: .milliseconds(300))
service.remove(service.queue[1].id)
service.remove(service.queue[0].id)
expect(await wait { !service.hasPendingDownloads }, "continues after a cancellation")
expect(logLines() == ["start slow", "end slow", "start d", "end d"], "the next item waits for the cancelled one to stop")

// Hostile or unusual tool output
try "untouched".write(to: sandbox.appendingPathComponent("victim.mp4"), atomically: true, encoding: .utf8)
service.clearFinished()
add("evil")
expect(await wait { !service.hasPendingDownloads }, "download with a forged path finishes")
if case .completed(let path, let name, _, _) = service.queue[0].state {
    expect(path.hasSuffix("/out/evil.txt") && name == "evil.txt", "ignores files outside the chosen folder")
} else { expect(false, "ignores files outside the chosen folder") }
expect(!outputFolder.directlyContains(outputFolder.path + "/../victim.mp4"), "a path with .. is outside the folder")
expect(VideoMetadata(json: Data(#"{"thumbnail":"file:///etc/hosts"}"#.utf8))?.thumbnailURL == nil, "rejects a local thumbnail")
expect(VideoMetadata(json: Data(#"{"thumbnail":"https://i.ytimg.com/a.jpg"}"#.utf8))?.thumbnailURL != nil, "accepts a web thumbnail")

service.clearFinished()
service.currentURL = "https://www.youtube.com/playlist?list=partial"
service.enqueueDownload()
expect(await wait { !service.hasPendingDownloads }, "playlist finishes")
if case .completed(_, _, _, let skipped) = service.queue[0].state {
    expect(skipped, "a playlist with unavailable videos still completes")
} else { expect(false, "a playlist with unavailable videos still completes") }

// Cookies belong to one item
service.clearFinished()
try FileManager.default.removeItem(at: log)
try "".write(to: outputFolder.appendingPathComponent("cookies.txt"), atomically: true, encoding: .utf8)
add("private")
expect(await wait { !service.hasPendingDownloads }, "sign-in failure finishes")
["slow", "e"].forEach(add)
service.retry(service.queue[0].id, with: .cookieFile)
expect(await wait { logLines().contains("start slow") }, "slow item starts")
service.remove(service.queue[1].id)
expect(await wait { !service.hasPendingDownloads }, "queue finishes after the cookie retry")
expect(logLines().filter { $0.hasPrefix("cookies") } == ["cookies private"], "retrying with cookies affects only that item")
expect(service.selectedCookie == .none, "retrying with cookies leaves Settings alone")

// Updating yt-dlp: waits for the running download, holds the queue, then retries even if the version is the same
service.clearFinished()
try FileManager.default.removeItem(at: log)
["bad", "slow", "f"].forEach(add)
expect(await wait { logLines().contains("start slow") }, "reaches the slow item")
try await Task.sleep(for: .milliseconds(300))
let bad = service.queue[0].id
service.installMissingDependencies(updateYtDlp: true, onUpdate: { service.retryAfterUpdate(bad) })
try await Task.sleep(for: .milliseconds(300))
expect(!logLines().contains("install"), "the update waits for the running download")
service.remove(service.queue[1].id)
expect(await wait { !service.hasPendingDownloads && !service.isInstallingDeps }, "queue resumes after the update")
expect(logLines() == ["start bad", "start slow", "end slow", "install", "start bad", "start f", "end f"],
       "nothing starts until yt-dlp is replaced, and the failed item runs again")

service.clearFinished()
["slow", "g"].forEach(add)
service.cancelAll()
expect(service.queue.isEmpty && !service.hasPendingDownloads, "cancels everything")

let blamed = Failure(kind: .outdatedTool, details: "ERROR: Sign in to confirm your age")
expect(blamed.offersCookies && blamed.offersUpdate, "still offers cookies when an old yt-dlp is blamed")

// New version notice
expect(AppVersion("v3.10.0")! > AppVersion("3.9.9")! && AppVersion("3.1")! == AppVersion("3.1.0")!, "compares versions by number")
for text in ["", "v", "3", "3..1", "3.1.0-beta", "3.1.0.1", "-1.0", "３.1", "3.99999999999999999999", "<b>3.1</b>"] {
    expect(AppVersion(text) == nil, "not a version: '\(text)'")
}
testDefaults.removePersistentDomain(forName: suite)
var answer: String? = "v3.2.0"
var requests = 0
@MainActor func makeChecker(current: String = "3.1.0") -> UpdateChecker {
    UpdateChecker(defaults: testDefaults, current: current) {
        requests += 1
        guard let answer else { throw URLError(.notConnectedToInternet) }
        return answer
    }
}
var checker = makeChecker()
let noon = Date()
await checker.checkIfDue(now: noon)
expect(checker.available?.description == "3.2.0", "announces a newer version")
await checker.checkIfDue(now: noon + 3600)
expect(requests == 1, "checks only once a day")
checker = makeChecker()
expect(checker.available != nil, "remembers the new version after a restart")
expect(makeChecker(current: "3.2.0").available == nil, "the notice goes away after updating")
checker.dismiss()
expect(checker.available == nil && makeChecker().available == nil, "a dismissed version stays hidden")
answer = "v3.3.0"
await checker.checkIfDue(now: noon + 90_000)
expect(requests == 2 && checker.available?.description == "3.3.0", "announces the next version after a dismissal")
answer = nil
await checker.check()
expect(checker.status == .failed && checker.available != nil, "a failed check keeps what is known")
answer = "v3.1.0"
await checker.checkNow()
expect(checker.status == .upToDate && checker.available == nil, "reports being up to date")
checker.isAutomatic = false
requests = 0
await checker.checkIfDue(now: noon + 900_000)
expect(requests == 0 && !makeChecker().isAutomatic, "makes no request when turned off")

testDefaults.removePersistentDomain(forName: suite)
try? FileManager.default.removeItem(at: sandbox)

print(failures == 0 ? "All checks passed." : "\(failures) checks failed.")
exit(failures == 0 ? 0 : 1)

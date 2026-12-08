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

print(failures == 0 ? "All checks passed." : "\(failures) checks failed.")
exit(failures == 0 ? 0 : 1)

import Foundation
import AppKit

struct DetectedYouTubeSource: Equatable, Sendable {
    let url: String
    let sourceName: String // e.g., "Safari", "Google Chrome", "Clipboard"
    let pageTitle: String?
    let isFromBrowser: Bool
}

enum BrowserDetectionOutcome: Sendable {
    case found(DetectedYouTubeSource)
    case permissionDenied(browserName: String)
    case notFound
}

@MainActor
final class BrowserDetector {
    static let shared = BrowserDetector()

    private struct BrowserSpec {
        let bundleId: String
        let appName: String
        let scriptVariant: ScriptVariant

        enum ScriptVariant {
            case safari
            case chromium
        }
    }

    private let supportedBrowsers: [BrowserSpec] = [
        BrowserSpec(bundleId: "com.apple.Safari", appName: "Safari", scriptVariant: .safari),
        BrowserSpec(bundleId: "com.google.Chrome", appName: "Google Chrome", scriptVariant: .chromium),
        BrowserSpec(bundleId: "company.thebrowser.Browser", appName: "Arc", scriptVariant: .chromium),
        BrowserSpec(bundleId: "com.brave.Browser", appName: "Brave Browser", scriptVariant: .chromium),
        BrowserSpec(bundleId: "com.microsoft.edgemac", appName: "Microsoft Edge", scriptVariant: .chromium),
        BrowserSpec(bundleId: "com.vivaldi.Vivaldi", appName: "Vivaldi", scriptVariant: .chromium),
        BrowserSpec(bundleId: "com.operasoftware.Opera", appName: "Opera", scriptVariant: .chromium),
    ]

    /// Accepts only web links, so text such as "--exec" can never reach yt-dlp as an option.
    nonisolated static func webURL(from raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        let candidate = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: candidate),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, host.contains("."), !host.hasPrefix("-") else { return nil }
        return url
    }

    nonisolated private static func isHost(_ url: URL, _ domain: String) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return host == domain || host.hasSuffix("." + domain)
    }

    /// True when the link points at one video, even if it also carries a playlist.
    nonisolated static func pointsToSingleVideo(_ raw: String) -> Bool {
        guard let url = webURL(from: raw) else { return false }
        if isHost(url, "youtu.be") { return url.path.count > 1 }
        guard isHost(url, "youtube.com") else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return items.contains { $0.name == "v" && $0.value?.isEmpty == false }
            || ["/shorts/", "/live/"].contains { url.path.hasPrefix($0) }
    }

    nonisolated static func isYouTubeVideoURL(_ raw: String) -> Bool {
        guard let url = webURL(from: raw) else { return false }
        return pointsToSingleVideo(raw) || (isHost(url, "youtube.com") && url.path.hasPrefix("/playlist"))
    }

    /// Looks for a YouTube video in the running browsers (frontmost first), then in the clipboard.
    func detectActiveYouTubeURL() async -> BrowserDetectionOutcome {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let open = supportedBrowsers.filter { running.contains($0.bundleId) }
        let candidates = open.filter { $0.bundleId == frontmost } + open.filter { $0.bundleId != frontmost }

        var deniedBrowser: String?
        var unreachable = Set<String>()

        // Active tabs first, then every tab of each browser's front window.
        for script in [activeTabScript, allTabsScript] {
            for browser in candidates where !unreachable.contains(browser.bundleId) {
                switch await runAppleScript(script(browser)) {
                case .success(let output):
                    for line in output.components(separatedBy: .newlines) {
                        if let tab = parseScriptOutput(line), Self.isYouTubeVideoURL(tab.url) {
                            return .found(DetectedYouTubeSource(
                                url: tab.url, sourceName: browser.appName, pageTitle: tab.title, isFromBrowser: true
                            ))
                        }
                    }
                case .permissionDenied:
                    deniedBrowser = deniedBrowser ?? browser.appName
                    unreachable.insert(browser.bundleId)
                case .failed:
                    unreachable.insert(browser.bundleId)
                }
            }
        }

        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           Self.isYouTubeVideoURL(clip) {
            return .found(DetectedYouTubeSource(url: clip, sourceName: "Clipboard", pageTitle: nil, isFromBrowser: false))
        }
        return deniedBrowser.map { .permissionDenied(browserName: $0) } ?? .notFound
    }

    private func activeTabScript(for browser: BrowserSpec) -> String {
        switch browser.scriptVariant {
        case .safari:
            return """
            tell application "\(browser.appName)"
                if (count of windows) > 0 then
                    set t to current tab of front window
                    return (URL of t) & "|||" & (name of t)
                end if
            end tell
            return ""
            """
        case .chromium:
            return """
            tell application "\(browser.appName)"
                if (count of windows) > 0 then
                    set t to active tab of front window
                    return (URL of t) & "|||" & (title of t)
                end if
            end tell
            return ""
            """
        }
    }

    private func allTabsScript(for browser: BrowserSpec) -> String {
        switch browser.scriptVariant {
        case .safari:
            return """
            tell application "\(browser.appName)"
                set outLines to ""
                if (count of windows) > 0 then
                    repeat with t in tabs of front window
                        set outLines to outLines & (URL of t) & "|||" & (name of t) & linefeed
                    end repeat
                end if
                return outLines
            end tell
            """
        case .chromium:
            return """
            tell application "\(browser.appName)"
                set outLines to ""
                if (count of windows) > 0 then
                    repeat with t in tabs of front window
                        set outLines to outLines & (URL of t) & "|||" & (title of t) & linefeed
                    end repeat
                end if
                return outLines
            end tell
            """
        }
    }

    private enum ScriptResult {
        case success(String)
        case permissionDenied
        case failed
    }

    /// Runs through osascript so a frozen browser can't freeze the app. The long timeout
    /// leaves room for the user to answer the system's Automation prompt.
    private func runAppleScript(_ source: String) async -> ScriptResult {
        let result = await ProcessRunner.run("/usr/bin/osascript", ["-e", source], timeout: 30)
        if result.succeeded { return .success(result.text) }
        return result.stderr.contains("-1743") ? .permissionDenied : .failed
    }

    private func parseScriptOutput(_ raw: String) -> (url: String, title: String?)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.components(separatedBy: "|||")
        let url = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return nil }
        let title = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : nil
        return (url, title?.isEmpty == true ? nil : title)
    }
}

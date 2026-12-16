import Foundation
import SwiftUI

/// A release number such as "3.10.0" or "v3.10". Anything else is rejected,
/// so text from the network is never shown or used in a link as is.
struct AppVersion: Comparable, CustomStringConvertible {
    private let parts: [Int]

    init?(_ text: String) {
        let fields = (text.hasPrefix("v") ? String(text.dropFirst()) : text)
            .split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(fields.count),
              fields.allSatisfy({ (1...6).contains($0.count) && $0.allSatisfy { ("0"..."9").contains($0) } }) else { return nil }
        let numbers = fields.compactMap { Int($0) }
        parts = numbers + Array(repeating: 0, count: 3 - numbers.count)
    }

    var description: String { parts.map(String.init).joined(separator: ".") }
    static func < (a: AppVersion, b: AppVersion) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

/// Asks GitHub once a day whether there is a newer release. Only tells the user;
/// nothing is downloaded or installed.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum Status { case idle, checking, upToDate, failed }

    @Published private(set) var status: Status = .idle
    @Published private var latest: AppVersion?
    @Published private var skipped: AppVersion?
    @Published var isAutomatic: Bool {
        didSet {
            defaults.set(isAutomatic, forKey: DefaultsKey.checksForUpdates)
            if isAutomatic { Task { await checkIfDue() } }
        }
    }

    private let defaults: UserDefaults
    private let current: AppVersion?
    private let fetchLatestTag: () async throws -> String
    private var schedule: Task<Void, Never>?

    /// Tests pass their own settings, version and answer from the server.
    init(
        defaults: UserDefaults = .standard,
        current: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
        fetchLatestTag: @escaping () async throws -> String = UpdateChecker.latestTagOnGitHub
    ) {
        self.defaults = defaults
        self.current = current.flatMap(AppVersion.init)
        self.fetchLatestTag = fetchLatestTag
        isAutomatic = defaults.object(forKey: DefaultsKey.checksForUpdates) as? Bool ?? true
        latest = defaults.string(forKey: DefaultsKey.latestVersion).flatMap(AppVersion.init)
        skipped = defaults.string(forKey: DefaultsKey.skippedVersion).flatMap(AppVersion.init)
    }

    /// The newer release to tell the user about, unless they dismissed it.
    var available: AppVersion? {
        guard let latest, let current, latest > current, latest != skipped else { return nil }
        return latest
    }

    /// Tubo can stay open for weeks, so keep looking while it runs.
    func start() {
        guard schedule == nil else { return }
        schedule = Task {
            while !Task.isCancelled {
                await checkIfDue()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func checkIfDue(now: Date = Date()) async {
        guard isAutomatic else { return }
        // A date in the future means the clock was wrong, so check again.
        if let last = defaults.object(forKey: DefaultsKey.lastUpdateCheck) as? Date,
           (0..<86_400).contains(now.timeIntervalSince(last)) { return }
        await check(now: now)
    }

    func check(now: Date = Date()) async {
        guard status != .checking else { return }
        status = .checking
        guard let tag = try? await fetchLatestTag(), let version = AppVersion(tag) else {
            status = .failed
            return
        }
        latest = version
        defaults.set(version.description, forKey: DefaultsKey.latestVersion)
        defaults.set(now, forKey: DefaultsKey.lastUpdateCheck)
        status = .upToDate
        if let current, version > current { status = .idle }
    }

    /// For the button in Settings: also brings back a notice that was dismissed.
    func checkNow() async {
        skipped = nil
        defaults.removeObject(forKey: DefaultsKey.skippedVersion)
        await check()
    }

    /// Hides the notice until an even newer release.
    func dismiss() {
        guard let available else { return }
        skipped = available
        defaults.set(available.description, forKey: DefaultsKey.skippedVersion)
    }

    private struct Release: Decodable {
        let tag_name: String
    }

    nonisolated private static func latestTagOnGitHub() async throws -> String {
        // Ephemeral: no cookies or cache are kept.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let request = URLRequest(url: ProjectLinks.latestReleaseAPI, timeoutInterval: 20)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Release.self, from: data).tag_name
    }
}

/// Shown in the window and in the menu bar panel.
struct UpdateNotice: View {
    let version: AppVersion
    let lang: AppLanguage
    var beforeOpening: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.up.circle.fill").foregroundStyle(Color.tuboTint).accessibilityHidden(true)
            Text(lang.t("Tubo \(version) disponível", "Tubo \(version) is available")).lineLimit(1)
            Spacer(minLength: 8)
            Button(lang.t("Ver novidades", "See What's New")) {
                beforeOpening()
                NSWorkspace.shared.open(ProjectLinks.latestRelease)
            }
            .controlSize(.small)
            Button { UpdateChecker.shared.dismiss() } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help(lang.t("Ignorar esta versão", "Skip This Version"))
                .accessibilityLabel(lang.t("Ignorar esta versão", "Skip This Version"))
        }
    }
}

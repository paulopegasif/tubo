import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case pt = "PT"
    case en = "EN"
    var id: String { rawValue }

    func t(_ pt: String, _ en: String) -> String { self == .pt ? pt : en }
}

enum DefaultsKey {
    static let hideDockIcon = "hideDockIcon"
    static let language = "language"
    static let outputDirectory = "outputDirectory"
    static let cookies = "cookies"
    static let preset = "preset"
    static let checksForUpdates = "checksForUpdates"
    static let lastUpdateCheck = "lastUpdateCheck"
    static let latestVersion = "latestVersion"
    static let skippedVersion = "skippedVersion"
}

enum FormatFilter: String, CaseIterable, Identifiable {
    case all
    case video
    case audio

    var id: String { rawValue }

    func label(for lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.all, .pt): return "Todos"
        case (.all, .en): return "All"
        case (.video, .pt): return "Vídeo"
        case (.video, .en): return "Video"
        case (.audio, .pt): return "Áudio"
        case (.audio, .en): return "Audio"
        }
    }
}

enum DownloadPreset: String, CaseIterable, Identifiable {
    case videoBest
    case video1080
    case video720
    case video480
    case audioMp3High
    case audioMp3Std
    case audioM4a
    case audioWav

    var id: String { rawValue }

    var isVideo: Bool {
        switch self {
        case .videoBest, .video1080, .video720, .video480: return true
        default: return false
        }
    }

    var badgeText: String {
        switch self {
        case .videoBest: return "MP4"
        case .video1080: return "MP4"
        case .video720: return "MP4"
        case .video480: return "MP4"
        case .audioMp3High: return "MP3"
        case .audioMp3Std: return "MP3"
        case .audioM4a: return "M4A"
        case .audioWav: return "WAV"
        }
    }

    func title(for lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.videoBest, .pt): return "Máxima (4K/2K)"
        case (.videoBest, .en): return "Best (4K/2K)"
        case (.video1080, .pt): return "Full HD 1080p"
        case (.video1080, .en): return "Full HD 1080p"
        case (.video720, .pt): return "HD 720p"
        case (.video720, .en): return "HD 720p"
        case (.video480, .pt): return "Rápido 480p"
        case (.video480, .en): return "Fast 480p"
        case (.audioMp3High, .pt): return "MP3 320 kbps"
        case (.audioMp3High, .en): return "MP3 320 kbps"
        case (.audioMp3Std, .pt): return "MP3 192 kbps"
        case (.audioMp3Std, .en): return "MP3 192 kbps"
        case (.audioM4a, .pt): return "M4A Apple AAC"
        case (.audioM4a, .en): return "M4A Apple AAC"
        case (.audioWav, .pt): return "WAV Lossless"
        case (.audioWav, .en): return "WAV Lossless"
        }
    }

    func subtitle(for lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.videoBest, .pt): return "4K / 2K / 60fps"
        case (.videoBest, .en): return "4K / 2K / 60fps"
        case (.video1080, .pt): return "Equilíbrio ideal"
        case (.video1080, .en): return "Ideal balance"
        case (.video720, .pt): return "Alta definição"
        case (.video720, .en): return "High definition"
        case (.video480, .pt): return "Arquivo mais leve"
        case (.video480, .en): return "Smaller file"
        case (.audioMp3High, .pt): return "Alta fidelidade"
        case (.audioMp3High, .en): return "High fidelity"
        case (.audioMp3Std, .pt): return "Qualidade padrão"
        case (.audioMp3Std, .en): return "Standard quality"
        case (.audioM4a, .pt): return "Ótimo p/ iPhone"
        case (.audioM4a, .en): return "Great for Apple"
        case (.audioWav, .pt): return "Sem compressão"
        case (.audioWav, .en): return "Uncompressed"
        }
    }
}

enum BrowserCookieOption: String, CaseIterable, Identifiable {
    case none
    case chrome
    case safari
    case firefox
    case brave
    case cookieFile

    var id: String { rawValue }

    func label(for lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.none, .pt): return "Nenhum"
        case (.none, .en): return "None"
        case (.chrome, _): return "Google Chrome"
        case (.safari, _): return "Safari"
        case (.firefox, _): return "Firefox"
        case (.brave, _): return "Brave"
        case (.cookieFile, _): return "cookies.txt"
        }
    }
}

struct VideoMetadata: Sendable {
    let title: String
    let uploader: String
    let durationSeconds: Int?
    let viewCount: Int?
    let thumbnailURL: URL?
    let isPlaylist: Bool
    let playlistCount: Int
    let maxVideoHeight: Int?
    let availableHeights: [Int]

    func isPresetAvailable(_ preset: DownloadPreset) -> Bool {
        guard !isPlaylist, let maxH = maxVideoHeight else { return true }
        switch preset {
        case .videoBest: return true
        case .video1080: return maxH >= 1080 || availableHeights.contains(1080)
        case .video720: return maxH >= 720 || availableHeights.contains(720)
        case .video480: return maxH >= 480 || availableHeights.contains(480)
        case .audioMp3High, .audioMp3Std, .audioM4a, .audioWav: return true
        }
    }
}

struct DependencyStatus: Sendable {
    var ytDlpPath: String?
    var ytDlpVersion: String?
    var ffmpegPath: String?
    var ffprobePath: String?
    var denoPath: String?
    var nodePath: String?

    var hasRequiredTools: Bool {
        ytDlpPath != nil
    }

    var hasJSSolver: Bool {
        denoPath != nil || nodePath != nil
    }
}

/// What is happening with the link in the text field. Downloads have their own state.
enum LookupState: Equatable {
    case idle
    case fetching
    case failed(Failure)
}

/// One entry of the download queue. Keeps the choices made when it was added,
/// so changing a setting or retrying another item never affects it.
struct DownloadItem: Identifiable, Equatable {
    let id = UUID()
    let url: String
    let title: String
    let thumbnailURL: URL?
    let preset: DownloadPreset
    let wholePlaylist: Bool
    var folder: URL
    var cookies: BrowserCookieOption
    var state: DownloadState = .waiting
}

enum DownloadState: Equatable {
    case waiting
    case downloading(progress: Double, speed: String, eta: String, downloaded: String, total: String, stage: String)
    case postProcessing(stage: String)
    /// `skipped` is true when some playlist items could not be downloaded.
    case completed(filePath: String, fileName: String, fileSize: String, skipped: Bool)
    case failed(Failure)

    var isActive: Bool {
        switch self {
        case .downloading, .postProcessing: return true
        default: return false
        }
    }

    /// Waiting or downloading.
    var isPending: Bool { self == .waiting || isActive }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

struct Formatters {
    static func duration(_ seconds: Int?, lang: AppLanguage) -> String {
        guard let seconds, seconds > 0 else {
            return lang == .pt ? "Ao vivo / N/D" : "Live / N/A"
        }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    static func compactNumber(_ value: Int?) -> String {
        guard let value, value > 0 else { return "0" }
        if value >= 1_000_000 {
            return String(format: "%.1fM", Double(value) / 1_000_000.0)
        }
        if value >= 1_000 {
            return String(format: "%.1fK", Double(value) / 1_000.0)
        }
        return "\(value)"
    }

    static func bytes(_ value: Double) -> String {
        guard value.isFinite, value > 0, value < 1e18 else { return "0 KB" }
        return ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
    }
}

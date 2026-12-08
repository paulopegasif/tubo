import SwiftUI
import AppKit

extension Color {
    /// Accent for glyphs, selection and links.
    static let tuboTint = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.235, green: 0.769, blue: 0.812, alpha: 1)
            : NSColor(srgbRed: 0, green: 0.478, blue: 0.529, alpha: 1)
    })
    /// Accent behind white text. Same in both appearances to keep the contrast.
    static let tuboFill = Color(red: 0, green: 0.478, blue: 0.529)
}

extension View {
    @ViewBuilder func primaryButton() -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glassProminent).tint(.tuboFill)
        } else {
            buttonStyle(.borderedProminent).tint(.tuboFill)
        }
    }

    @ViewBuilder func secondaryButton() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glass) } else { buttonStyle(.bordered) }
    }
}

struct Thumbnail: View {
    let url: URL?
    let width: CGFloat

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
                    .overlay(Image(systemName: "film").foregroundStyle(.tertiary))
            }
        }
        .frame(width: width, height: width * 9 / 16)
        .clipShape(RoundedRectangle(cornerRadius: width > 100 ? 8 : 5, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct FilterPicker: View {
    @ObservedObject var service: DownloaderService

    var body: some View {
        Picker(service.language.t("Filtro", "Filter"), selection: $service.formatFilter) {
            ForEach(FormatFilter.allCases) { Text($0.label(for: service.language)).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .tint(.tuboFill)
    }
}

extension View {
    /// Lets a segmented picker fill the available width on macOS 26, as it did before.
    @ViewBuilder func flexibleSegments() -> some View {
        if #available(macOS 26, *) { buttonSizing(.flexible) } else { self }
    }
}

struct FolderMenu: View {
    @ObservedObject var service: DownloaderService
    var beforeChoosing: () -> Void = {}

    var body: some View {
        Menu {
            Button(service.language.t("Escolher…", "Choose…")) {
                beforeChoosing()
                service.chooseOutputFolder()
            }
            Button(service.language.t("Mostrar no Finder", "Show in Finder")) { service.showOutputFolder() }
        } label: {
            Label(service.outputDirectory.lastPathComponent, systemImage: "folder")
                .labelStyle(.titleAndIcon)
        }
        .menuStyle(.borderlessButton)
        .tint(.primary)
        .fixedSize()
        .help(service.outputDirectory.path)
        .accessibilityLabel(service.language.t("Salvar em ", "Save to ") + service.outputDirectory.lastPathComponent)
    }
}

/// Title, explanation and the actions that can fix a failure. Shared by window and panel.
struct FailureView: View {
    @ObservedObject var service: DownloaderService
    let failure: Failure
    var compact = false
    private var lang: AppLanguage { service.language }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                if !compact {
                    Text(lang.t("Não foi possível baixar este vídeo", "Couldn't download this video")).font(.headline)
                }
                Text(failure.message(for: lang))
                    .font(compact ? .callout : .subheadline)
                    .foregroundStyle(compact ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if service.isInstallingDeps || (!service.installLog.isEmpty && (failure.offersUpdate || failure.offersInstall)) {
                    InstallStatus(service: service)
                }
                if !compact, !failure.details.isEmpty {
                    DisclosureGroup(lang.t("Detalhes", "Details")) {
                        ScrollView {
                            Text(failure.details).font(.caption.monospaced()).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 90)
                    }
                    .font(.subheadline)
                }
                HStack(spacing: 8) {
                    if failure.offersInstall {
                        Button(lang.t("Instalar", "Install")) { service.installMissingDependencies() }
                    }
                    if failure.offersUpdate {
                        Button(lang.t("Atualizar e tentar de novo", "Update and Retry")) {
                            service.installMissingDependencies(updateYtDlp: true, thenRetry: true)
                        }
                    }
                    if failure.kind == .folderUnavailable {
                        Button(lang.t("Escolher pasta…", "Choose Folder…")) { service.chooseOutputFolder() }
                    }
                    if failure.kind != .outdatedTool {
                        Button(lang.t("Tentar novamente", "Try Again")) { service.retry() }
                    }
                    if failure.offersCookies {
                        Menu(lang.t("Tentar com cookies", "Retry with Cookies")) {
                            ForEach([BrowserCookieOption.safari, .chrome, .firefox, .brave]) { browser in
                                Button(browser.label(for: lang)) { service.retry(with: browser) }
                            }
                        }
                        .fixedSize()
                    }
                }
                .controlSize(compact ? .small : .regular)
                .disabled(service.isInstallingDeps)
            }
            Spacer(minLength: 0)
        }
    }
}

struct InstallStatus: View {
    @ObservedObject var service: DownloaderService

    var body: some View {
        HStack(spacing: 6) {
            if service.isInstallingDeps { ProgressView().controlSize(.mini) }
            Text(service.installLog).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }
}

struct MissingYtDlpView: View {
    @ObservedObject var service: DownloaderService
    private var lang: AppLanguage { service.language }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "shippingbox.fill").foregroundStyle(.orange).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(lang.t("O Tubo precisa de mais um componente", "Tubo needs one more component")).font(.headline)
                if service.installLog.isEmpty {
                    Text(lang.t("O yt-dlp ainda não está instalado.", "yt-dlp isn't installed yet."))
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    InstallStatus(service: service)
                }
            }
            Spacer(minLength: 8)
            Button(lang.t("Instalar", "Install")) { service.installMissingDependencies() }
                .disabled(service.isInstallingDeps)
        }
    }
}

struct DownloadProgress: View {
    @ObservedObject var service: DownloaderService
    private var lang: AppLanguage { service.language }

    var body: some View {
        switch service.state {
        case .downloading(let progress, let speed, let eta, let downloaded, let total, let stage):
            content(stage: stage, fraction: progress > 0 ? progress : nil, detail: [
                total.isEmpty ? downloaded : lang.t("\(downloaded) de \(total)", "\(downloaded) of \(total)"),
                speed,
                eta.isEmpty ? "" : lang.t("faltam \(eta)", "\(eta) left")
            ].filter { !$0.isEmpty }.joined(separator: " · "))
        case .postProcessing(let stage):
            content(stage: stage, fraction: nil, detail: lang.t("Isso pode levar alguns minutos.", "This can take a few minutes."))
        default:
            EmptyView()
        }
    }

    private func content(stage: String, fraction: Double?, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(stage).font(.headline)
                Spacer()
                if let fraction { Text(fraction, format: .percent.precision(.fractionLength(0))).foregroundStyle(.secondary) }
            }
            HStack(spacing: 12) {
                Group {
                    if let fraction { ProgressView(value: fraction) } else { ProgressView().progressViewStyle(.linear) }
                }
                .accessibilityLabel(stage)
                Button(lang.t("Cancelar", "Cancel")) { service.cancelCurrentOperation() }
                    .keyboardShortcut(".", modifiers: .command)
            }
            Text(detail.isEmpty ? " " : detail).font(.caption).foregroundStyle(.secondary)
        }
        .monospacedDigit()
    }
}

struct CompletedLabel: View {
    let fileName: String
    let fileSize: String
    let skipped: Bool
    let lang: AppLanguage

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                .accessibilityLabel(lang.t("Concluído", "Completed"))
            VStack(alignment: .leading, spacing: 1) {
                Text(fileName).lineLimit(1).truncationMode(.middle).help(fileName)
                Text(skipped
                     ? fileSize + lang.t(" · alguns vídeos não estavam disponíveis", " · some videos weren't available")
                     : fileSize)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

extension VideoMetadata {
    func subtitle(for lang: AppLanguage) -> String {
        if isPlaylist { return lang.t("\(uploader) · \(playlistCount) vídeos", "\(uploader) · \(playlistCount) videos") }
        var parts = [uploader, Formatters.duration(durationSeconds, lang: lang)]
        if let viewCount, viewCount > 0 {
            parts.append(Formatters.compactNumber(viewCount) + lang.t(" visualizações", " views"))
        }
        return parts.joined(separator: " · ")
    }
}

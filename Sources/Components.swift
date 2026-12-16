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
    var showsDetails = true
    /// Called with the browser whose cookies should be used, if any.
    let retry: (BrowserCookieOption?) -> Void
    /// Called after yt-dlp was updated to a new version.
    let onUpdate: () -> Void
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
                if showsDetails, !failure.details.isEmpty {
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
                            .disabled(service.isInstallingDeps)
                    }
                    if failure.offersUpdate {
                        Button(lang.t("Atualizar e tentar de novo", "Update and Retry")) {
                            service.installMissingDependencies(updateYtDlp: true, onUpdate: onUpdate)
                        }
                        .disabled(service.isInstallingDeps)
                    }
                    if failure.kind == .folderUnavailable {
                        Button(lang.t("Escolher pasta…", "Choose Folder…")) { service.chooseOutputFolder() }
                    }
                    Button(lang.t("Tentar novamente", "Try Again")) { retry(nil) }
                    if failure.offersCookies {
                        Menu(lang.t("Tentar com cookies", "Retry with Cookies")) {
                            ForEach([BrowserCookieOption.safari, .chrome, .firefox, .brave]) { browser in
                                Button(browser.label(for: lang)) { retry(browser) }
                            }
                        }
                        .fixedSize()
                    }
                }
                .controlSize(compact ? .small : .regular)
            }
            Spacer(minLength: 0)
        }
    }
}

extension FailureView {
    /// For a link that couldn't be looked up.
    init(lookup failure: Failure, service: DownloaderService, compact: Bool) {
        self.init(service: service, failure: failure, compact: compact, showsDetails: !compact,
                  retry: { service.retryLookup(with: $0) }, onUpdate: { service.retryLookup() })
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

/// Queue title with the number of pending downloads and the button that clears the results.
struct QueueHeader: View {
    @ObservedObject var service: DownloaderService
    private var lang: AppLanguage { service.language }

    var body: some View {
        let pending = service.pendingCount
        HStack(spacing: 6) {
            Text("Downloads").font(.headline)
            if pending > 0 {
                Text(lang.t("\(pending) na fila", "\(pending) in queue"))
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            if pending < service.queue.count {
                Button(lang.t("Limpar finalizados", "Clear Finished")) { service.clearFinished() }
                    .buttonStyle(.borderless).font(.subheadline)
            }
        }
    }
}

struct QueueRow: View {
    @ObservedObject var service: DownloaderService
    let item: DownloadItem
    var showsDetails = false
    var beforeRevealing: () -> Void = {}
    private var lang: AppLanguage { service.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Thumbnail(url: item.thumbnailURL, width: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).lineLimit(1).truncationMode(.middle).help(title)
                    if let progress { progressBar(progress) }
                    HStack(spacing: 4) {
                        if case .completed = item.state {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                        }
                        Text(subtitle).lineLimit(1).help(subtitle)
                    }
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 4)
                actions
            }
            if case .failed(let failure) = item.state {
                FailureView(
                    service: service, failure: failure, compact: true, showsDetails: showsDetails,
                    retry: { service.retry(item.id, with: $0) }, onUpdate: { service.retryAfterUpdate(item.id) }
                )
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// A link queued without a lookup has no title until its file is saved.
    private var title: String {
        if item.title == item.url, case .completed(_, let fileName, _, _) = item.state { return fileName }
        return item.title
    }

    /// Nil when there is no bar to show; a nil fraction inside means an indeterminate bar.
    private var progress: (stage: String, fraction: Double?)? {
        switch item.state {
        case .downloading(let fraction, _, _, _, _, let stage): return (stage, fraction > 0 ? fraction : nil)
        case .postProcessing(let stage): return (stage, nil)
        default: return nil
        }
    }

    private func progressBar(_ progress: (stage: String, fraction: Double?)) -> some View {
        Group {
            if let fraction = progress.fraction {
                ProgressView(value: fraction)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
        }
        .controlSize(.small)
        .accessibilityLabel(progress.stage)
    }

    private var subtitle: String {
        var parts = [item.preset.title(for: lang)]
        if item.wholePlaylist { parts.append("Playlist") }
        switch item.state {
        case .waiting:
            parts.append(lang.t("Na fila", "Waiting"))
        case .downloading(let fraction, let speed, let eta, let downloaded, let total, let stage):
            parts = [stage]
            if fraction > 0 { parts.append(fraction.formatted(.percent.precision(.fractionLength(0)))) }
            parts += [total.isEmpty ? downloaded : total, speed, eta.isEmpty ? "" : lang.t("faltam \(eta)", "\(eta) left")]
        case .postProcessing(let stage):
            parts = [stage]
        case .completed(_, _, let size, let skipped):
            parts += [lang.t("Concluído", "Completed"), size]
            if skipped { parts.append(lang.t("alguns vídeos não estavam disponíveis", "some videos weren't available")) }
        case .failed:
            parts.append(lang.t("Falhou", "Failed"))
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if case .completed(let path, _, _, _) = item.state {
                iconButton("magnifyingglass.circle.fill", lang.t("Mostrar no Finder", "Show in Finder")) {
                    beforeRevealing()
                    service.revealInFinder(path: path)
                }
            }
            let cancel = iconButton(
                "xmark.circle.fill",
                item.state.isActive ? lang.t("Cancelar", "Cancel") : lang.t("Remover da lista", "Remove from List")
            ) { service.remove(item.id) }
            if item.state.isActive { cancel.keyboardShortcut(".", modifiers: .command) } else { cancel }
        }
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).imageScale(.large) }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help(label)
            .accessibilityLabel("\(label): \(title)")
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

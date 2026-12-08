import SwiftUI
import AppKit

/// Contents of the panel under the menu bar icon.
struct MenuBarPopoverView: View {
    @ObservedObject private var service = DownloaderService.shared
    var onOpenMainWindow: () -> Void
    var onOpenSettings: () -> Void
    var onClose: () -> Void

    private var lang: AppLanguage { service.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if service.hasCheckedDependencies, !service.dependencies.hasRequiredTools {
                MissingYtDlpView(service: service)
            }
            if let meta = service.metadata {
                header(meta)
                status
                FilterPicker(service: service).flexibleSegments()
                if meta.isPlaylist, service.canChooseSingleVideo {
                    Toggle(isOn: $service.downloadFullPlaylist) {
                        Text(lang.t("Playlist inteira", "Full playlist")).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch).controlSize(.small)
                    .disabled(service.state.isBusy)
                }
                VStack(spacing: 0) {
                    ForEach(service.filteredPresets.filter(service.isAvailable)) { preset in
                        PresetRow(preset: preset, lang: lang) {
                            service.selectedPreset = preset
                            service.startDownload()
                        }
                    }
                }
                .disabled(service.state.isBusy)
            } else if service.state == .fetching || service.isDetecting {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(service.state == .fetching
                         ? lang.t("Analisando o vídeo…", "Looking up the video…")
                         : lang.t("Procurando um vídeo aberto…", "Looking for an open video…"))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if service.state == .fetching {
                        Button(lang.t("Cancelar", "Cancel")) { service.clear() }.controlSize(.small)
                    }
                }
                .padding(.vertical, 16)
            } else {
                status
                emptyState
            }
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 380)
        .tint(.tuboTint)
    }

    private func header(_ meta: VideoMetadata) -> some View {
        HStack(spacing: 10) {
            Thumbnail(url: meta.thumbnailURL, width: 80)
            VStack(alignment: .leading, spacing: 2) {
                Text(meta.title).font(.headline).lineLimit(2)
                Text([service.detectedSource?.isFromBrowser == true ? service.detectedSource?.sourceName : nil,
                      meta.subtitle(for: lang)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
            }
            Spacer(minLength: 4)
            Button { service.detectOpenYouTubeVideoAndFetch(forceRefresh: true) } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(service.state.isBusy || service.isDetecting)
            .help(lang.t("Detectar o vídeo aberto", "Detect the open video"))
            .accessibilityLabel(lang.t("Detectar o vídeo aberto", "Detect the open video"))
        }
    }

    @ViewBuilder private var status: some View {
        switch service.state {
        case .downloading, .postProcessing:
            DownloadProgress(service: service)
        case .completed(let path, let name, let size, let skipped):
            HStack {
                CompletedLabel(fileName: name, fileSize: size, skipped: skipped, lang: lang)
                Spacer(minLength: 8)
                Button(lang.t("Mostrar no Finder", "Show in Finder")) {
                    onClose()
                    service.revealInFinder(path: path)
                }
                .controlSize(.small).fixedSize()
            }
        case .failed(let failure) where failure.kind != .missingYtDlp:
            FailureView(service: service, failure: failure, compact: true)
        case .idle, .fetching, .failed:
            EmptyView()
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let browser = service.permissionDeniedBrowser {
                Text(lang.t("Permita que o Tubo leia a aba do \(browser)", "Allow Tubo to read the \(browser) tab")).font(.headline)
                Button(lang.t("Abrir Ajustes do Sistema", "Open System Settings")) {
                    onClose()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(lang.t("Nenhum vídeo encontrado", "No video found")).font(.headline)
                    Text(lang.t("Abra um vídeo no navegador ou cole um link.", "Open a video in your browser or paste a link."))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            HStack {
                TextField("https://", text: $service.currentURL)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(lang.t("Link do vídeo", "Video link"))
                    .onSubmit { service.fetchMetadata(for: service.currentURL) }
                Button(lang.t("Colar", "Paste")) { service.pasteAndFetch() }
            }
        }
    }

    private var footer: some View {
        HStack {
            FolderMenu(service: service, beforeChoosing: onClose)
            Spacer()
            Menu {
                Button(lang.t("Abrir o Tubo", "Open Tubo"), action: onOpenMainWindow)
                Button(lang.t("Ajustes…", "Settings…"), action: onOpenSettings)
                if let donate = ProjectLinks.donate {
                    Button(lang.t("Apoiar o Tubo…", "Support Tubo…")) {
                        onClose()
                        NSWorkspace.shared.open(donate)
                    }
                }
                Divider()
                Button(lang.t("Encerrar o Tubo", "Quit Tubo")) {
                    onClose()
                    NSApp.terminate(nil)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .tint(.primary)
            .fixedSize()
            .accessibilityLabel(lang.t("Mais opções", "More options"))
        }
    }
}

private struct PresetRow: View {
    let preset: DownloadPreset
    let lang: AppLanguage
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(preset.badgeText).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(width: 28, alignment: .leading)
                Text(preset.title(for: lang))
                Spacer()
                Text(preset.subtitle(for: lang)).font(.caption).foregroundStyle(.secondary)
                Image(systemName: "arrow.down.circle")
                    .foregroundStyle(isHovered && isEnabled ? AnyShapeStyle(Color.tuboTint) : AnyShapeStyle(.tertiary))
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(.quaternary.opacity(isHovered && isEnabled ? 1 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .padding(.horizontal, -8)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lang.t("Baixar ", "Download ") + "\(preset.badgeText), \(preset.title(for: lang)), \(preset.subtitle(for: lang))")
        .accessibilityAddTraits(.isButton)
    }
}

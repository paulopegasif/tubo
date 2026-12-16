import SwiftUI

struct ContentView: View {
    @ObservedObject private var service = DownloaderService.shared
    @ObservedObject private var updates = UpdateChecker.shared
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var queueHeight: CGFloat = 0
    var onOpenSettings: () -> Void

    private var lang: AppLanguage { service.language }
    private var isEmpty: Bool { service.currentURL.isEmpty && service.metadata == nil }

    var body: some View {
        VStack(spacing: 0) {
            if let version = updates.available {
                UpdateNotice(version: version, lang: lang).padding(.horizontal, 20).padding(.vertical, 10)
                Divider()
            }
            if service.hasCheckedDependencies, !service.dependencies.hasRequiredTools {
                banner { MissingYtDlpView(service: service) }.padding([.horizontal, .top], 20)
            }
            if isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if case .failed(let failure) = service.lookup, failure.kind != .missingYtDlp {
                            banner { FailureView(lookup: failure, service: service, compact: false) }
                        }
                        if let meta = service.metadata {
                            header(meta)
                        } else if service.isLookingUp {
                            header(.placeholder).redacted(reason: .placeholder)
                                .accessibilityLabel(lang.t("Analisando o link", "Looking up the link"))
                        }
                        formats
                    }
                    .padding(20)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        // Outside the inset, so a growing queue never forces the window to grow.
        .frame(minWidth: 560, idealWidth: 620, maxWidth: .infinity, minHeight: 520, idealHeight: 660, maxHeight: .infinity)
        .toolbar { toolbar }
        .tint(.tuboTint)
        .animation(.snappy(duration: 0.25), value: isEmpty)
        .animation(.snappy(duration: 0.25), value: service.metadata != nil)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 6) {
                Image(systemName: "link").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(lang.t("Link do vídeo ou playlist", "Video or playlist link"), text: $service.currentURL)
                    .textFieldStyle(.plain)
                    .onSubmit { service.fetchMetadata(for: service.currentURL) }
                    .disabled(service.isLookingUp)
                if service.isLookingUp {
                    ProgressView().controlSize(.small)
                }
                if !service.currentURL.isEmpty {
                    Button { service.clear() } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundStyle(.secondary)
                        .help(lang.t("Limpar", "Clear"))
                        .accessibilityLabel(lang.t("Limpar", "Clear"))
                }
                if !service.currentURL.isEmpty, !service.isLookingUp {
                    Button { service.fetchMetadata(for: service.currentURL) } label: {
                        Image(systemName: "arrow.right.circle.fill").foregroundStyle(Color.tuboTint)
                    }
                    .help(lang.t("Analisar", "Fetch"))
                    .accessibilityLabel(lang.t("Analisar", "Fetch"))
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .frame(minWidth: 200, idealWidth: 290, maxWidth: 290, minHeight: 28)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { service.detectOpenYouTubeVideoAndFetch(forceRefresh: true) } label: {
                Label(lang.t("Detectar aba", "Detect Tab"), systemImage: "safari")
            }
            .help(lang.t("Usar o vídeo aberto no navegador", "Use the video open in your browser"))
            .disabled(service.isLookingUp || service.isDetecting)
            Button { service.pasteAndFetch() } label: {
                Label(lang.t("Colar link", "Paste Link"), systemImage: "doc.on.clipboard")
            }
            .help(lang.t("Colar link", "Paste Link"))
            .disabled(service.isLookingUp)
            Button(action: onOpenSettings) {
                Label(lang.t("Ajustes", "Settings"), systemImage: "gearshape")
            }
            .help(lang.t("Ajustes", "Settings"))
        }
    }

    // MARK: - Content

    private var emptyState: some View {
        ContentUnavailableView {
            Label(lang.t("Cole um link para começar", "Paste a link to begin"), systemImage: "arrow.down.circle")
        } description: {
            if let browser = service.permissionDeniedBrowser {
                Text(lang.t("Permita que o Tubo leia a aba do \(browser) em Privacidade e Segurança → Automação.",
                            "Allow Tubo to read the \(browser) tab in Privacy & Security → Automation."))
            } else {
                Text(lang.t("O Tubo também encontra o vídeo aberto no seu navegador.",
                            "Tubo also finds the video open in your browser."))
            }
        } actions: {
            HStack {
                Button(lang.t("Colar link", "Paste Link")) { service.pasteAndFetch() }.primaryButton()
                Button(lang.t("Detectar aba", "Detect Tab")) { service.detectOpenYouTubeVideoAndFetch(forceRefresh: true) }
                    .disabled(service.isDetecting).secondaryButton().tint(nil)
            }
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func banner<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func header(_ meta: VideoMetadata) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Thumbnail(url: meta.thumbnailURL, width: 160)
            VStack(alignment: .leading, spacing: 6) {
                Text(meta.title).font(.title3.weight(.semibold)).lineLimit(2).textSelection(.enabled)
                Text(meta.subtitle(for: lang)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                if meta.isPlaylist, service.canChooseSingleVideo {
                    Picker("Playlist", selection: $service.downloadFullPlaylist) {
                        Text(lang.t("Só este vídeo", "This video")).tag(false)
                        Text(lang.t("Playlist inteira", "Full playlist")).tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().tint(.tuboFill)
                    .disabled(service.isLookingUp)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var formats: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(lang.t("Formato", "Format")).font(.headline)
                Spacer()
                FilterPicker(service: service).fixedSize()
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                ForEach(gridPresets) { tile($0) }
            }
        }
        .disabled(service.isLookingUp)
    }

    /// With every format visible, video goes in the left column and audio in the right.
    private var gridPresets: [DownloadPreset] {
        guard service.formatFilter == .all else { return service.filteredPresets }
        let video = DownloadPreset.allCases.filter(\.isVideo)
        let audio = DownloadPreset.allCases.filter { !$0.isVideo }
        return zip(video, audio).flatMap { [$0, $1] }
    }

    private func tile(_ preset: DownloadPreset) -> some View {
        let isSelected = service.selectedPreset == preset
        let isAvailable = service.isAvailable(preset)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let highContrast = contrast == .increased
        return Button { service.selectedPreset = preset } label: {
            HStack(spacing: 10) {
                Text(preset.badgeText).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(width: 28, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(preset.title(for: lang)).fontWeight(.medium)
                    Text(preset.subtitle(for: lang)).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if isSelected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.tuboTint) }
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
            .background(isSelected ? AnyShapeStyle(Color.tuboTint.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.6)), in: shape)
            .overlay {
                if isSelected {
                    shape.strokeBorder(Color.tuboTint, lineWidth: highContrast ? 2 : 1.5)
                } else if highContrast {
                    shape.strokeBorder(.separator)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!isAvailable)
        .opacity(isAvailable ? 1 : 0.4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(preset.badgeText), \(preset.title(for: lang)), \(preset.subtitle(for: lang))")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Divider()
            if !service.queue.isEmpty {
                queue
                Divider()
            }
            HStack(spacing: 12) {
                FolderMenu(service: service)
                Spacer()
                Button(downloadTitle) { service.enqueueDownload() }
                    .primaryButton()
                    .fixedSize()
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(service.currentURL.isEmpty || service.isLookingUp || isQueued
                              || !service.dependencies.hasRequiredTools)
            }
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(.bar)
    }

    private var isQueued: Bool { service.isQueued(service.selectedPreset) }

    private var downloadTitle: String {
        if isQueued { return lang.t("Já está na fila", "Already in Queue") }
        return service.hasPendingDownloads ? lang.t("Adicionar à fila", "Add to Queue") : lang.t("Baixar", "Download")
    }

    private var queue: some View {
        VStack(spacing: 8) {
            QueueHeader(service: service).padding(.horizontal, 20)
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(service.sortedQueue) { QueueRow(service: service, item: $0, showsDetails: true) }
                }
                .padding(.horizontal, 20)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { queueHeight = $0 }
            }
            // As tall as its rows, up to about three of them.
            .frame(height: min(queueHeight, 180))
        }
        .padding(.vertical, 12)
    }
}

private extension VideoMetadata {
    static let placeholder = VideoMetadata(
        title: "Placeholder title for a video", uploader: "Channel name", durationSeconds: 200, viewCount: 1000,
        thumbnailURL: nil, isPlaylist: false, playlistCount: 0, maxVideoHeight: nil, availableHeights: []
    )
}

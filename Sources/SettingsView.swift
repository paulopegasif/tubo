import SwiftUI
import AppKit

/// Standard macOS settings window: one toolbar tab per pane.
@MainActor
enum SettingsTabs {
    static func makeController(onDockVisibilityChange: @escaping () -> Void) -> NSViewController {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        for pane in SettingsPane.allCases {
            let host = NSHostingController(rootView: SettingsView(pane: pane, onDockVisibilityChange: onDockVisibilityChange))
            host.title = pane.title(for: DownloaderService.shared.language)
            host.preferredContentSize = SettingsView.size
            let item = NSTabViewItem(viewController: host)
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
        return tabs
    }
}

enum SettingsPane: CaseIterable {
    case general, cookies, components, about

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .cookies: return "lock.shield"
        case .components: return "shippingbox"
        case .about: return "info.circle"
        }
    }

    func title(for lang: AppLanguage) -> String {
        switch self {
        case .general: return lang.t("Geral", "General")
        case .cookies: return "Cookies"
        case .components: return lang.t("Componentes", "Components")
        case .about: return lang.t("Sobre", "About")
        }
    }
}

struct SettingsView: View {
    @ObservedObject private var service = DownloaderService.shared
    @ObservedObject private var updates = UpdateChecker.shared
    @AppStorage(DefaultsKey.hideDockIcon) private var hideDockIcon = false
    static let size = NSSize(width: 480, height: 310)
    let pane: SettingsPane
    var onDockVisibilityChange: () -> Void

    private var lang: AppLanguage { service.language }

    var body: some View {
        Group {
            switch pane {
            case .general: general
            case .cookies: cookies
            case .components: components
            case .about: about
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .tint(.tuboTint)
    }

    private var general: some View {
        Form {
            Picker(lang.t("Idioma", "Language"), selection: $service.language) {
                Text("Português").tag(AppLanguage.pt)
                Text("English").tag(AppLanguage.en)
            }
            LabeledContent(lang.t("Salvar downloads em", "Save downloads to")) {
                HStack {
                    Text((service.outputDirectory.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1).truncationMode(.middle)
                    Button(lang.t("Escolher…", "Choose…")) { service.chooseOutputFolder() }
                }
            }
            Toggle(lang.t("Ocultar ícone do Dock", "Hide Dock icon"), isOn: $hideDockIcon)
                .onChange(of: hideDockIcon) { onDockVisibilityChange() }
                .help(lang.t("O Tubo fica só na barra de menus.", "Tubo stays only in the menu bar."))
            Toggle(lang.t("Avisar sobre novas versões", "Notify about new versions"), isOn: $updates.isAutomatic)
                .help(lang.t("Consulta o GitHub uma vez por dia. Nada é instalado sozinho.",
                             "Checks GitHub once a day. Nothing is installed automatically."))
            LabeledContent(lang.t("Atalho", "Shortcut"), value: "⌥⌘Y")
        }
        .formStyle(.grouped)
    }

    private var cookies: some View {
        Form {
            Section {
                Picker(lang.t("Usar cookies de", "Use cookies from"), selection: $service.selectedCookie) {
                    ForEach(BrowserCookieOption.allCases) { Text($0.label(for: lang)).tag($0) }
                }
            } footer: {
                Text(lang.t("Use apenas quando um vídeo exigir login. Os cookies são lidos neste Mac pelo yt-dlp e enviados só ao site do vídeo. A opção cookies.txt usa o arquivo com esse nome na pasta de downloads.",
                            "Use only when a video requires sign-in. Cookies are read on this Mac by yt-dlp and sent only to the video's site. The cookies.txt option uses the file with that name in the downloads folder."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var components: some View {
        Form {
            Section {
                row("yt-dlp", service.dependencies.ytDlpPath, detail: service.dependencies.ytDlpVersion)
                row("FFmpeg", service.dependencies.ffprobePath == nil ? nil : service.dependencies.ffmpegPath)
                row(service.dependencies.denoPath == nil && service.dependencies.nodePath != nil ? "Node" : "Deno",
                    service.dependencies.denoPath ?? service.dependencies.nodePath)
            } footer: {
                VStack(alignment: .trailing, spacing: 8) {
                    HStack {
                        Button(lang.t("Verificar novamente", "Check Again")) { Task { await service.refreshDependencies() } }
                        if service.dependencies.ytDlpPath != nil {
                            Button(lang.t("Atualizar yt-dlp", "Update yt-dlp")) { service.installMissingDependencies(updateYtDlp: true) }
                        } else {
                            Button(lang.t("Instalar", "Install")) { service.installMissingDependencies() }
                        }
                    }
                    .disabled(service.isInstallingDeps || service.isLookingUp)
                    InstallStatus(service: service)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ name: String, _ path: String?, detail: String? = nil) -> some View {
        LabeledContent(name) {
            Text(path == nil ? lang.t("Ausente", "Missing") : detail ?? lang.t("Instalado", "Installed"))
            Image(systemName: path == nil ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(path == nil ? .orange : .green)
                .accessibilityHidden(true)
        }
        .help(path ?? "")
    }

    @ViewBuilder private var updateStatus: some View {
        if let version = updates.available {
            Link(lang.t("Baixar o Tubo \(version)", "Get Tubo \(version)"), destination: ProjectLinks.latestRelease)
        } else {
            HStack(spacing: 8) {
                Button(lang.t("Procurar atualizações", "Check for Updates")) { Task { await updates.checkNow() } }
                    .disabled(updates.status == .checking)
                switch updates.status {
                case .idle: EmptyView()
                case .checking: ProgressView().controlSize(.small)
                case .upToDate: Text(lang.t("O Tubo está atualizado.", "Tubo is up to date."))
                case .failed: Text(lang.t("Não foi possível verificar.", "Couldn't check."))
                }
            }
            .controlSize(.small).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var about: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72).accessibilityHidden(true)
            Text("Tubo").font(.title2.weight(.semibold))
            Text(lang.t("Versão ", "Version ") + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–"))
                .foregroundStyle(.secondary)
            updateStatus
            Text(lang.t("Código aberto, feito com yt-dlp e FFmpeg.", "Open source, powered by yt-dlp and FFmpeg."))
                .font(.subheadline).foregroundStyle(.secondary)
            Link("GitHub", destination: ProjectLinks.repository)
            if let donate = ProjectLinks.donate {
                Button { NSWorkspace.shared.open(donate) } label: {
                    Label(lang.t("Apoiar o Tubo…", "Support Tubo…"), systemImage: "heart")
                }
                .padding(.top, 6)
                Text(lang.t("O Tubo é gratuito. Se ele for útil para você, pague um café ao desenvolvedor.",
                            "Tubo is free. If it's useful to you, you can buy the developer a coffee."))
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

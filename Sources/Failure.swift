import Foundation

/// A failure the user can understand and act on, plus the raw tool output.
struct Failure: Equatable, Sendable {
    enum Kind: Sendable {
        case invalidURL, signInRequired, outdatedTool, unavailable, notStarted, network, timeout
        case diskFull, folderUnavailable, cookiesUnreadable, missingCookiesFile
        case missingYtDlp, missingFFmpeg, unknown
    }

    let kind: Kind
    var details = ""

    /// Also true when an old yt-dlp took the blame for a sign-in error.
    var offersCookies: Bool {
        kind == .signInRequired || (kind == .outdatedTool && Self.classify(details) == .signInRequired)
    }
    var offersUpdate: Bool { [.outdatedTool, .unknown, .unavailable, .signInRequired].contains(kind) }
    var offersInstall: Bool { kind == .missingYtDlp || kind == .missingFFmpeg }

    /// YouTube changes often, and an old yt-dlp then reports working videos as unavailable
    /// or forbidden. Blame the tool first when its version is over 30 days old.
    static func classify(_ output: String, ytDlpVersion: String?, now: Date = Date()) -> Kind {
        let kind = classify(output)
        guard [.unavailable, .signInRequired, .unknown].contains(kind),
              !output.lowercased().contains("private video"),
              let version = ytDlpVersion else { return kind }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        guard parts.count >= 3,
              let released = Calendar(identifier: .gregorian)
                .date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return kind }
        return now.timeIntervalSince(released) > 30 * 86_400 ? .outdatedTool : kind
    }

    /// Order matters: specific messages first, generic HTTP and network ones last.
    static func classify(_ output: String) -> Kind {
        let text = output.lowercased()
        func has(_ needles: String...) -> Bool { needles.contains { text.contains($0) } }

        if has("no space left") { return .diskFull }
        if has("could not copy", "cookies database", "could not find", "failed to decrypt"), has("cookie") {
            return .cookiesUnreadable
        }
        if has("operation not permitted"), has("cookie") { return .cookiesUnreadable }
        if has("permission denied", "read-only file system") { return .folderUnavailable }
        if has("no such option") { return .outdatedTool }
        if has("sign in to confirm", "confirm your age", "private video", "members-only", "login required", "cookies-from-browser") {
            return .signInRequired
        }
        if has("premieres in", "live event will begin") { return .notStarted }
        if has("ffmpeg not found", "ffprobe and ffmpeg not found", "ffmpeg is not installed") { return .missingFFmpeg }
        if has("video unavailable", "has been removed", "not available in your country", "not made this video available",
               "this video is not available", "playlist does not exist", "account associated with this video has been terminated") {
            return .unavailable
        }
        if has("is not a valid url", "unsupported url", "incomplete youtube id", "truncated_id") { return .invalidURL }
        if has("http error 403", "403: forbidden") { return .signInRequired }
        if has("nsig extraction failed", "signature extraction failed", "unable to extract",
               "requested format is not available", "only images are available") {
            return .outdatedTool
        }
        if has("failed to resolve", "getaddrinfo", "network is unreachable", "connection refused", "connection reset",
               "timed out", "unable to download", "certificate verify failed", "nodename nor servname") {
            return .network
        }
        return .unknown
    }

    func message(for lang: AppLanguage) -> String {
        switch kind {
        case .invalidURL:
            return lang.t("Este link não parece ser de um vídeo. Confira e tente de novo.",
                          "This link doesn't look like a video. Check it and try again.")
        case .signInRequired:
            return lang.t("O site pediu login. Tente com os cookies do seu navegador.",
                          "The site asked for sign-in. Try with your browser's cookies.")
        case .outdatedTool:
            return lang.t("O yt-dlp está desatualizado, e isso costuma impedir downloads.",
                          "yt-dlp is out of date, which often breaks downloads.")
        case .unavailable:
            return lang.t("O vídeo foi removido ou não está disponível na sua região.",
                          "The video was removed or isn't available in your region.")
        case .notStarted:
            return lang.t("Esta transmissão ainda não começou.", "This stream hasn't started yet.")
        case .network:
            return lang.t("Não foi possível conectar. Verifique sua internet.",
                          "Couldn't connect. Check your internet connection.")
        case .timeout:
            return lang.t("O site demorou demais para responder.", "The site took too long to respond.")
        case .diskFull:
            return lang.t("Não há espaço suficiente no disco.", "There isn't enough disk space.")
        case .folderUnavailable:
            return lang.t("Não é possível salvar na pasta escolhida. Escolha outra.",
                          "Tubo can't save to the chosen folder. Choose another one.")
        case .cookiesUnreadable:
            return lang.t("Não foi possível ler os cookies. Feche o navegador ou escolha outro em Ajustes.",
                          "Couldn't read the cookies. Quit the browser or choose another in Settings.")
        case .missingCookiesFile:
            return lang.t("Não há um cookies.txt na pasta de downloads.",
                          "There's no cookies.txt in the downloads folder.")
        case .missingYtDlp:
            return lang.t("O yt-dlp ainda não está instalado.", "yt-dlp isn't installed yet.")
        case .missingFFmpeg:
            return lang.t("Este formato precisa do FFmpeg, que não está instalado.",
                          "This format needs FFmpeg, which isn't installed.")
        case .unknown:
            return lang.t("Algo deu errado. Atualizar o yt-dlp costuma resolver.",
                          "Something went wrong. Updating yt-dlp usually fixes it.")
        }
    }
}

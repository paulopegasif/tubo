import Foundation

enum ProjectLinks {
    static let repository = URL(string: "https://github.com/paulopegasif/tubo")!

    /// Support page opened by the donate buttons.
    /// Leave it empty to hide every donate button in the app.
    private static let donatePage = "https://ko-fi.com/paulopegasif"

    static let donate: URL? = donatePage.isEmpty ? nil : URL(string: donatePage)
}

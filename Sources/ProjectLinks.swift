import Foundation

enum ProjectLinks {
    static let repository = URL(string: "https://github.com/paulopegasif/tubo")!

    /// Ko-fi or Buy Me a Coffee page, e.g. "https://ko-fi.com/your-name".
    /// While this is empty, every donate button in the app stays hidden.
    private static let donatePage = ""

    static let donate: URL? = donatePage.isEmpty ? nil : URL(string: donatePage)
}

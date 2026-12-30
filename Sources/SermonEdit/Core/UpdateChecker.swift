import AppKit
import Foundation

/// Checks GitHub for a newer SermonEdit release and points to its DMG.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    nonisolated static let repository = "jleveq94/SermonEdit"
    nonisolated static var releasesPage: URL { URL(string: "https://github.com/\(repository)/releases/latest")! }

    struct Release: Equatable, Sendable {
        var version: String
        var name: String
        var notes: String
        var pageURL: URL
        var dmgURL: URL?
        var dmgName: String?
        var published: Date?
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate(Release)
        case available(Release)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastChecked: Date?

    /// Check once a day when the app opens.
    var checksAutomatically: Bool {
        get { UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.autoKey); objectWillChange.send() }
    }

    private static let autoKey = "checkForUpdatesAutomatically"
    private static let lastCheckKey = "lastUpdateCheck"
    private static let notifiedKey = "lastNotifiedUpdate"

    nonisolated static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private init() {
        lastChecked = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date
    }

    /// At launch: checks if due, and mentions a new version once.
    func checkAtLaunchIfDue() async {
        guard checksAutomatically else { return }
        if let lastChecked, Date().timeIntervalSince(lastChecked) < 20 * 3600 { return }
        await check()
        if case .available(let release) = state,
           UserDefaults.standard.string(forKey: Self.notifiedKey) != release.version {
            UserDefaults.standard.set(release.version, forKey: Self.notifiedKey)
            announce(release)
        }
    }

    func check() async {
        state = .checking
        do {
            let release = try await Self.fetchLatest()
            lastChecked = Date()
            UserDefaults.standard.set(lastChecked, forKey: Self.lastCheckKey)
            state = Self.isNewer(release.version, than: Self.currentVersion) ? .available(release) : .upToDate(release)
        } catch {
            state = .failed("Couldn’t reach GitHub. Check the internet connection and try again.")
        }
    }

    /// Downloads the DMG with the web browser (straight to Downloads).
    func download(_ release: Release) {
        NSWorkspace.shared.open(release.dmgURL ?? release.pageURL)
    }

    func openReleasePage(_ release: Release? = nil) {
        NSWorkspace.shared.open(release?.pageURL ?? Self.releasesPage)
    }

    private func announce(_ release: Release) {
        let alert = NSAlert()
        alert.messageText = "SermonEdit \(release.version) is available"
        alert.informativeText = "You have version \(Self.currentVersion). Download the new version now? Your projects and Looks are kept."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn { download(release) }
    }

    // MARK: GitHub

    private struct APIRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: URL
        let published_at: Date?
        let assets: [Asset]
    }

    nonisolated static func fetchLatest() async throws -> Release {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SermonEdit/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try parse(data)
    }

    nonisolated static func parse(_ data: Data) throws -> Release {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let r = try decoder.decode(APIRelease.self, from: data)
        let dmg = r.assets.first { $0.name.lowercased().hasSuffix(".dmg") }
        let version = r.tag_name.hasPrefix("v") ? String(r.tag_name.dropFirst()) : r.tag_name
        return Release(version: version, name: r.name ?? "SermonEdit \(version)", notes: r.body ?? "",
                       pageURL: r.html_url, dmgURL: dmg?.browser_download_url, dmgName: dmg?.name,
                       published: r.published_at)
    }

    /// Compares dotted version numbers: 1.0.10 is newer than 1.0.9.
    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                .split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

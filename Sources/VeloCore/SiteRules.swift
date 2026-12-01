import Foundation

/// What the browser extension does with downloads from a site.
public enum SiteMode: String, Codable, CaseIterable, Sendable {
    /// Leave every download from the site in the browser.
    case browser
    /// Offer every download from the site to VeloDrop, whatever its size.
    case velodrop
}

/// Why a site rule exists, so Settings can show learned rules separately.
public enum RuleSource: String, Codable, Sendable {
    case manual, declines, failures
}

public struct SiteRule: Codable, Equatable, Identifiable, Sendable {
    public var host: String
    public var mode: SiteMode
    public var source: RuleSource
    public var createdAt: Date

    public var id: String { host }

    public init(host: String, mode: SiteMode, source: RuleSource = .manual, createdAt: Date = Date()) {
        self.host = host
        self.mode = mode
        self.source = source
        self.createdAt = createdAt
    }
}

public enum SiteKey {
    // Common public suffixes with two labels, plus hosting platforms where each
    // subdomain belongs to a different owner. The list keeps learned rules from
    // spreading to unrelated sites without bundling the full Public Suffix List.
    private static let sharedSuffixes: Set<String> = [
        "com.cn", "net.cn", "org.cn", "gov.cn", "edu.cn", "ac.cn",
        "com.hk", "com.tw", "org.tw", "edu.tw", "idv.tw", "com.sg", "com.my",
        "co.uk", "org.uk", "ac.uk", "gov.uk", "me.uk",
        "co.jp", "ne.jp", "or.jp", "ac.jp", "go.jp",
        "co.kr", "or.kr", "com.au", "net.au", "org.au", "edu.au",
        "co.nz", "co.in", "com.br", "com.mx", "com.ar", "com.tr", "com.ru", "co.za",
        "github.io", "gitlab.io", "pages.dev", "workers.dev", "netlify.app", "vercel.app",
        "herokuapp.com", "web.app", "firebaseapp.com", "azurewebsites.net",
        "cloudfront.net", "blogspot.com", "s3.amazonaws.com",
    ]

    /// Normalizes typed input or a URL host: lowercase, without scheme, path,
    /// port, a leading wildcard, or a trailing dot. Returns nil for invalid input.
    public static func host(from input: String) -> String? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.hasPrefix("*.") || value.hasPrefix(".") {
            value.removeFirst(value.hasPrefix("*.") ? 2 : 1)
        }
        guard !value.isEmpty else { return nil }
        let candidate = value.contains("://") ? value : "https://" + value
        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme, scheme == "http" || scheme == "https",
              var host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil else { return nil }
        while host.hasSuffix(".") { host.removeLast() }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-:[]_")
        guard !host.isEmpty, host.count <= 253,
              host.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return host
    }

    /// The site a host belongs to, used to group subdomains:
    /// `dl.cdn.example.com` becomes `example.com`, `a.example.co.uk` becomes
    /// `example.co.uk`. IP addresses and single-label hosts stay unchanged.
    public static func site(for host: String) -> String {
        let host = host.lowercased()
        if isIPAddress(host) { return host }
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count > 2 else { return host }
        let lastTwo = labels.suffix(2).joined(separator: ".")
        let lastThree = labels.suffix(3).joined(separator: ".")
        if sharedSuffixes.contains(lastThree) {
            return labels.count > 3 ? labels.suffix(4).joined(separator: ".") : host
        }
        if sharedSuffixes.contains(lastTwo) { return lastThree }
        return lastTwo
    }

    /// Local development servers are never learned. Their behavior says nothing
    /// about real websites, and a dev server often fails on purpose.
    public static func isLoopback(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return host == "localhost" || host.hasSuffix(".localhost") || host == "::1" ||
            host.hasPrefix("127.") || host.hasSuffix(".local")
    }

    public static func matches(host: String, rule: String) -> Bool {
        host == rule || host.hasSuffix("." + rule)
    }

    private static func isIPAddress(_ host: String) -> Bool {
        if host.contains(":") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }
}

public enum FileTypeList {
    /// Parses "zip, .dmg ISO" into ["zip", "dmg", "iso"].
    public static func parse(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" || $0 == "，" })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".*")).lowercased() }
            .filter { !$0.isEmpty && $0.count <= 16 && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }
            .filter { seen.insert($0).inserted }
    }
}

/// App-side memory of how the user and the servers treated each site. It
/// drives the "keep this site in the browser" prompt and per-site connection limits.
public struct SiteMemory: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var declines: [Date] = []
        public var failures: [Date] = []
        public var connectionLimit: Int?
        public var quietUntil: Date?

        public init() {}
    }

    public enum Reason: String, Codable, Equatable, Sendable { case declines, failures }

    public struct Suggestion: Equatable, Sendable, Identifiable {
        public let site: String
        public let reason: Reason
        public let count: Int
        public var id: String { site + "-" + reason.rawValue }
    }

    public static let declineThreshold = 3
    public static let failureThreshold = 2
    public static let window: TimeInterval = 7 * 24 * 60 * 60

    public private(set) var sites: [String: Entry] = [:]

    public init() {}

    public var connectionLimits: [String: Int] {
        sites.compactMapValues(\.connectionLimit)
    }

    /// Records that the user sent a download from `site` back to the browser.
    /// Returns a suggestion once the site reaches the threshold within the window.
    public mutating func recordDecline(site: String, at date: Date = Date()) -> Suggestion? {
        var entry = sites[site] ?? Entry()
        entry.declines = entry.declines.filter { date.timeIntervalSince($0) < Self.window } + [date]
        sites[site] = entry
        return suggestion(for: site, reason: .declines, at: date)
    }

    /// Records that VeloDrop could not download from `site` and the browser took over.
    public mutating func recordFailure(site: String, at date: Date = Date()) -> Suggestion? {
        var entry = sites[site] ?? Entry()
        entry.failures = entry.failures.filter { date.timeIntervalSince($0) < Self.window } + [date]
        sites[site] = entry
        return suggestion(for: site, reason: .failures, at: date)
    }

    /// Accepting a download in VeloDrop shows the user still wants takeover here.
    public mutating func recordAcceptance(site: String) {
        guard var entry = sites[site], !entry.declines.isEmpty else { return }
        entry.declines.removeAll()
        store(entry, for: site)
    }

    /// Stops suggestions for a site until `date` and starts counting again from zero.
    public mutating func quiet(site: String, until date: Date) {
        var entry = sites[site] ?? Entry()
        entry.declines.removeAll()
        entry.failures.removeAll()
        entry.quietUntil = date
        sites[site] = entry
    }

    /// Clears the counters after the user answered a suggestion.
    public mutating func resetCounts(site: String) {
        guard var entry = sites[site] else { return }
        entry.declines.removeAll()
        entry.failures.removeAll()
        store(entry, for: site)
    }

    public mutating func limitConnections(site: String, to limit: Int) {
        var entry = sites[site] ?? Entry()
        entry.connectionLimit = max(1, min(limit, entry.connectionLimit ?? limit))
        sites[site] = entry
    }

    public mutating func clearConnectionLimits() {
        for site in sites.keys { sites[site]?.connectionLimit = nil }
        for (site, entry) in sites { store(entry, for: site) }
    }

    public func connectionLimit(site: String) -> Int? { sites[site]?.connectionLimit }

    private func suggestion(for site: String, reason: Reason, at date: Date) -> Suggestion? {
        guard let entry = sites[site] else { return nil }
        if let quiet = entry.quietUntil, quiet > date { return nil }
        let count = reason == .declines ? entry.declines.count : entry.failures.count
        let threshold = reason == .declines ? Self.declineThreshold : Self.failureThreshold
        return count >= threshold ? Suggestion(site: site, reason: reason, count: count) : nil
    }

    private mutating func store(_ entry: Entry, for site: String) {
        if entry.declines.isEmpty && entry.failures.isEmpty && entry.connectionLimit == nil &&
            (entry.quietUntil ?? .distantPast) < Date() {
            sites.removeValue(forKey: site)
        } else {
            sites[site] = entry
        }
    }

    public static func load(from file: URL) -> SiteMemory {
        guard let data = try? Data(contentsOf: file),
              let memory = try? JSONDecoder().decode(SiteMemory.self, from: data) else { return SiteMemory() }
        return memory
    }

    public func save(to file: URL) throws {
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}

/// A change to takeover rules requested from the browser extension popup. The
/// bridge writes it to the inbox and the app, which owns the rules, applies it.
public struct SiteCommand: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case site, pause }

    public let id: UUID
    public let kind: Kind
    /// For `.site`: the host to change.
    public let host: String?
    /// For `.site`: the new mode, or nil to remove the rule.
    public let mode: SiteMode?
    /// For `.pause`: minutes to pause takeover; 0 resumes it.
    public let minutes: Int?

    public static func site(_ host: String, mode: SiteMode?) -> Self {
        Self(id: UUID(), kind: .site, host: host, mode: mode, minutes: nil)
    }

    public static func pause(minutes: Int) -> Self {
        Self(id: UUID(), kind: .pause, host: nil, mode: nil, minutes: max(0, min(minutes, 24 * 60)))
    }
}

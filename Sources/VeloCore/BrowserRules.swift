import Foundation

/// Takeover rules the app writes to `browser-rules.json`. The extension reads
/// them through VeloBridge, so every field must stay readable by older and
/// newer extensions alike.
public struct BrowserRules: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var minimumMiB: Double
    /// Hosts kept in the browser, one per line. Mirrors the browser-mode site
    /// rules for extensions older than 0.10.
    public var excludedHosts: String
    public var reuseSessionHeaders: Bool
    public var siteRules: [SiteRule]
    /// File extensions that always stay in the browser.
    public var skipExtensions: [String]
    /// File extensions offered to VeloDrop whatever their size.
    public var alwaysExtensions: [String]
    /// Whether downloads whose size the browser does not know are offered to VeloDrop.
    public var takeUnknownSize: Bool
    /// Takeover is paused until this time, in milliseconds since 1970.
    public var pausedUntil: Double?

    public init(enabled: Bool = true, minimumMiB: Double = 2,
                excludedHosts: String = "", reuseSessionHeaders: Bool = false,
                siteRules: [SiteRule] = [], skipExtensions: [String] = [], alwaysExtensions: [String] = [],
                takeUnknownSize: Bool = false, pausedUntil: Double? = nil) {
        self.enabled = enabled
        self.minimumMiB = minimumMiB
        self.excludedHosts = excludedHosts
        self.reuseSessionHeaders = reuseSessionHeaders
        self.siteRules = siteRules
        self.skipExtensions = skipExtensions
        self.alwaysExtensions = alwaysExtensions
        self.takeUnknownSize = takeUnknownSize
        self.pausedUntil = pausedUntil
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, minimumMiB, excludedHosts, reuseSessionHeaders
        case siteRules, skipExtensions, alwaysExtensions, takeUnknownSize, pausedUntil
    }

    // Settings written by older versions lack the newer fields. Keep those
    // files readable while the app migrates them.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        minimumMiB = try container.decodeIfPresent(Double.self, forKey: .minimumMiB) ?? 2
        excludedHosts = try container.decodeIfPresent(String.self, forKey: .excludedHosts) ?? ""
        reuseSessionHeaders = try container.decodeIfPresent(Bool.self, forKey: .reuseSessionHeaders) ?? false
        siteRules = (try? container.decodeIfPresent([SiteRule].self, forKey: .siteRules)) ?? []
        skipExtensions = (try? container.decodeIfPresent([String].self, forKey: .skipExtensions)) ?? []
        alwaysExtensions = (try? container.decodeIfPresent([String].self, forKey: .alwaysExtensions)) ?? []
        takeUnknownSize = try container.decodeIfPresent(Bool.self, forKey: .takeUnknownSize) ?? false
        pausedUntil = try container.decodeIfPresent(Double.self, forKey: .pausedUntil)
    }

    /// Hosts from the plain-text exclusion list written by VeloDrop 0.9 and earlier.
    public static func legacyHosts(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" })
            .compactMap { SiteKey.host(from: String($0)) }
            .filter { seen.insert($0).inserted }
    }
}

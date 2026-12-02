import Foundation
import UniformTypeIdentifiers

// MARK: - Links typed or pasted by the user

/// One non-empty line of the New Download sheet.
public struct LinkLine: Equatable, Identifiable, Sendable {
    public enum Status: Equatable, Sendable { case valid, duplicate, invalid }

    public let id: Int
    public let text: String
    public let url: URL?
    public let status: Status

    public var fileName: String? { url.map { Transfer.suggestedName(for: $0) } }
}

public enum LinkBatch {
    /// Parses one link per line. Lines that are not HTTP or HTTPS links are
    /// kept as invalid so the sheet can point them out, and repeated links are
    /// added only once.
    public static func parse(_ text: String) -> [LinkLine] {
        var lines: [LinkLine] = []
        var seen = Set<String>()
        for raw in text.split(whereSeparator: \.isNewline) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let url = URL(string: trimmed).flatMap { Transfer.supports($0) ? $0 : nil }
            let status: LinkLine.Status
            if let url { status = seen.insert(url.absoluteString).inserted ? .valid : .duplicate }
            else { status = .invalid }
            lines.append(LinkLine(id: lines.count, text: trimmed, url: url, status: status))
        }
        return lines
    }

    public static func validURLs(in text: String) -> [URL] {
        parse(text).compactMap { $0.status == .valid ? $0.url : nil }
    }

    /// Finds HTTP and HTTPS links anywhere in free text, such as a copied
    /// chat message or web page, in order and without repeats.
    public static func links(in text: String) -> [URL] {
        guard !text.isEmpty, text.utf8.count <= 1_000_000,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        var seen = Set<String>()
        var urls: [URL] = []
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for match in detector.matches(in: text, options: [], range: range) {
            // The detector also turns bare names such as "notes.zip" into
            // links. Only take what the text spells out as a web link.
            guard let found = Range(match.range, in: text),
                  text[found].lowercased().hasPrefix("http://") || text[found].lowercased().hasPrefix("https://"),
                  let url = match.url, Transfer.supports(url),
                  seen.insert(url.absoluteString).inserted else { continue }
            urls.append(url)
        }
        return urls
    }
}

// MARK: - Grouping and categories

/// Date sections of the download list, like the ones Finder and Safari use.
public enum DownloadGroup: Int, CaseIterable, Sendable {
    case today, yesterday, previousWeek, previousMonth, earlier

    public static func of(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> Self {
        let startOfToday = calendar.startOfDay(for: now)
        if date >= startOfToday { return .today }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday), date >= yesterday {
            return .yesterday
        }
        if let week = calendar.date(byAdding: .day, value: -7, to: startOfToday), date >= week { return .previousWeek }
        if let month = calendar.date(byAdding: .day, value: -30, to: startOfToday), date >= month { return .previousMonth }
        return .earlier
    }
}

/// Broad file kinds used by the type filter and by per-type download folders.
public enum FileCategory: String, CaseIterable, Codable, Sendable {
    case video, audio, image, document, archive

    private static let extraExtensions: [FileCategory: Set<String>] = [
        .video: ["mkv", "webm", "flv", "avi", "wmv", "m4v", "ts", "rmvb", "mov", "mp4", "mpg", "mpeg", "3gp"],
        .audio: ["flac", "ape", "ogg", "opus", "wma", "m4a", "mp3", "wav", "aac", "aiff", "alac"],
        .image: ["webp", "heic", "avif", "jpg", "jpeg", "png", "gif", "tiff", "bmp", "svg", "raw"],
        .document: ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key",
                    "epub", "txt", "md", "csv", "rtf", "odt", "ods", "odp"],
        .archive: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst", "iso", "dmg", "pkg", "mpkg"],
    ]

    public init?(fileName: String) {
        let ext = (fileName as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return nil }
        if let match = Self.allCases.first(where: { Self.extraExtensions[$0]?.contains(ext) == true }) {
            self = match
            return
        }
        guard let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .movie) || type.conforms(to: .video) { self = .video }
        else if type.conforms(to: .audio) { self = .audio }
        else if type.conforms(to: .image) { self = .image }
        else if type.conforms(to: .archive) || type.conforms(to: .diskImage) { self = .archive }
        else if type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .presentation)
                    || type.conforms(to: .spreadsheet) || type.conforms(to: .compositeContent) { self = .document }
        else { return nil }
    }
}

// MARK: - Queue

public enum QueueOrder {
    /// The queue position of a download. Downloads without an explicit
    /// position keep the order in which they were added.
    public static func position(_ transfer: Transfer) -> Double {
        transfer.queueOrder ?? transfer.createdAt.timeIntervalSince1970
    }

    /// High-priority downloads first, then queue position.
    public static func sorted(_ transfers: [Transfer]) -> [Transfer] {
        transfers.sorted { a, b in
            let pa = a.priority ?? 0, pb = b.priority ?? 0
            if pa != pb { return pa > pb }
            let qa = position(a), qb = position(b)
            if qa != qb { return qa < qb }
            return a.id.uuidString < b.id.uuidString
        }
    }

    /// Moves `id` in front of `target`, or to the end when `target` is nil.
    public static func move(_ id: UUID, before target: UUID?, in order: [UUID]) -> [UUID] {
        guard order.contains(id), id != target else { return order }
        var result = order.filter { $0 != id }
        if let target, let index = result.firstIndex(of: target) { result.insert(id, at: index) }
        else { result.append(id) }
        return result
    }

    /// Explicit positions for `order`, starting at the first current position so
    /// that downloads added later still go to the end of the queue.
    public static func positions(for order: [UUID], current: [Transfer]) -> [UUID: Double] {
        let start = current.filter { order.contains($0.id) }.map(position).min() ?? Date().timeIntervalSince1970
        return Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, start + Double($0.offset)) })
    }
}

// MARK: - Schedules and zoom

public enum ScheduleTime {
    /// The next time the clock shows `hour:minute`, after `date`.
    public static func next(hour: Int, minute: Int = 0, after date: Date = Date(),
                            calendar: Calendar = .current) -> Date {
        let parts = DateComponents(hour: hour, minute: minute, second: 0)
        return calendar.nextDate(after: date, matching: parts, matchingPolicy: .nextTime)
            ?? date.addingTimeInterval(24 * 60 * 60)
    }
}

/// Zoom levels of the download list, as with ⌘+ and ⌘- in a browser.
public enum ZoomLevel {
    public static let range: ClosedRange<Double> = 0.8...1.6
    public static let steps: [Double] = [0.8, 0.9, 1.0, 1.1, 1.25, 1.4, 1.6]

    public static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    public static func larger(than value: Double) -> Double {
        steps.first { $0 > value + 0.001 } ?? range.upperBound
    }

    public static func smaller(than value: Double) -> Double {
        steps.last { $0 < value - 0.001 } ?? range.lowerBound
    }
}

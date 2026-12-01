import Foundation

public enum EngineDiagnostics {
    /// aria2 reports HTTP failures as "The response status is not successful. status=403".
    public static func httpStatus(from message: String?) -> Int? {
        guard let message, let range = message.range(of: "status=") else { return nil }
        let digits = message[range.upperBound...].prefix { $0.isNumber }
        guard digits.count == 3, let code = Int(digits), (100...599).contains(code) else { return nil }
        return code
    }

    /// Servers that reject a download manager often answer with a login,
    /// challenge, or error page instead of the file. This detects the start of
    /// an HTML document so the browser can take over before the wrong file is saved.
    public static func looksLikeWebPage(_ data: Data) -> Bool {
        var bytes = data.prefix(1024)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        let text = String(decoding: bytes, as: UTF8.self)
            .drop { $0.isWhitespace || $0 == "\u{0}" }
            .prefix(64)
            .lowercased()
        return text.hasPrefix("<!doctype html") || text.hasPrefix("<html") ||
            text.hasPrefix("<head") || text.hasPrefix("<!-- ") && text.contains("<html")
    }

    /// Whether a download is expected to be a web page, so sniffing must not reject it.
    public static func expectsWebPage(name: String, mimeType: String?) -> Bool {
        if let mimeType, mimeType.lowercased().contains("html") { return true }
        let ext = (name as NSString).pathExtension.lowercased()
        return ["htm", "html", "xhtml", "shtml", "mht", "mhtml"].contains(ext)
    }

    /// Whether data is still unwritten: aria2 creates the file sparse and fills it later.
    public static func isUnwritten(_ data: Data) -> Bool {
        data.allSatisfy { $0 == 0 }
    }
}

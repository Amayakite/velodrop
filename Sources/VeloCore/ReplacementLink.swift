import Foundation

/// A filename, a file length, or an ETag on a different resource is not a file identity.
public enum ReplacementLink {
    public static func matches(_ response: HTTPURLResponse, bytes: Int64, checksum: String) -> Bool {
        guard bytes > 0, response.statusCode == 206,
              response.value(forHTTPHeaderField: "Content-Range")?.lowercased() == "bytes 0-0/\(bytes)",
              let digests = response.value(forHTTPHeaderField: "Repr-Digest") else { return false }
        for member in digests.split(separator: ",") {
            let parts = member.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0] == "sha-256",
                  parts[1].first == ":", parts[1].last == ":",
                  let digest = Data(base64Encoded: String(parts[1].dropFirst().dropLast())) else { continue }
            if digest.map({ String(format: "%02x", $0) }).joined() == checksum.lowercased() { return true }
        }
        return false
    }

    public static func canResume(url: URL, bytes: Int64, checksum: String) async -> Bool {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("sha-256=10", forHTTPHeaderField: "Want-Repr-Digest")
        guard let (_, response) = try? await session.bytes(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return matches(http, bytes: bytes, checksum: checksum)
    }
}

import Foundation
import Security

/// Exports the certificate authorities macOS trusts as a PEM bundle for the
/// bundled OpenSSL-based engine, which cannot read the keychain itself.
enum TrustStore {
    enum ExportError: Error { case noAnchors }

    static func export(to file: URL) throws {
        var anchors: CFArray?
        guard SecTrustCopyAnchorCertificates(&anchors) == errSecSuccess,
              let system = anchors as? [SecCertificate], !system.isEmpty else { throw ExportError.noAnchors }

        // Roots an administrator or the user trusted themselves, such as a
        // company proxy, apply to every app on this Mac. Roots they marked as
        // never trusted are left out even when macOS ships them.
        var trusted: [SecCertificate] = []
        var denied = Set<Data>()
        for domain in [SecTrustSettingsDomain.admin, .user] {
            var list: CFArray?
            guard SecTrustSettingsCopyCertificates(domain, &list) == errSecSuccess,
                  let certificates = list as? [SecCertificate] else { continue }
            for certificate in certificates {
                switch decision(for: certificate, in: domain) {
                case .trust: trusted.append(certificate)
                case .deny: denied.insert(SecCertificateCopyData(certificate) as Data)
                case .none: break
                }
            }
        }

        var seen = Set<Data>()
        var pem = ""
        for certificate in system + trusted {
            let der = SecCertificateCopyData(certificate) as Data
            guard !denied.contains(der), seen.insert(der).inserted else { continue }
            pem += "-----BEGIN CERTIFICATE-----\n"
            pem += der.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
            pem += "\n-----END CERTIFICATE-----\n"
        }
        try Data(pem.utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private enum Decision { case trust, deny }

    private static func decision(for certificate: SecCertificate, in domain: SecTrustSettingsDomain) -> Decision? {
        var settings: CFArray?
        guard SecTrustSettingsCopyTrustSettings(certificate, domain, &settings) == errSecSuccess else { return nil }
        let entries = settings as? [[String: Any]] ?? []
        // An empty list means "always trust" for every purpose.
        if entries.isEmpty { return .trust }
        var result: Decision?
        for entry in entries {
            // The kSecTrustSettingsResult key, spelled out because its CFSTR
            // macro is not available in Swift.
            let raw = (entry["kSecTrustSettingsResult"] as? NSNumber)?.uint32Value
                ?? SecTrustSettingsResult.trustRoot.rawValue
            switch SecTrustSettingsResult(rawValue: raw) {
            case .trustRoot, .trustAsRoot: if result == nil { result = .trust }
            case .deny: result = .deny
            default: break
            }
        }
        return result
    }
}

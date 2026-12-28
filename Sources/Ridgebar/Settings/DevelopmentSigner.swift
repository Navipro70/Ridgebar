import CryptoKit
import Foundation
import Security

/// Shared by the updater and the local installer. Only public certificate
/// metadata is inspected here. codesign performs the actual Keychain operation.
struct DevelopmentSigner: Equatable, Sendable {
    let name: String
    let team: String
    let fingerprint: String

    static func fingerprint(of certificate: SecCertificate) -> String {
        // codesign accepts the SHA-1 fingerprint as an unambiguous key selector.
        let digest = Insecure.SHA1.hash(data: SecCertificateCopyData(certificate) as Data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func read(_ certificate: SecCertificate) -> Self? {
        var commonName: CFString?
        let subject = kSecOIDX509V1SubjectName as String
        guard SecCertificateCopyCommonName(certificate, &commonName) == errSecSuccess,
            let commonName, (commonName as String).hasPrefix("Apple Development: "),
            let values = SecCertificateCopyValues(certificate, [subject] as CFArray, nil) as? [String: Any],
            let properties = values[subject] as? [String: Any],
            let fields = properties[kSecPropertyKeyValue as String] as? [[String: Any]],
            let unit = fields.first(where: {
                $0[kSecPropertyKeyLabel as String] as? String == kSecOIDOrganizationalUnitName as String
            }),
            let team = unit[kSecPropertyKeyValue as String] as? String, !team.isEmpty
        else { return nil }
        return Self(name: commonName as String, team: team, fingerprint: fingerprint(of: certificate))
    }

    func select(from valid: [Self]) throws -> String {
        let matches = Set(valid.filter { $0.name == name && $0.team == team }.map(\.fingerprint))
        if matches.contains(fingerprint) { return fingerprint }
        // A renewal has a different fingerprint. Never guess between identities.
        guard matches.count == 1, let renewed = matches.first else { throw CocoaError(.fileReadNoPermission) }
        return renewed
    }

    func resolve() throws -> String {
        guard let policy = SecPolicyCreateWithProperties(kSecPolicyAppleCodeSigning, nil) else {
            throw CocoaError(.fileReadNoPermission)
        }
        let query: [CFString: Any] = [
            kSecClass: kSecClassIdentity, kSecMatchPolicy: policy, kSecMatchTrustedOnly: true,
            kSecMatchValidOnDate: Date(), kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true,
        ]
        var items: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &items) == errSecSuccess,
            let identities = items as? [SecIdentity]
        else { throw CocoaError(.fileReadNoPermission) }
        return try select(from: identities.compactMap { identity in
            var certificate: SecCertificate?
            guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess,
                let certificate else { return nil }
            return Self.read(certificate)
        })
    }
}

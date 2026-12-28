import CryptoKit
import Foundation
import Security

/// Archive authentication and the Mac's privacy identity are independent.
/// Only local Apple Development builds offer to sign an authenticated update.
enum UpdateSigning: Equatable, Sendable {
    case adHoc
    case development(String)
    case distribution

    static func code(at url: URL) throws -> SecStaticCode {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return code
    }

    static func read(_ url: URL) throws -> Self {
        let code = try code(at: url)
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &info) == errSecSuccess,
            let values = info as? [String: Any]
        else { throw CocoaError(.fileReadCorruptFile) }
        if let flags = values[kSecCodeInfoFlags as String] as? UInt32,
            SecCodeSignatureFlags(rawValue: flags).contains(.adhoc) {
            return .adHoc
        }
        guard let leaf = (values[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var name: CFString?
        guard SecCertificateCopyCommonName(leaf, &name) == errSecSuccess,
            let name, (name as String).hasPrefix("Apple Development: ")
        else { return .distribution }
        // codesign selects a keychain identity by the SHA-1 fingerprint of its public certificate.
        let digest = Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data)
        return .development(digest.map { String(format: "%02x", $0) }.joined())
    }

    @concurrent static func installed() async throws -> Self { try read(Bundle.main.bundleURL) }

    func verifyContinuity(from installed: URL, to candidate: URL) throws {
        guard self != .adHoc else { return }
        let old = try Self.code(at: installed)
        let new = try Self.code(at: candidate)
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(old, [], &requirement) == errSecSuccess,
            let requirement, SecStaticCodeCheckValidity(new, [], requirement) == errSecSuccess
        else { throw CocoaError(.fileReadNoPermission) }
    }
}

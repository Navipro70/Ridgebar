import CryptoKit
import Foundation
import Testing

@testable import Ridgebar

struct UpdateTests {
    @Test func acceptsOnlyTheExpectedArchiveAndKey() throws {
        let signer = Curve25519.Signing.PrivateKey()
        let key = signer.publicKey.rawRepresentation
        let data = Data("fixture".utf8)
        let signature = try signer.signature(for: data)
        try ReleaseArchive.verify(data, signature: signature, publicKey: key)
        #expect(throws: (any Error).self) { try ReleaseArchive.verify(data, signature: signature) }
        #expect(throws: (any Error).self) {
            try ReleaseArchive.verify(data + Data([1]), signature: signature, publicKey: key)
        }
    }

    @Test func swapAndRollbackAreSymmetric() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appending(path: "installed.app")
        let new = root.appending(path: "staged.app")
        for app in [old, new] {
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            try Data(app.lastPathComponent.utf8).write(to: app.appending(path: "id"))
        }
        for expected in [new, old] {
            try ReleaseArchive.swap(old, new)
            let id = try String(contentsOf: old.appending(path: "id"), encoding: .utf8)
            #expect(id == expected.lastPathComponent)
        }
    }
}

extension UpdateTests {
    @Test func signedInstallRequiresTheSameDesignatedRequirement() throws {
        // Both fixtures have valid Apple signatures, but different identifiers.
        let original = URL(filePath: "/usr/bin/true")
        let unrelated = URL(filePath: "/usr/bin/false")
        let signing = try UpdateSigning.read(original)
        #expect(signing == .distribution)
        try signing.verifyContinuity(from: original, to: original)
        #expect(throws: (any Error).self) {
            try signing.verifyContinuity(from: original, to: unrelated)
        }
        try UpdateSigning.adHoc.verifyContinuity(from: original, to: unrelated)
    }

    @Test func cannotInferAdHocFromMissingSigningInformation() throws {
        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        #expect(throws: (any Error).self) { try UpdateSigning.read(missing) }
    }
}

struct DevelopmentSignerTests {
    private let original = DevelopmentSigner(name: "Developer", team: "A", fingerprint: "old")
    private let renewed = DevelopmentSigner(name: "Developer", team: "A", fingerprint: "new")
    private let otherTeam = DevelopmentSigner(name: "Developer", team: "B", fingerprint: "unrelated")
    private let otherDeveloper = DevelopmentSigner(name: "Someone", team: "A", fingerprint: "other")

    @Test func prefersInstalledKeyAndAcceptsOnlyAnUnambiguousRenewal() throws {
        #expect(try original.select(from: [renewed, original, otherTeam]) == "old")
        #expect(try original.select(from: [otherDeveloper, renewed, otherTeam]) == "new")
        #expect(try original.select(from: [renewed, renewed]) == "new")
        let second = DevelopmentSigner(name: "Developer", team: "A", fingerprint: "second")
        #expect(throws: (any Error).self) { try original.select(from: [renewed, second]) }
    }

    @Test func cannotSwitchDevelopersOrTeamsWhenTheOriginalExpires() {
        for available in [[], [otherDeveloper], [otherTeam], [otherDeveloper, otherTeam]] {
            #expect(throws: (any Error).self) { try original.select(from: available) }
        }
    }
}

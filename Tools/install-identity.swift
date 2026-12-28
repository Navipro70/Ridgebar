import Foundation
import Security

@main
enum InstallIdentity {
    static func main() {
        do {
            let data = try Data(contentsOf: URL(filePath: CommandLine.arguments[1]))
            guard let certificate = SecCertificateCreateWithData(nil, data as CFData) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if let signer = DevelopmentSigner.read(certificate) {
                print(try signer.resolve())
            } else {
                print(DevelopmentSigner.fingerprint(of: certificate))
            }
        } catch {
            FileHandle.standardError.write(Data("No unique matching signing identity. Keeping the installed Ridgebar.\n".utf8))
            exit(1)
        }
    }
}

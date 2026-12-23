@preconcurrency import AVFoundation

struct Microphone: Identifiable, Sendable {
    let id: String
    let name: String

    @concurrent static func available() async -> [Microphone] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
        ).devices.filter { $0.hasMediaType(.audio) }.map { Microphone(id: $0.uniqueID, name: $0.localizedName) }
    }

    @concurrent static func resolve(_ id: String) async throws -> String {
        guard await AVCaptureDevice.requestAccess(for: .audio),
            let device = id.isEmpty ? AVCaptureDevice.default(for: .audio) : AVCaptureDevice(uniqueID: id),
            device.hasMediaType(.audio), device.isConnected
        else { throw unavailable }
        return device.uniqueID
    }

    static var unavailable: NSError {
        NSError(
            domain: "Ridgebar", code: 5,
            userInfo: [
                NSLocalizedDescriptionKey: L(
                    "Check microphone access in System Settings or select another audio source.")
            ])
    }
}

/// Voice notes never create a screen stream. All session operations run on the encoder queue.
final class VoiceSession: @unchecked Sendable {
    private let session = AVCaptureSession()
    private var observers: [NSObjectProtocol] = []

    func start(
        deviceID: String, delegate: AVCaptureAudioDataOutputSampleBufferDelegate, queue: DispatchQueue,
        interrupted: @escaping @Sendable () -> Void
    ) throws {
        guard let device = AVCaptureDevice(uniqueID: deviceID) else { throw Microphone.unavailable }
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()
        guard session.canAddInput(input) else { throw Microphone.unavailable }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw Microphone.unavailable }
        session.addOutput(output)
        output.setSampleBufferDelegate(delegate, queue: queue)
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) {
                _ in interrupted()
            })
        observers.append(
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) {
                _ in interrupted()
            })
        session.startRunning()
        guard session.isRunning else { throw Microphone.unavailable }
    }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        session.stopRunning()
    }
}

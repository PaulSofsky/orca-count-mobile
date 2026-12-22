import SwiftUI
import Capacitor
import AVFoundation

public struct CapacitorView: UIViewControllerRepresentable {
    public func makeUIViewController(context: Context) -> CAPBridgeViewController {
        OrcaBridgeViewController()
    }

    public func updateUIViewController(_ vc: CAPBridgeViewController, context: Context) {}
}

/// The Capacitor screen, with Orca Count's own phone features added.
class OrcaBridgeViewController: CAPBridgeViewController {
    override func capacitorDidLoad() {
        bridge?.registerPluginInstance(MicStreamPlugin())
    }
}

/// The microphone, given straight to the voice listener in the page as one steady stream of sound:
/// 16,000 samples a second, one channel, sent about 25 times a second. No recording and no stitching,
/// so no words are lost between pieces (the problem with recording in the browser on iPhone).
@objc(MicStreamPlugin)
public class MicStreamPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "MicStreamPlugin"
    public let jsName = "MicStream"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "start", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "stop", returnType: CAPPluginReturnPromise),
    ]

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var running = false
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    @objc func start(_ call: CAPPluginCall) {
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            DispatchQueue.main.async {
                guard granted else {
                    call.reject("denied")
                    return
                }
                do {
                    try self.begin()
                    call.resolve(["rate": 16000])
                } catch {
                    call.reject("failed: \(error.localizedDescription)")
                }
            }
        }
    }

    @objc func stop(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            self.end()
            call.resolve()
        }
    }

    private func begin() throws {
        if running { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers])
        try session.setActive(true)
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, let made = AVAudioConverter(from: inFormat, to: outFormat) else {
            throw NSError(domain: "MicStream", code: 1, userInfo: [NSLocalizedDescriptionKey: "no microphone input"])
        }
        converter = made
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: inFormat) { [weak self] buffer, _ in
            self?.send(buffer)
        }
        engine.prepare()
        try engine.start()
        running = true
    }

    private func end() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func send(_ buffer: AVAudioPCMBuffer) {
        guard let converter = converter else { return }
        let ratio = outFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
        var supplied = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = out.floatChannelData?[0] else { return }
        let count = Int(out.frameLength)
        if count == 0 { return }
        var data = Data(count: count * 2)
        data.withUnsafeMutableBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for index in 0..<count {
                let value = max(-1, min(1, channel[index]))
                samples[index] = Int16(value * 32767).littleEndian
            }
        }
        notifyListeners("audio", data: ["pcm": data.base64EncodedString()])
    }
}

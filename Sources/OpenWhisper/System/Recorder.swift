@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import IOKit

// The microphone, as a stream of small pieces.
//
// Everything runs on its own queue. Opening a microphone can take a tenth of
// a second and with some headsets a full one, and during that time neither
// the keyboard nor the animation may stand still.

enum RecorderError: Error { case noMicrophone, failed(String) }

struct Microphone: Identifiable, Hashable {
    let id: String
    let name: String
}

final class Recorder: NSObject, @unchecked Sendable, AVCaptureAudioDataOutputSampleBufferDelegate {
    static let shared = Recorder()

    let meter = Meter()

    private let queue = DispatchQueue(label: "openwhisper.recorder", qos: .userInteractive)
    private var session: AVCaptureSession?
    private var device: AVCaptureDevice?
    private var wanted = ""
    private var isRunning = false
    /// Counts dictations, so the end of one cannot close the next.
    private var run = 0
    private var onAudio: ((Data) -> Void)?
    private var onFailure: ((RecorderError) -> Void)?
    private var pending = Data()
    private var firstSample: DispatchTime?
    private var asked = DispatchTime.now()

    /// 60 ms. Small enough to feel live, large enough to be cheap.
    private let pieceSize = GeminiLive.sampleRate * 2 * 60 / 1_000

    override private init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(deviceGone(_:)),
                           name: .AVCaptureDeviceWasDisconnected, object: nil)
        center.addObserver(self, selector: #selector(sessionFailed(_:)),
                           name: .AVCaptureSessionRuntimeError, object: nil)
    }

    // ------------------------------------------------------------ devices

    static var microphones: [Microphone] {
        devices.map { Microphone(id: $0.uniqueID, name: $0.localizedName) }
    }

    private static var devices: [AVCaptureDevice] {
        let types: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) { types = [.microphone] }
        else { types = [.builtInMicrophone, .externalUnknown] }
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .audio, position: .unspecified)
            .devices.filter { $0.hasMediaType(.audio) }
    }

    /// The chosen microphone, or a sensible one.
    ///
    /// The system's choice is right, except for Bluetooth headphones: opening
    /// their microphone takes a second and turns the music into a telephone
    /// call. The Mac's own microphone is faster and usually hears better, as
    /// long as the lid is open.
    private static func choose(_ wanted: String) -> AVCaptureDevice? {
        let all = devices
        if !wanted.isEmpty, let device = all.first(where: { $0.uniqueID == wanted && $0.isConnected }) { return device }
        let standard = AVCaptureDevice.default(for: .audio)
        if let standard, isBluetooth(standard), !isLidClosed, let own = all.first(where: isBuiltIn) { return own }
        return standard ?? all.first
    }

    // Four-letter codes from CoreAudio's AudioHardwareBase.h.
    private static func isBluetooth(_ device: AVCaptureDevice) -> Bool {
        device.transportType == 0x626C_7565 || device.transportType == 0x626C_6561      // 'blue', 'blea'
    }

    private static func isBuiltIn(_ device: AVCaptureDevice) -> Bool { device.transportType == 0x626C_746E }   // 'bltn'

    private static var isLidClosed: Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
        return value?.takeRetainedValue() as? Bool ?? false
    }

    // ------------------------------------------------------------ control

    /// Both callbacks arrive on the recorder's queue.
    func start(microphone: String, onAudio: @escaping (Data) -> Void,
               onFailure: @escaping (RecorderError) -> Void) {
        let now = DispatchTime.now()
        queue.async {
            // The last dictation may still be waiting for its final syllable.
            self.flush()
            self.run += 1
            self.onAudio = onAudio
            self.onFailure = onFailure
            self.meter.reset()
            self.asked = now
            self.wanted = microphone
            self.firstSample = nil
            self.isRunning = true
            self.open()
        }
    }

    /// Stops after the last syllable. People let go of the key while they
    /// are still finishing the word, and the microphone delivers late, so
    /// the end is given a moment: short when it is quiet, longer when not.
    func stop(then: @escaping () -> Void) {
        queue.async {
            guard self.isRunning else { then(); return }
            self.linger(self.run, until: .now() + 0.22, atLeast: .now() + 0.09, then: then)
        }
    }

    private func linger(_ run: Int, until end: DispatchTime, atLeast start: DispatchTime,
                        then: @escaping () -> Void) {
        queue.asyncAfter(deadline: .now() + 0.03) {
            guard self.isRunning, self.run == run else { then(); return }
            if .now() >= end || (.now() >= start && self.meter.level < 0.22) {
                self.flush()
                self.onAudio = nil
                self.isRunning = false
                // The text first. Closing the microphone can take a while.
                then()
                self.close()
            } else {
                self.linger(run, until: end, atLeast: start, then: then)
            }
        }
    }

    func cancel() {
        queue.async {
            self.pending = Data()
            self.close()
        }
    }

    private func flush() {
        if !pending.isEmpty { onAudio?(pending) }
        pending = Data()
    }

    /// A little work in advance, so the first dictation opens as quickly as
    /// the others. Does not touch the microphone.
    func prepare(microphone: String) {
        queue.async {
            guard !self.isRunning, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
            self.wanted = microphone
            _ = try? self.build()
        }
    }

    // ------------------------------------------------------------ private

    private func open() {
        do {
            let session = try build()
            session.startRunning()
            guard session.isRunning else { throw RecorderError.failed("the audio session did not start") }
        } catch {
            let report = onFailure
            flush()
            close()
            report?(error as? RecorderError ?? .failed(error.localizedDescription))
        }
    }

    private func close() {
        isRunning = false
        onAudio = nil
        onFailure = nil
        session?.stopRunning()
    }

    /// Reuses the session as long as the microphone is the same.
    private func build() throws -> AVCaptureSession {
        guard let device = Self.choose(wanted) else { throw RecorderError.noMicrophone }
        if let session, self.device?.uniqueID == device.uniqueID, self.device?.isConnected == true { return session }
        session?.stopRunning()
        session = nil

        let fresh = AVCaptureSession()
        fresh.beginConfiguration()
        let input = try AVCaptureDeviceInput(device: device)
        guard fresh.canAddInput(input) else { throw RecorderError.failed("the microphone cannot be used") }
        fresh.addInput(input)

        let output = AVCaptureAudioDataOutput()
        // The system converts to what Gemini wants, whatever the device has.
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Double(GeminiLive.sampleRate),
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard fresh.canAddOutput(output) else { throw RecorderError.failed("the microphone gives no sound") }
        fresh.addOutput(output)
        fresh.commitConfiguration()

        session = fresh
        self.device = device
        Log.write("microphone: \(Self.isBuiltIn(device) ? "built in" : Self.isBluetooth(device) ? "Bluetooth" : "external")")
        return fresh
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard isRunning, let block = CMSampleBufferGetDataBuffer(buffer) else { return }
        let length = CMBlockBufferGetDataLength(block)
        guard length > 1 else { return }
        var bytes = Data(count: length)
        let status = bytes.withUnsafeMutableBytes { target in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: target.baseAddress!)
        }
        guard status == kCMBlockBufferNoErr else { return }

        if firstSample == nil {
            firstSample = .now()
            Log.write("microphone open after \((DispatchTime.now().uptimeNanoseconds - asked.uptimeNanoseconds) / 1_000_000) ms")
        }
        bytes.withUnsafeBytes { meter.note($0.bindMemory(to: Int16.self)) }
        pending.append(bytes)
        guard pending.count >= pieceSize else { return }
        onAudio?(pending)
        pending = Data()
    }

    @objc private func deviceGone(_ note: Notification) {
        let gone = (note.object as? AVCaptureDevice)?.uniqueID
        queue.async {
            guard gone == self.device?.uniqueID else { return }
            self.session?.stopRunning()
            self.session = nil
            self.device = nil
            // Headset unplugged in the middle of a sentence: go on with the
            // next best microphone.
            if self.isRunning {
                Log.write("the microphone was unplugged, switching")
                self.open()
            }
        }
    }

    @objc private func sessionFailed(_ note: Notification) {
        let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
        queue.async {
            guard (note.object as? AVCaptureSession) === self.session else { return }
            Log.write("audio session failed: \(error?.code ?? 0)")
            self.session?.stopRunning()
            self.session = nil
            self.device = nil
            if self.isRunning { self.open() }
        }
    }
}

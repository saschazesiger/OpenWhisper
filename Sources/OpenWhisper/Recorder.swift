@preconcurrency import AVFoundation
import Foundation

// Captures the microphone into a WAV in memory.
//
// 16 kHz mono is what speech models want; sending 48 kHz stereo would make
// the upload six times larger without making a single word more accurate.

/// The samples are written from the audio thread and read from the main
/// thread, so they live behind a lock instead of inside the @MainActor class.
private final class SampleStore: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var peak: Float = 0

    func append(_ bytes: UnsafeRawBufferPointer) {
        lock.lock()
        data.append(contentsOf: bytes)
        lock.unlock()
    }

    func note(level: Float) {
        lock.lock()
        peak = max(peak, level)
        lock.unlock()
    }

    /// Reading the level also resets it: the indicator asks a few times a
    /// second and wants the loudest moment since it last looked.
    func takeLevel() -> Float {
        lock.lock()
        defer { peak = 0; lock.unlock() }
        return peak
    }

    func take() -> Data {
        lock.lock()
        defer { data = Data(); lock.unlock() }
        return data
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return data.count
    }
}

enum RecorderError: LocalizedError {
    case noInputDevice
    case engineFailed(String)
    case tooShort

    var errorDescription: String? {
        switch self {
        case .noInputDevice:
            return "No microphone found. Check Sound in System Settings."
        case .engineFailed(let why):
            return "The microphone could not be started: \(why)"
        case .tooShort:
            return "That was too short to transcribe."
        }
    }
}

@MainActor
final class Recorder {
    static let sampleRate: Double = 16_000

    private let engine = AVAudioEngine()
    private let store = SampleStore()
    private var converter: AVAudioConverter?
    private var startedAt: Date?
    private(set) var isRecording = false

    /// 0…1, already smoothed for display.
    private(set) var level: Float = 0

    /// The loudest moment of the current recording. Written to the log when
    /// the recording ends: if the meter ever looks dead again, this says
    /// whether the microphone was quiet or the scale was wrong.
    private(set) var peak: Float = 0

    var duration: TimeInterval {
        guard let startedAt else { return 0 }
        return Date().timeIntervalSince(startedAt)
    }

    // ------------------------------------------------------------ control

    func start() throws {
        guard !isRecording else { return }

        let input = engine.inputNode
        let inputFormat = input.inputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw RecorderError.noInputDevice
        }

        guard let outputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                               sampleRate: Self.sampleRate,
                                               channels: 1,
                                               interleaved: true),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat)
        else { throw RecorderError.engineFailed("unsupported input format") }

        converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        self.converter = converter

        let store = self.store
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { buffer, _ in
            Self.consume(buffer: buffer, converter: converter,
                         outputFormat: outputFormat, store: store)
        }

        _ = store.take()
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw RecorderError.engineFailed(error.localizedDescription)
        }

        startedAt = Date()
        isRecording = true
        level = 0
        peak = 0
    }

    /// Stops and returns a finished WAV file, or nil if barely anything was
    /// captured.
    @discardableResult
    func stop() -> (wav: Data, duration: TimeInterval)? {
        guard isRecording else { return nil }
        let seconds = duration
        finish()

        let pcm = store.take()
        // Under a quarter of a second is almost always a mis-tap.
        guard pcm.count > Int(Self.sampleRate * 0.25) * 2 else { return nil }
        return (Self.wav(fromPCM: pcm), seconds)
    }

    func cancel() {
        guard isRecording else { return }
        finish()
        _ = store.take()
    }

    private func finish() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        converter = nil
        isRecording = false
        startedAt = nil
        level = 0
    }

    /// Called by the indicator's timer.
    func pollLevel() -> Float {
        let latest = store.takeLevel()
        peak = max(peak, latest)
        // Fall back slowly, rise instantly: a meter that drops as fast as
        // the signal looks broken.
        level = max(latest, level * 0.72)
        return min(1, level)
    }

    // ------------------------------------------------------------ audio thread

    private nonisolated static func consume(buffer: AVAudioPCMBuffer,
                                            converter: AVAudioConverter,
                                            outputFormat: AVAudioFormat,
                                            store: SampleStore) {
        if let channel = buffer.floatChannelData?[0] {
            var sum: Float = 0
            let frames = Int(buffer.frameLength)
            for i in 0..<frames { sum += channel[i] * channel[i] }
            if frames > 0 {
                store.note(level: loudness(sqrt(sum / Float(frames))))
            }
        }

        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity)
        else { return }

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
        guard error == nil, out.frameLength > 0, let samples = out.int16ChannelData else { return }

        samples[0].withMemoryRebound(to: UInt8.self, capacity: Int(out.frameLength) * 2) { raw in
            store.append(UnsafeRawBufferPointer(start: raw, count: Int(out.frameLength) * 2))
        }
    }

    /// Turns a linear RMS into the 0…1 a meter should show.
    ///
    /// Hearing is logarithmic and microphones are quiet. Into a laptop, a
    /// whisper arrives around −48 dBFS, ordinary speech around −32, and even
    /// shouting rarely passes −10. On a linear scale all of that sits in the
    /// bottom tenth of the meter, so the bars stay flat until someone
    /// raises their voice — while the transcript comes back perfectly, which
    /// makes the meter look broken rather than deaf.
    ///
    /// Decibels between a quiet room and a loud voice fix that: normal
    /// speech lands around two thirds, a whisper still moves the bars, and
    /// an empty room stays flat.
    /// `nonisolated` because it runs on the audio thread, where the main
    /// actor is the last place this should have to go.
    nonisolated static func loudness(_ rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        let floor: Float = -58      // a quiet room
        let ceiling: Float = -14    // a raised voice
        return max(0, min(1, (decibels - floor) / (ceiling - floor)))
    }

    // ------------------------------------------------------------ WAV

    /// A 44-byte RIFF header in front of the raw samples. That is the whole
    /// file format, and it saves pulling in AVAudioFile plus a temp file.
    static func wav(fromPCM pcm: Data) -> Data {
        let channels: UInt16 = 1
        let bits: UInt16 = 16
        let rate = UInt32(sampleRate)
        let byteRate = rate * UInt32(channels) * UInt32(bits / 8)
        let blockAlign = channels * (bits / 8)

        var header = Data()
        func ascii(_ s: String) { header.append(contentsOf: Array(s.utf8)) }
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }

        ascii("RIFF");  u32(UInt32(36 + pcm.count)); ascii("WAVE")
        ascii("fmt ");  u32(16); u16(1); u16(channels)
        u32(rate); u32(byteRate); u16(blockAlign); u16(bits)
        ascii("data");  u32(UInt32(pcm.count))

        return header + pcm
    }
}

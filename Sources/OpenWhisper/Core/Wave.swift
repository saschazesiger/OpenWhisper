import Foundation

// How loud it is, and the pure arithmetic behind the moving bars.

/// Written by the audio thread, read by whoever draws. Nothing is published:
/// the waveform asks when it needs a value, so sound costs no redraws of
/// anything else.
final class Meter: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Float = 0
    private var loudest: Float = 0
    private var isSilent = true

    func note(_ samples: UnsafeBufferPointer<Int16>) {
        guard !samples.isEmpty else { return }
        var sum = 0.0
        var any = false
        for sample in samples {
            if sample != 0 { any = true }
            let value = Double(sample) / 32_768
            sum += value * value
        }
        let level = Self.loudness(Float((sum / Double(samples.count)).squareRoot()))
        lock.lock()
        current = level
        loudest = max(loudest, level)
        if any { isSilent = false }
        lock.unlock()
    }

    func reset() { lock.lock(); current = 0; loudest = 0; isSilent = true; lock.unlock() }

    var level: Float { lock.lock(); defer { lock.unlock() }; return current }
    var peak: Float { lock.lock(); defer { lock.unlock() }; return loudest }
    /// Not a single sample other than zero: the microphone is muted by
    /// hardware or by the system, not just quiet.
    var isDead: Bool { lock.lock(); defer { lock.unlock() }; return isSilent }

    /// From RMS to 0…1 the way ears work. A whisper into a laptop arrives
    /// around −48 dB, normal speech around −32, shouting hardly above −10.
    static func loudness(_ rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return max(0, min(1, (decibels + 56) / 40))
    }
}

/// The bars. Each one follows the voice with its own inertia, so the row
/// moves like something alive and not like a meter.
struct WaveMotion {
    let count: Int
    private(set) var heights: [Double]
    private var last: Double?
    private var energy = 0.0

    init(count: Int) {
        self.count = count
        heights = Array(repeating: 0, count: count)
    }

    /// `level` 0…1, `time` in seconds. Returns heights 0…1.
    mutating func step(level: Double, time: Double) {
        let delta = min(0.05, max(0.001, time - (last ?? time - 0.016)))
        last = time
        // Quick to rise, slow to fall.
        energy += (level - energy) * (1 - exp(-delta * (level > energy ? 26 : 7)))
        let middle = Double(count - 1) / 2
        for index in 0..<count {
            let distance = abs(Double(index) - middle) / max(1, middle)
            let envelope = exp(-distance * distance * 2.4)
            let i = Double(index)
            let ripple = 0.62 + 0.38 * sin(time * (7.3 + i.truncatingRemainder(dividingBy: 3) * 1.9) + i * 1.7)
                * cos(time * 3.1 - i * 0.9)
            let target = max(0.02, energy * envelope * ripple * 1.15)
            heights[index] += (min(1, target) - heights[index]) * (1 - exp(-delta * 22))
        }
    }

    /// The bars while Gemini is thinking: one calm wave running through.
    static func thinking(count: Int, time: Double) -> [Double] {
        (0..<count).map { index in
            let phase = time * 1.35 - Double(index) / Double(count) * 1.1
            let position = phase - phase.rounded(.down)
            return 0.1 + 0.5 * exp(-pow((position - 0.5) * 5.2, 2))
        }
    }
}

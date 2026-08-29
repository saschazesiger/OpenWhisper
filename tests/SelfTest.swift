import AppKit
import Foundation

// Checks the parts that are easy to get wrong and hard to notice: the WAV
// header, the cleanup that decides what lands on the clipboard, the hotkey
// encoding, and whether OpenRouter still lists models that can hear.
//
//     ./tests/run-tests.sh
//
// No API key needed. The one network test is skipped when offline.

private var failures = 0
private var checks = 0

private func check(_ condition: Bool, _ description: String) {
    checks += 1
    if condition {
        print("  ok    \(description)")
    } else {
        failures += 1
        print("  FAIL  \(description)")
    }
}

private func section(_ title: String) { print("\n\(title)") }

@main
enum SelfTest {
    static func main() async {
        section("WAV encoder")
        // A second of 440 Hz at 16 kHz, mono, 16-bit.
        var pcm = Data()
        for index in 0..<16_000 {
            let value = Int16(sin(Double(index) / 16_000 * 440 * 2 * .pi) * 12_000)
            withUnsafeBytes(of: value.littleEndian) { pcm.append(contentsOf: $0) }
        }
        let wav = Recorder.wav(fromPCM: pcm)

        check(wav.count == pcm.count + 44, "header is 44 bytes")
        check(String(decoding: wav[0..<4], as: UTF8.self) == "RIFF", "starts with RIFF")
        check(String(decoding: wav[8..<12], as: UTF8.self) == "WAVE", "declares WAVE")
        check(le32(wav, 4) == UInt32(wav.count - 8), "RIFF size counts the rest of the file")
        check(le32(wav, 40) == UInt32(pcm.count), "data chunk size matches the samples")
        check(le16(wav, 22) == 1, "one channel")
        check(le32(wav, 24) == 16_000, "16 kHz")
        check(le16(wav, 34) == 16, "16 bits per sample")
        check(le32(wav, 28) == 32_000, "byte rate matches rate x channels x width")

        let path = NSTemporaryDirectory() + "openwhisper-selftest.wav"
        try? wav.write(to: URL(fileURLWithPath: path))
        check(readableBySystem(path), "macOS itself can read the file back")
        try? FileManager.default.removeItem(atPath: path)

        section("Transcript cleanup")
        check(OpenRouter.clean("  Hello there.  ") == "Hello there.", "trims whitespace")
        check(OpenRouter.clean("```\nHello there.\n```") == "Hello there.", "removes a code fence")
        check(OpenRouter.clean("```text\nHello.\n```") == "Hello.", "removes a labelled fence")
        check(OpenRouter.clean("Transcript: Hello.") == "Hello.", "removes a Transcript: prefix")
        check(OpenRouter.clean("\"Hello there.\"") == "Hello there.", "unwraps a fully quoted line")
        check(OpenRouter.clean("She said \"hi\" to me.") == "She said \"hi\" to me.",
              "leaves quotes inside the sentence alone")
        check(OpenRouter.clean("") == "", "empty stays empty")

        section("Hotkey")
        let stored = try? JSONEncoder().encode(Hotkey.rightCommand)
        let restored = stored.flatMap { try? JSONDecoder().decode(Hotkey.self, from: $0) }
        check(restored == Hotkey.rightCommand, "survives a save and load")
        check(Hotkey.rightCommand.label.contains("right"), "right Command says which side")
        check(Hotkey(kind: .key, modifier: nil, keyCode: 49,
                     flags: CGEventFlags.maskAlternate.rawValue).label == "\u{2325} Space",
              "a combination prints as Option Space")
        check(Hotkey(kind: .modifier, modifier: .fn, keyCode: nil, flags: 0).usesFn,
              "Fn is recognised as Fn")

        let keyCodes = ModifierKey.allCases.map(\.keyCode)
        check(Set(keyCodes).count == keyCodes.count, "every modifier has its own keycode")
        let masks = ModifierKey.allCases.map(\.mask)
        check(Set(masks).count == masks.count, "every modifier has its own flag bit")
        check(ModifierKey.fn.keyCode == 63, "Fn is keycode 63")
        check(ModifierKey.allCases.allSatisfy { ModifierKey.allKeyCodes.contains($0.keyCode) },
              "all modifier keycodes are in the guard list")
        check(!ModifierKey.allKeyCodes.contains(123) && !ModifierKey.allKeyCodes.contains(126),
              "arrow keys are not treated as modifiers")

        section("Prompt")
        await MainActor.run {
            let preferences = Preferences.shared
            preferences.style = .verbatim
            preferences.language = .german
            let prompt = preferences.systemPrompt
            check(prompt.contains("German"), "names the chosen language")
            check(prompt.contains("word for word"), "carries the verbatim rule")
            check(prompt.contains("Never answer"), "tells the model not to obey the audio")
            preferences.style = .polished
            check(preferences.systemPrompt.contains("grammar"), "style change reaches the prompt")
        }

        section("Cost formatting")
        check(0.0.asCost == "$0", "zero is plain")
        check(0.00091.asCost == "$0.0009", "fractions of a cent keep four digits")
        check(1.5.asCost == "$1.50", "dollars use two")
        check(TimeInterval(9).asDuration == "9 s", "seconds")
        check(TimeInterval(75).asDuration == "1:15 min", "minutes and seconds")

        section("OpenRouter model list (live)")
        do {
            let models = try await OpenRouter.models()
            check(!models.isEmpty, "the API returns models that accept audio")
            check(models.allSatisfy { !$0.id.hasSuffix(":batch") }, "batch variants are filtered out")
            check(models.allSatisfy { !$0.id.hasPrefix("openrouter/auto") }, "the auto router is filtered out")
            check(models.contains { $0.isCommonChoice }, "at least one is flagged as a common choice")
            check(zip(models, models.dropFirst()).allSatisfy { $0.costPerMinute <= $1.costPerMinute },
                  "the list is sorted by price")
            print("        \(models.count) audio models, cheapest "
                  + "\(models.first.map { "\($0.id) at \($0.costPerMinute.asCost)/min" } ?? "—")")
        } catch {
            print("  skip  no network: \(error.localizedDescription)")
        }

        print("\n\(checks - failures)/\(checks) checks passed")
        exit(failures == 0 ? 0 : 1)
    }

    private static func le32(_ data: Data, _ offset: Int) -> UInt32 {
        data[offset..<offset + 4].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }

    private static func le16(_ data: Data, _ offset: Int) -> UInt16 {
        data[offset..<offset + 2].reversed().reduce(UInt16(0)) { $0 << 8 | UInt16($1) }
    }

    /// Round-trips the file through the system's own audio reader, which is
    /// a stricter judge of the header than any assertion here.
    private static func readableBySystem(_ path: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/afinfo")
        process.arguments = [path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try? process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}

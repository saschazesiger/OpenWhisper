import AppKit
import Foundation

// Fixtures for the screenshots in the README.
//
// `tools/shots.swift` renders the real views with these values, so the
// pictures in the documentation are the actual app and can be regenerated
// after any change — without exposing a real API key or anyone's private
// transcripts. Switched on by an environment variable, so a normal launch
// never touches this.

enum Demo {
    static let isOn = ProcessInfo.processInfo.environment["OPENWHISPER_DEMO"] == "1"

    static let key = "sk-or-v1-9f3c2b7a41d85e6079bc4f21a83d5e0c7b9f1a4e6d2c8b05"
    static let model = "google/gemini-3.7-flash"
    static let modelName = "Google: Gemini 3.7 Flash"

    /// The shots tool is a bare executable, so it has no bundle icon of its
    /// own; the real one is loaded from the repository instead.
    static var icon: NSImage? { NSImage(contentsOfFile: "assets/AppIcon.icns") }

    static let account = KeyInfo(label: "OpenWhisper", usage: 3.42, limit: 15, isFreeTier: false)

    static let models: [ORModel] = [
        // Dictation side: models that can hear.
        ORModel(id: "google/gemini-3.7-flash", name: "Google: Gemini 3.7 Flash",
                summary: "", contextLength: 1_048_576,
                audioPrice: 0.00000075, promptPrice: 0.00000075, completionPrice: 0.00000375,
                acceptsAudio: true),
        ORModel(id: "google/gemini-2.5-flash-lite", name: "Google: Gemini 2.5 Flash Lite",
                summary: "", contextLength: 1_048_576,
                audioPrice: 0.0000003, promptPrice: 0.0000001, completionPrice: 0.0000004,
                acceptsAudio: true),
        ORModel(id: "openai/gpt-audio-mini", name: "OpenAI: GPT Audio Mini",
                summary: "", contextLength: 128_000,
                audioPrice: 0.0000006, promptPrice: 0.0000006, completionPrice: 0.0000024,
                acceptsAudio: true),
        ORModel(id: "google/gemini-2.5-pro", name: "Google: Gemini 2.5 Pro",
                summary: "", contextLength: 1_048_576,
                audioPrice: 0.00000125, promptPrice: 0.00000125, completionPrice: 0.00001,
                acceptsAudio: true),
        ORModel(id: "mistralai/voxtral-small-24b-2507", name: "Mistral: Voxtral Small 24B",
                summary: "", contextLength: 32_768,
                audioPrice: 0.0000012, promptPrice: 0.0000001, completionPrice: 0.0000003,
                acceptsAudio: true),
        ORModel(id: "openai/gpt-audio", name: "OpenAI: GPT Audio",
                summary: "", contextLength: 128_000,
                audioPrice: 0.000032, promptPrice: 0.0000025, completionPrice: 0.00001,
                acceptsAudio: true),

        // Second-pass side: text only, and cheap enough not to think about.
        ORModel(id: "qwen/qwen3.7-flash", name: "Qwen: Qwen3.7 Flash",
                summary: "", contextLength: 262_144,
                audioPrice: 0, promptPrice: 0.00000003, completionPrice: 0.00000013,
                acceptsAudio: false),
        ORModel(id: "mistralai/ministral-8b-2512", name: "Mistral: Ministral 3 8B",
                summary: "", contextLength: 128_000,
                audioPrice: 0, promptPrice: 0.00000015, completionPrice: 0.00000015,
                acceptsAudio: false),
        ORModel(id: "z-ai/glm-5.3-flash", name: "Z.ai: GLM 5.3 Flash",
                summary: "", contextLength: 200_000,
                audioPrice: 0, promptPrice: 0.000000075, completionPrice: 0.00000025,
                acceptsAudio: false),
        ORModel(id: "amazon/nova-lite-v1", name: "Amazon: Nova Lite 1.0",
                summary: "", contextLength: 300_000,
                audioPrice: 0, promptPrice: 0.00000006, completionPrice: 0.00000024,
                acceptsAudio: false),
    ]

    static let rewriteModel = "qwen/qwen3.7-flash"
    static let rewriteModelName = "Qwen: Qwen3.7 Flash"

    static let lastText = "Let's move the design review to Thursday afternoon — the prototype "
        + "won't be ready before Wednesday evening, and I'd rather show something finished."

    static var entries: [Entry] {
        let now = Date()
        func entry(_ minutes: Double, _ seconds: Double, _ cost: Double, _ text: String,
                   raw: String? = nil) -> Entry {
            Entry(date: now.addingTimeInterval(-minutes * 60), duration: seconds, model: model,
                  text: text, cost: cost, audioTokens: Int(seconds * 32), outputTokens: 48,
                  language: "auto", style: "clean",
                  rawText: raw, rewriteModel: raw == nil ? nil : rewriteModel,
                  rewriteCost: raw == nil ? nil : 0.0001)
        }
        return [
            entry(6, 11.4, 0.0009, lastText),
            entry(38, 6.2, 0.0005,
                  "Ship the release notes with the build, not after it. People read them once."),
            entry(96, 24.8, 0.0021,
                  "For the migration: keep the old endpoint alive for two releases, log every "
                  + "call that still hits it, and only remove it once a week has gone by with "
                  + "nothing in the log. That way nobody finds out the hard way.",
                  raw: "So for the migration, um, I think we keep the old endpoint alive for, "
                  + "like, two releases, and we log every call that still hits it, and then we "
                  + "only remove it once a week has gone by with nothing in the log. That way "
                  + "nobody, you know, finds out the hard way."),
            entry(180, 9.7, 0.0008,
                  "Reminder to myself — the invoice for the studio is due on the fourteenth."),
            entry(1_440, 15.3, 0.0013,
                  "The bug only shows up when the tap is rebuilt while a key is still held down. "
                  + "Add a test for that path before touching anything else."),
        ]
    }
}

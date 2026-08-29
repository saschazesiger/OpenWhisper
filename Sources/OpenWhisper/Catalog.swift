import Foundation
import SwiftUI

/// The list of audio-capable models, fetched from OpenRouter and kept for
/// the session. Shared by the setup flow and the OpenRouter page so the list
/// is only pulled once.
@MainActor
final class ModelCatalog: ObservableObject {
    static let shared = ModelCatalog()

    /// Everything the API returned, minus what a live app cannot use.
    @Published private(set) var all: [ORModel] = []
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?
    @Published private(set) var loadedAt: Date?

    private init() {}

    /// The dictation list: models that can actually hear, cheapest first.
    var audioModels: [ORModel] {
        all.filter(\.acceptsAudio).sorted { $0.costPerMinute < $1.costPerMinute }
    }

    /// The second-pass list: everything, because rewriting only needs text.
    var textModels: [ORModel] {
        all.sorted { $0.costPerRewrite < $1.costPerRewrite }
    }

    func loadIfNeeded() async {
        if Demo.isOn { all = Demo.models; return }
        guard all.isEmpty, !isLoading else { return }
        await load()
    }

    func load() async {
        if Demo.isOn { all = Demo.models; return }
        isLoading = true
        error = nil
        do {
            all = try await OpenRouter.models()
            loadedAt = Date()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    func model(withID id: String) -> ORModel? { all.first { $0.id == id } }
}

/// Live credit information for the key in Settings.
@MainActor
final class AccountStatus: ObservableObject {
    static let shared = AccountStatus()

    @Published private(set) var info: KeyInfo?
    @Published private(set) var isChecking = false
    @Published private(set) var error: String?

    private init() {}

    func refresh() async {
        if Demo.isOn { info = Demo.account; return }
        let key = Preferences.shared.apiKey
        guard !key.isEmpty else { info = nil; error = nil; return }
        isChecking = true
        error = nil
        do {
            info = try await OpenRouter.keyInfo(key: key)
        } catch {
            info = nil
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isChecking = false
    }
}

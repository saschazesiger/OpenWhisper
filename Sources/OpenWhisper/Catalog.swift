import Foundation
import SwiftUI

/// The list of audio-capable models, fetched from OpenRouter and kept for
/// the session. Shared by the setup flow and the OpenRouter page so the list
/// is only pulled once.
@MainActor
final class ModelCatalog: ObservableObject {
    static let shared = ModelCatalog()

    @Published private(set) var models: [ORModel] = []
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?
    @Published private(set) var loadedAt: Date?

    private init() {}

    func loadIfNeeded() async {
        if Demo.isOn { models = Demo.models; return }
        guard models.isEmpty, !isLoading else { return }
        await load()
    }

    func load() async {
        if Demo.isOn { models = Demo.models; return }
        isLoading = true
        error = nil
        do {
            models = try await OpenRouter.models()
            loadedAt = Date()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isLoading = false
    }

    func filtered(_ query: String) -> [ORModel] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return models }
        return models.filter {
            $0.id.lowercased().contains(needle) || $0.name.lowercased().contains(needle)
        }
    }

    func model(withID id: String) -> ORModel? { models.first { $0.id == id } }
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

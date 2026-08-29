import SwiftUI

/// The model list. Pulled live from OpenRouter and filtered to models that
/// actually accept audio, so nothing in here can fail with "this model
/// cannot hear".
struct ModelPicker: View {
    @EnvironmentObject var catalog: ModelCatalog
    @EnvironmentObject var preferences: Preferences
    @State private var query = ""
    var height: CGFloat = 300

    private var results: [ORModel] {
        catalog.filtered(query).sorted { a, b in
            if a.isCommonChoice != b.isCommonChoice { return a.isCommonChoice }
            return a.costPerMinute < b.costPerMinute
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("Search models", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if catalog.isLoading { ProgressView().controlSize(.small) }
                Button {
                    Task { await catalog.load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Reload the list from OpenRouter")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))

            if let error = catalog.error {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
                    Text(error).font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Try again") { Task { await catalog.load() } }
                        .controlSize(.small)
                }
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(results) { model in
                        row(model)
                        Divider()
                    }
                    if results.isEmpty, !catalog.isLoading {
                        Text(catalog.models.isEmpty
                             ? "No models loaded yet."
                             : "Nothing matches “\(query)”.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 24)
                    }
                }
            }
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))

            Text("Roughly \(results.count) models can take audio. The price is an estimate for one "
                 + "minute of speech; the History page records what each transcript actually cost.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func price(_ model: ORModel) -> String {
        if model.isFree { return "free" }
        if model.costPerMinute > 0 { return "~\(model.costPerMinute.asCost) / min" }
        return "price unknown"
    }

    private func row(_ model: ORModel) -> some View {
        let selected = preferences.model == model.id
        return Button {
            preferences.model = model.id
            preferences.modelName = model.name
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? accent : Color.secondary)
                    .font(.system(size: 13))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(model.name).font(.system(size: 12.5, weight: .medium))
                        if model.isCommonChoice { Pill(text: "popular for dictation", color: accent) }
                    }
                    Text(model.id)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(price(model))
                        .font(.system(size: 11, weight: .medium))
                    Text(model.isFree ? "no charge" : "estimate")
                        .font(.system(size: 9.5)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
            .background(selected ? accent.opacity(0.09) : Color.clear)
        }
        .buttonStyle(.plain)
    }
}

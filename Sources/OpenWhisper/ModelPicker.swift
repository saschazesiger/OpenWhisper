import SwiftUI

/// The model list, live from OpenRouter.
///
/// Used twice: for dictation, filtered to models that can hear and priced by
/// the minute, and for the second pass, where any text model will do and the
/// price that matters is per rewrite.
struct ModelPicker: View {
    enum Purpose {
        case dictation, rewrite

        var emptyLabel: String {
            self == .dictation ? "No models loaded yet." : "No models loaded yet."
        }
    }

    @EnvironmentObject var catalog: ModelCatalog
    var purpose: Purpose = .dictation
    @Binding var selection: String
    @Binding var selectionName: String
    /// Offers a "same as the transcription model" row, for the second pass.
    var allowsInherit = false
    var height: CGFloat = 300

    @State private var query = ""

    private var source: [ORModel] {
        purpose == .dictation ? catalog.audioModels : catalog.textModels
    }

    private var results: [ORModel] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        let matching = needle.isEmpty ? source : source.filter {
            $0.id.lowercased().contains(needle) || $0.name.lowercased().contains(needle)
        }
        // A recommendation, never a default — nothing is ever selected for
        // the user, the likely choices are only moved into view.
        return matching.sorted { a, b in
            let left = badge(a) != nil, right = badge(b) != nil
            if left != right { return left }
            return purpose == .dictation
                ? a.costPerMinute < b.costPerMinute
                : a.costPerRewrite < b.costPerRewrite
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            searchField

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
                    if allowsInherit, query.isEmpty {
                        inheritRow
                        Divider()
                    }
                    ForEach(results) { model in
                        row(model)
                        Divider()
                    }
                    if results.isEmpty, !catalog.isLoading {
                        Text(source.isEmpty ? purpose.emptyLabel : "Nothing matches “\(query)”.")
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

            Text(footnote)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var searchField: some View {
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
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
    }

    private var footnote: String {
        switch purpose {
        case .dictation:
            return "\(source.count) models can take audio. The price is an estimate for one minute "
                 + "of speech; the History page records what each transcript actually cost."
        case .rewrite:
            return "\(source.count) models can edit text. The price is an estimate for one "
                 + "rewrite of a normal transcript."
        }
    }

    private func badge(_ model: ORModel) -> String? {
        switch purpose {
        case .dictation: return model.isCommonChoice ? "popular for dictation" : nil
        case .rewrite:   return model.isCommonRewriteChoice ? "small and quick" : nil
        }
    }

    private func price(_ model: ORModel) -> String {
        if model.isFree { return "free" }
        let value = purpose == .dictation ? model.costPerMinute : model.costPerRewrite
        guard value > 0 else { return "price unknown" }
        return purpose == .dictation ? "~\(value.asCost) / min" : "~\(value.asCost) each"
    }

    // ------------------------------------------------------------ rows

    private var inheritRow: some View {
        let selected = selection.isEmpty
        return Button {
            selection = ""
            selectionName = ""
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? accent : Color.secondary)
                    .font(.system(size: 13))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Same as the transcription model")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("One model for both steps. Simplest, and usually fine.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
            .background(selected ? accent.opacity(0.09) : Color.clear)
        }
        .buttonStyle(.plain)
    }

    private func row(_ model: ORModel) -> some View {
        let selected = selection == model.id
        return Button {
            selection = model.id
            selectionName = model.name
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? accent : Color.secondary)
                    .font(.system(size: 13))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(model.name).font(.system(size: 12.5, weight: .medium))
                        if let badge = badge(model) { Pill(text: badge, color: accent) }
                    }
                    Text(model.id)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(price(model)).font(.system(size: 11, weight: .medium))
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

import Foundation

// Where every word sits on the live card.
//
// The app places words itself instead of leaving it to a text view, for two
// reasons: a word can then glide to its new place, and a dictation of ten
// minutes costs no more than one of ten seconds, because only the lines that
// can be seen become views.

struct CardLayout: Equatable {
    struct Item: Equatable, Identifiable {
        let id: Int
        let text: String
        let x: Double
        let y: Double
        let width: Double
        /// Counted from the end: 0 is the newest word.
        let age: Int
    }

    struct Metrics: Equatable {
        var width: Double
        var lineHeight: Double
        var space: Double
        /// Extra room for an empty line.
        var paragraph: Double
    }

    private(set) var items: [Item] = []
    private(set) var height: Double = 0

    static let empty = CardLayout()

    static func make(_ words: [Word], _ metrics: Metrics, measure: (String) -> Double) -> CardLayout {
        var layout = CardLayout()
        guard !words.isEmpty else { return layout }
        layout.items.reserveCapacity(words.count)
        var x = 0.0
        var y = 0.0
        for (index, word) in words.enumerated() {
            let width = min(measure(word.text), metrics.width)
            if index > 0 {
                if word.breaks > 0 {
                    x = 0
                    y += metrics.lineHeight + (word.breaks > 1 ? metrics.paragraph : 0)
                } else {
                    if word.isGlued { x -= metrics.space }
                    if x + width > metrics.width {
                        x = 0
                        y += metrics.lineHeight
                    }
                }
            }
            layout.items.append(Item(id: word.id, text: word.text, x: x, y: y, width: width,
                                     age: words.count - 1 - index))
            x += width + metrics.space
        }
        layout.height = y + metrics.lineHeight
        return layout
    }

    /// How far the text is moved up so that its end is visible.
    func scroll(visible: Double) -> Double { max(0, height - visible) }

    /// The words worth drawing. One line more than fits, so a line that
    /// leaves at the top does so smoothly.
    func shown(visible: Double, lineHeight: Double) -> [Item] {
        let top = scroll(visible: visible) - lineHeight * 1.6
        guard top > 0 else { return items }
        // The items are sorted by y, so the first visible one can be found
        // without looking at all of them.
        var low = 0
        var high = items.count
        while low < high {
            let middle = (low + high) / 2
            if items[middle].y < top { low = middle + 1 } else { high = middle }
        }
        return Array(items[low...])
    }
}

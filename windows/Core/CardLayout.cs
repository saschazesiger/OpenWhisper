using System;
using System.Collections.Generic;

namespace OpenWhisper;

// Where every word sits on the live card.
//
// The app places words itself instead of leaving it to a text view, for two
// reasons: a word can then glide to its new place, and a dictation of ten
// minutes costs no more than one of ten seconds, because only the lines that
// can be seen are drawn.

internal sealed class CardLayout
{
    /// Age is counted from the end: 0 is the newest word.
    public readonly record struct Item(int Id, string Text, double X, double Y, double Width, int Age);

    /// Paragraph is the extra room for an empty line.
    public readonly record struct Metrics(double Width, double LineHeight, double Space, double Paragraph);

    public static readonly CardLayout Empty = new(new List<Item>(), 0);

    private readonly List<Item> items;

    private CardLayout(List<Item> items, double height)
    {
        this.items = items;
        Height = height;
    }

    public IReadOnlyList<Item> Items => items;
    public double Height { get; }

    public static CardLayout Make(IReadOnlyList<Word> words, Metrics metrics, Func<string, double> measure)
    {
        if (words.Count == 0) return Empty;
        var items = new List<Item>(words.Count);
        var x = 0.0;
        var y = 0.0;
        for (var index = 0; index < words.Count; index++)
        {
            var word = words[index];
            var width = Math.Min(measure(word.Text), metrics.Width);
            if (index > 0)
            {
                if (word.Breaks > 0)
                {
                    x = 0;
                    y += metrics.LineHeight + (word.Breaks > 1 ? metrics.Paragraph : 0);
                }
                else
                {
                    if (word.IsGlued) x -= metrics.Space;
                    if (x + width > metrics.Width)
                    {
                        x = 0;
                        y += metrics.LineHeight;
                    }
                }
            }
            items.Add(new Item(word.Id, word.Text, x, y, width, words.Count - 1 - index));
            x += width + metrics.Space;
        }
        return new CardLayout(items, y + metrics.LineHeight);
    }

    /// How far the text is moved up so that its end is visible.
    public double Scroll(double visible) => Math.Max(0, Height - visible);

    /// The words worth drawing. One line more than fits, so a line that
    /// leaves at the top does so smoothly.
    public IReadOnlyList<Item> Shown(double visible, double lineHeight)
    {
        var top = Scroll(visible) - lineHeight * 1.6;
        if (!(top > 0)) return items;
        // The items are sorted by y, so the first visible one can be found
        // without looking at all of them.
        var low = 0;
        var high = items.Count;
        while (low < high)
        {
            var middle = (low + high) / 2;
            if (items[middle].Y < top) low = middle + 1; else high = middle;
        }
        return items.GetRange(low, items.Count - low);
    }
}

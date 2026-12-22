using System;
using System.Collections.Generic;
using System.Linq;

namespace OpenWhisper;

/// The words on the card. An object of its own, so that a new word redraws
/// the card and nothing else.
internal sealed class LiveText
{
    public event Action? Changed;

    public IReadOnlyList<Word> Words { get; private set; } = Array.Empty<Word>();
    public bool IsFinal { get; private set; }

    private readonly WordTracker tracker = new();

    internal void Reset()
    {
        tracker.Reset();
        if (Words.Count == 0 && !IsFinal) return;
        Words = Array.Empty<Word>();
        IsFinal = false;
        Changed?.Invoke();
    }

    internal void Show(string text)
    {
        if (IsFinal) return;
        tracker.Update(text);
        if (tracker.Words.SequenceEqual(Words)) return;
        Words = tracker.Words.ToArray();
        Changed?.Invoke();
    }

    internal void Finish(string text)
    {
        tracker.Update(text);
        Words = tracker.Words.ToArray();
        IsFinal = true;
        Changed?.Invoke();
    }
}

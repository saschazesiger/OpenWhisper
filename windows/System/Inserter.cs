using System;
using System.Threading.Tasks;

namespace OpenWhisper;

internal enum InsertResult
{
    Inserted,
    /// The text waits on the clipboard.
    Copied,
    /// The same, because the app in front runs as administrator.
    Elevated,
    /// Not even that: another app kept the clipboard for itself.
    Failed,
}

/// Puts the text where the cursor is.
///
/// Through the clipboard and Ctrl+V, because that is the only way that works
/// in every app: native ones, browsers, Electron, terminals. The clipboard is
/// borrowed, not taken. What was on it comes back. UI thread only.
internal static class Inserter
{
    /// What the clipboard held before it was borrowed, until it goes back.
    private static (Board.Content Content, uint Number)? borrowed;
    private static double lastPress = double.NegativeInfinity;

    /// False: another app does not let go of the clipboard, and what was on it
    /// is still there.
    public static async Task<bool> Copy(string text)
    {
        borrowed = null;
        if (await Board.Write(text, isPassing: false)) return true;
        Log.Write("another app keeps the clipboard for itself");
        return false;
    }

    public static async Task<InsertResult> Insert(string text)
    {
        // The app in front may still be reading the text before this one.
        var pause = 0.3 - (Clock.Now - lastPress);
        if (pause > 0) await Task.Delay(TimeSpan.FromSeconds(pause));

        var front = FrontApp.Current();
        if (Demo.IsOn || SystemWindow.IsLocked || front.Window == IntPtr.Zero || front.IsElevated || FrontApp.IsTaskbar(front.Window))
        {
            if (!await Copy(text)) return InsertResult.Failed;
            return front.IsElevated ? InsertResult.Elevated : InsertResult.Copied;
        }
        var started = Clock.Now;
        var field = await TextField.Find(front);
        var looked = Clock.Now;
        if (field.NeedsSpace(text)) text = " " + text;

        // Without a text field in sight the text stays on the clipboard, in
        // case Ctrl+V lands nowhere.
        Board.Content? saved = null;
        if (field.IsKnown)
        {
            // Two dictations in quick succession: the clipboard still holds
            // the first one, and that is not what should come back.
            saved = borrowed is { } before && Board.IsUnchanged(before.Number) ? before.Content : await Board.Read();
        }
        borrowed = null;
        if (!await Board.Write(text, isPassing: saved is not null))
        {
            Log.Write("another app keeps the clipboard for itself");
            return InsertResult.Failed;
        }
        var ours = Board.Number;
        if (saved is not null) borrowed = (saved, ours);

        var ready = Clock.Now;
        await ModifiersReleased();
        var isPressed = KeyPresses.Paste();
        lastPress = Clock.Now;
        Log.Write($"inserted: field {(field.IsKnown ? "known" : "unknown")} {(looked - started) * 1_000:0} ms, "
            + $"clipboard {(ready - looked) * 1_000:0} ms, keys {(lastPress - ready) * 1_000:0} ms");
        if (!isPressed)
        {
            Log.Write("Windows did not take the keys");
            borrowed = null;
            return InsertResult.Copied;
        }

        // Long enough for the slowest app to have read it.
        if (saved is not null) Ui.After(0.9, () => { if (borrowed?.Number == ours) GiveBack(); });
        return InsertResult.Inserted;
    }

    /// Puts back what was on the clipboard. Also called before quitting.
    public static void GiveBack() => GiveBack(0);

    private static void GiveBack(int attempt)
    {
        if (borrowed is not { } back) return;
        // Whatever was copied since then is newer and stays.
        if (Board.IsUnchanged(back.Number) && !Board.TryWrite(back.Content, isPassing: true) && attempt < 10)
        {
            // Somebody is reading it right now.
            Ui.After(0.05, () => { if (borrowed?.Number == back.Number) GiveBack(attempt + 1); });
            return;
        }
        borrowed = null;
    }

    /// A V while Shift is still down would be another command in some apps.
    /// The key of the dictation was let go long ago, so this hardly ever
    /// waits, and never for long.
    private static async Task ModifiersReleased()
    {
        // Somebody already speaking the next sentence will not let go soon.
        if (HotkeyMonitor.Listener.IsHeld) return;
        var deadline = Clock.Now + 0.15;
        while (KeyPresses.IsDisturbed && Clock.Now < deadline) await Task.Delay(10);
    }
}

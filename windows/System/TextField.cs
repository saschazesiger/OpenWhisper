using System;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Automation;
using System.Windows.Automation.Text;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;

namespace OpenWhisper;

/// Where the cursor is. IsKnown: something there takes text. Before: the
/// character in front of the cursor.
internal readonly record struct TextField(bool IsKnown, char? Before = null)
{
    /// Dictating into the middle of a text should not glue two words together.
    public bool NeedsSpace(string text)
    {
        if (Before is not { } before || text.Length == 0) return false;
        if (!char.IsLetterOrDigit(text, 0) || IsSpaceless(text[0])) return false;
        // Editors in web pages fill empty lines with characters nobody sees.
        if (char.IsWhiteSpace(before) || char.IsControl(before) || before is '\u200B' or '\u2060' or '\uFEFF' or '\uFFFC') return false;
        return "([{«„“‘\"'/-–—@#".IndexOf(before) < 0;
    }

    /// Chinese, Japanese and Thai are written without spaces.
    private static bool IsSpaceless(char character) =>
        character is (>= '\u0E00' and <= '\u0EFF') or (>= '\u3040' and <= '\u30FF') or (>= '\u3400' and <= '\u9FFF') or (>= '\uF900' and <= '\uFAFF');

    // ------------------------------------------------------------ this app

    /// The cursor is in a text field of this app.
    public static bool IsHere => FrontApp.IsUs && Keyboard.FocusedElement is TextBoxBase { IsReadOnly: false, IsEnabled: true };

    private static TextField Here()
    {
        if (!IsHere) return default;
        return Keyboard.FocusedElement is TextBox { SelectionStart: > 0 } box
            ? new TextField(true, box.Text[box.SelectionStart - 1]) : new TextField(true);
    }

    // ------------------------------------------------------------ other apps

    private static Task<TextField>? question;

    /// Asks the front app in the background: a hanging app must not be able to
    /// hang this one.
    public static async Task<TextField> Find(FrontApp front)
    {
        if (front.IsOurs) return Here();
        // An app that has not answered the last question will not answer this
        // one either.
        if (question is null || question.IsCompleted)
        {
            question = Task.Run(Ask);
            if (await Task.WhenAny(question, Task.Delay(150)) == question)
            {
                var found = await question;
                if (found.IsKnown) return found;
            }
        }
        // Old programs, Word among them, tell Windows where their cursor
        // blinks. That is enough to know that there is one.
        return new TextField(HasCaret(front.Thread));
    }

    private static bool HasCaret(uint thread)
    {
        var info = new Win32.GUITHREADINFO { cbSize = (uint)Marshal.SizeOf<Win32.GUITHREADINFO>() };
        return Win32.GetGUIThreadInfo(thread, ref info) && info.hwndCaret != IntPtr.Zero;
    }

    /// The first question loads half of .NET. Better now than in the first
    /// dictation.
    public static void Prepare() => Task.Run(() =>
    {
        try { Touch(); }
        catch (Exception error) { Log.Write($"no UI Automation: {error.GetType().Name}"); }
    });

    // Methods of their own: if a part of .NET is missing, that is noticed on
    // the way in, and there it can be caught.
    [MethodImpl(MethodImplOptions.NoInlining)]
    private static void Touch() => _ = AutomationElement.RootElement.Current.ControlType;

    private static TextField Ask()
    {
        // The window may be gone, or its app answers with whatever it likes.
        try { return Look(); } catch (Exception) { return default; }
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    private static TextField Look()
    {
        var element = AutomationElement.FocusedElement;
        if (element is null) return default;
        var text = element.TryGetCurrentPattern(TextPattern.Pattern, out var pattern) ? (TextPattern)pattern : null;
        if (!TakesText(element, text)) return default;
        return new TextField(true, text is null ? null : CharacterBefore(text));
    }

    /// A button or a list can have the focus as well. Text that lands there is
    /// lost, so then it stays on the clipboard.
    private static bool TakesText(AutomationElement element, TextPattern? text)
    {
        var kind = element.Current.ControlType;
        var isField = kind == ControlType.Edit || kind == ControlType.ComboBox;
        if (!isField && text is null) return false;
        if (!element.Current.IsEnabled) return false;
        if (element.TryGetCurrentPattern(ValuePattern.Pattern, out var value)) return !((ValuePattern)value).Current.IsReadOnly;
        if (isField) return true;
        // A web page or a document. Reading and writing look the same from
        // here, except for this.
        return text!.DocumentRange.GetAttributeValue(TextPattern.IsReadOnlyAttribute) is false;
    }

    private static char? CharacterBefore(TextPattern text)
    {
        try
        {
            var selection = text.GetSelection();
            if (selection.Length == 0) return null;
            var range = selection[0].Clone();
            range.MoveEndpointByRange(TextPatternRangeEndpoint.End, range, TextPatternRangeEndpoint.Start);
            if (range.MoveEndpointByUnit(TextPatternRangeEndpoint.Start, TextUnit.Character, -1) == 0) return null;
            var before = range.GetText(4);
            return before.Length == 0 ? null : before[before.Length - 1];
        }
        catch (Exception error) when (error is InvalidOperationException or ArgumentException or COMException or ElementNotAvailableException)
        {
            return null;
        }
    }
}

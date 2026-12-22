using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;

namespace OpenWhisper;

/// The clipboard, without the one of .NET in between: that one gives up as
/// soon as another program looks at it in the same moment, and it cannot put
/// back everything it takes out. UI thread only.
internal static class Board
{
    /// One content in all its forms, in the order of the program it came from.
    internal sealed class Content
    {
        public readonly List<(uint Format, byte[] Data)> Forms = new();
    }

    /// More than this is not copied back and forth in passing.
    private const long largest = 250_000_000;
    /// Nor is anything that takes longer than this, in seconds. A large table
    /// is drawn up anew for every form it is asked for, and we wait for it.
    private const double longest = 0.5;

    // Requests to whoever watches the clipboard. The first one goes to
    // clipboard managers, the other two to the history of Windows (Win+V) and
    // to its other computers.
    private static readonly uint leaveOut = Win32.RegisterClipboardFormatW("ExcludeClipboardContentFromMonitorProcessing");
    private static readonly uint inHistory = Win32.RegisterClipboardFormatW("CanIncludeInClipboardHistory");
    private static readonly uint inCloud = Win32.RegisterClipboardFormatW("CanUploadToCloudClipboard");

    /// Of no use to anybody once the program behind them is no longer the
    /// owner: half of a conversation between two programs, or files that are
    /// only made when somebody asks.
    private static readonly HashSet<string> promises = new(StringComparer.OrdinalIgnoreCase)
    {
        "DataObject", "Ole Private Data", "OwnerLink", "ObjectLink", "Link Source", "Link Source Descriptor",
        "Embed Source", "Embedded Object", "Object Descriptor", "Native", "FileContents", "FileGroupDescriptor", "FileGroupDescriptorW",
    };

    public static uint Number => Win32.GetClipboardSequenceNumber();

    /// Nobody has copied anything since. The number also moves when a program
    /// only asks for another form of the same text, the owner does not.
    public static bool IsUnchanged(uint number) =>
        Number == number || Win32.GetClipboardOwner() == SystemWindow.Handle;

    // ------------------------------------------------------------ writing

    /// `isPassing`: only there for a moment, so nobody should remember it.
    public static Task<bool> Write(string text, bool isPassing)
    {
        // Old programs show a lone line feed as nothing at all.
        var lines = text.Replace("\r\n", "\n").Replace("\n", "\r\n");
        var content = new Content();
        content.Forms.Add((Win32.CF_UNICODETEXT, Encoding.Unicode.GetBytes(lines + "\0")));
        return Write(content, isPassing);
    }

    public static async Task<bool> Write(Content content, bool isPassing)
    {
        // Another program is looking. It hardly ever takes longer than this.
        for (var attempt = 0; attempt < 25; attempt++)
        {
            if (TryWrite(content, isPassing)) return true;
            await Task.Delay(20);
        }
        return false;
    }

    /// At once or not at all.
    public static bool TryWrite(Content content, bool isPassing)
    {
        if (!Win32.OpenClipboard(SystemWindow.Handle)) return false;
        try
        {
            if (!Win32.EmptyClipboard()) return false;
            foreach (var (format, data) in content.Forms) Put(format, data);
            if (isPassing)
            {
                var no = BitConverter.GetBytes(0);
                foreach (var mark in new[] { leaveOut, inHistory, inCloud })
                    if (mark != 0 && content.Forms.All(form => form.Format != mark)) Put(mark, no);
            }
            return true;
        }
        finally { Win32.CloseClipboard(); }
    }

    private static void Put(uint format, byte[] data)
    {
        var memory = Win32.GlobalAlloc(Win32.GMEM_MOVEABLE, new UIntPtr((uint)Math.Max(1, data.Length)));
        if (memory == IntPtr.Zero) return;
        var pointer = Win32.GlobalLock(memory);
        if (pointer == IntPtr.Zero) { Win32.GlobalFree(memory); return; }
        Marshal.Copy(data, 0, pointer, data.Length);
        Win32.GlobalUnlock(memory);
        // From here on it belongs to Windows, unless that did not work.
        if (Win32.SetClipboardData(format, memory) == IntPtr.Zero) Win32.GlobalFree(memory);
    }

    // ------------------------------------------------------------ reading

    /// Null when it cannot be read, is too large or takes too long.
    public static async Task<Content?> Read()
    {
        // Its owner makes most forms only when asked. One that hangs would
        // hang us as well.
        var owner = Win32.GetClipboardOwner();
        if (owner != IntPtr.Zero && Win32.IsHungAppWindow(owner)) return null;
        for (var attempt = 0; attempt < 10; attempt++)
        {
            if (Win32.OpenClipboard(SystemWindow.Handle))
            {
                try { return ReadOpen(); } finally { Win32.CloseClipboard(); }
            }
            await Task.Delay(20);
        }
        return null;
    }

    private static Content? ReadOpen()
    {
        var formats = new List<uint>();
        for (var format = Win32.EnumClipboardFormats(0); format != 0; format = Win32.EnumClipboardFormats(format)) formats.Add(format);

        var content = new Content();
        long size = 0;
        var started = Clock.Now;
        foreach (var format in formats)
        {
            if (!IsMemory(format) || IsDerived(format, formats)) continue;
            if (format >= 0xC000 && promises.Contains(NameOf(format))) continue;
            if (Clock.Now - started > longest) return null;
            var memory = Win32.GetClipboardData(format);
            if (memory == IntPtr.Zero) continue;
            var length = (long)Win32.GlobalSize(memory).ToUInt64();
            size += length;
            if (size > largest) return null;
            // Some marks are empty. "Do not store this password."
            var data = new byte[length];
            if (length > 0)
            {
                var pointer = Win32.GlobalLock(memory);
                if (pointer == IntPtr.Zero) continue;
                Marshal.Copy(pointer, data, 0, data.Length);
                Win32.GlobalUnlock(memory);
            }
            content.Forms.Add((format, data));
        }
        return content;
    }

    /// Windows makes these from one another by itself, in the same second.
    private static bool IsDerived(uint format, List<uint> all) => format switch
    {
        Win32.CF_TEXT or Win32.CF_OEMTEXT => all.Contains(Win32.CF_UNICODETEXT),
        // Whichever the program put there first is the real one.
        Win32.CF_DIB => all.IndexOf(Win32.CF_DIBV5) is >= 0 and var other && other < all.IndexOf(format),
        Win32.CF_DIBV5 => all.IndexOf(Win32.CF_DIB) is >= 0 and var other && other < all.IndexOf(format),
        _ => false,
    };

    /// The rest are handles to drawings, which cannot be copied like memory.
    /// Windows offers every bitmap as memory, too.
    private static bool IsMemory(uint format) => format switch
    {
        Win32.CF_BITMAP or Win32.CF_METAFILEPICT or Win32.CF_PALETTE or Win32.CF_ENHMETAFILE => false,
        // CF_OWNERDISPLAY to CF_DSPENHMETAFILE, private formats, drawing objects
        (>= 0x80 and <= 0x8F) or (>= 0x200 and <= 0x3FF) => false,
        _ => true,
    };

    private static string NameOf(uint format)
    {
        var name = new StringBuilder(256);
        return Win32.GetClipboardFormatNameW(format, name, name.Capacity) > 0 ? name.ToString() : "";
    }
}

using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace OpenWhisper;

/// Keys this app presses itself.
internal static class KeyPresses
{
    /// Marks them, so they are not taken for a shortcut of the user.
    public static readonly IntPtr OwnMark = new(0x4F574B59);

    /// A key that does not exist. Alt pressed and released alone opens the
    /// menu of the app in front, and the Windows key the start menu. With
    /// this one in between, neither happens.
    private const int nothing = 0xE8;

    private const int control = 0xA2, v = 0x56, leftWin = 0x5B, rightWin = 0x5C;
    /// Would turn Ctrl+V into another command.
    private static readonly int[] disturbing = { 0xA0, 0xA1, 0xA4, 0xA5, leftWin, rightWin };

    public static void Mask() => Send(new List<Win32.INPUT> { Key(nothing, true), Key(nothing, false) });

    public static bool IsDisturbed => Array.Exists(disturbing, Win32.IsDown);

    /// Ctrl+V. Whatever is still held down is let go for this moment and
    /// pressed again, because the finger is still on it. Returns false when
    /// Windows did not take the keys.
    public static bool Paste()
    {
        var held = Array.FindAll(disturbing, Win32.IsDown);
        var keys = new List<Win32.INPUT>();
        if (held.Length > 0)
        {
            keys.Add(Key(nothing, true));
            keys.Add(Key(nothing, false));
        }
        foreach (var key in held) keys.Add(Key(key, false));
        keys.Add(Key(control, true));
        keys.Add(Key(v, true));
        keys.Add(Key(v, false));
        keys.Add(Key(control, false));
        foreach (var key in held) keys.Add(Key(key, true));
        if (held.Length > 0)
        {
            keys.Add(Key(nothing, true));
            keys.Add(Key(nothing, false));
        }
        return Send(keys);
    }

    private static Win32.INPUT Key(int code, bool down)
    {
        var flags = down ? 0 : Win32.KEYEVENTF_KEYUP;
        if (code is 0xA3 or 0xA5 or leftWin or rightWin) flags |= Win32.KEYEVENTF_EXTENDEDKEY;
        var input = new Win32.INPUT { type = Win32.INPUT_KEYBOARD };
        input.u.ki = new Win32.KEYBDINPUT
        {
            wVk = (ushort)code,
            // Some remote desktops and games only look at this one.
            wScan = (ushort)Win32.MapVirtualKeyW((uint)code, Win32.MAPVK_VK_TO_VSC),
            dwFlags = flags,
            dwExtraInfo = OwnMark,
        };
        return input;
    }

    private static bool Send(List<Win32.INPUT> keys) =>
        Win32.SendInput((uint)keys.Count, keys.ToArray(), Marshal.SizeOf<Win32.INPUT>()) == keys.Count;
}

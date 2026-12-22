using System;
using System.Collections.Generic;
using System.Linq;
using static OpenWhisper.Strings;

namespace OpenWhisper;

// Which key starts a dictation. Listening for it is in KeyListener.cs.

/// The modifiers that can be held on their own. Left and right are separate
/// entries because holding the right Ctrl while typing with the left hand is
/// what makes push-to-talk comfortable.
internal enum ModifierKey { RightControl, LeftControl, RightAlt, LeftAlt, RightShift, LeftShift }

[Flags]
internal enum Mods { None = 0, Ctrl = 1, Alt = 2, Shift = 4, Win = 8 }

internal static class HoldKeys
{
    public static readonly IReadOnlyList<ModifierKey> All = new[]
    {
        ModifierKey.RightControl, ModifierKey.LeftControl, ModifierKey.RightAlt,
        ModifierKey.LeftAlt, ModifierKey.RightShift, ModifierKey.LeftShift,
    };

    /// The virtual key code of exactly this physical key.
    public static int Code(this ModifierKey key) => key switch
    {
        ModifierKey.LeftShift => 0xA0,
        ModifierKey.RightShift => 0xA1,
        ModifierKey.LeftControl => 0xA2,
        ModifierKey.RightControl => 0xA3,
        ModifierKey.LeftAlt => 0xA4,
        _ => 0xA5,
    };

    public static ModifierKey? Find(int code) => All.Where(key => key.Code() == code).Select(key => (ModifierKey?)key).FirstOrDefault();

    /// As it is printed on the keys, with the side.
    public static string Label(this ModifierKey key) => key switch
    {
        ModifierKey.RightControl => Tr("Right Ctrl", "Strg rechts"),
        ModifierKey.LeftControl => Tr("Left Ctrl", "Strg links"),
        ModifierKey.RightAlt => Tr("Right Alt", "Alt rechts"),
        ModifierKey.LeftAlt => Tr("Left Alt", "Alt links"),
        ModifierKey.RightShift => Tr("Right Shift", "Umschalt rechts"),
        _ => Tr("Left Shift", "Umschalt links"),
    };

    /// Keys people use for shortcuts all day long. Pressing one shows
    /// nothing until it is clear that no shortcut follows.
    public static bool IsBusyKey(this ModifierKey key) => key is not (ModifierKey.RightControl or ModifierKey.RightAlt);
}

/// Either a modifier on its own, or a key with or without modifiers.
internal sealed record Hotkey
{
    public ModifierKey? Modifier { get; init; }
    /// A virtual key code.
    public int? KeyCode { get; init; }
    public Mods Mods { get; init; }

    public static readonly Hotkey Default = Of(ModifierKey.RightControl);

    public static Hotkey Of(ModifierKey modifier) => new() { Modifier = modifier };
    public static Hotkey Of(int code, Mods mods) => new() { KeyCode = code, Mods = mods };

    public bool IsUsable => Modifier is not null || (KeyCode is { } code && (Mods.HasFlag(Mods.Ctrl)
        || Mods.HasFlag(Mods.Alt) || Mods.HasFlag(Mods.Win) || KeyNames.CanStandAlone(code)));

    public string Label
    {
        get
        {
            if (Modifier is { } modifier) return modifier.Label();
            if (KeyCode is not { } code) return "?";
            var parts = new List<string>();
            if (Mods.HasFlag(Mods.Ctrl)) parts.Add(Tr("Ctrl", "Strg"));
            if (Mods.HasFlag(Mods.Alt)) parts.Add("Alt");
            if (Mods.HasFlag(Mods.Shift)) parts.Add(Tr("Shift", "Umschalt"));
            if (Mods.HasFlag(Mods.Win)) parts.Add("Win");
            parts.Add(KeyNames.Name(code));
            return string.Join(" + ", parts);
        }
    }

    // ------------------------------------------------------------ stored

    public Dictionary<string, object?> ToJson()
    {
        if (Modifier is { } modifier) return new() { ["kind"] = "modifier", ["modifier"] = modifier.ToString() };
        return new() { ["kind"] = "key", ["keyCode"] = (double)(KeyCode ?? 0), ["mods"] = (double)(int)Mods };
    }

    public static Hotkey? FromJson(object? stored)
    {
        if (stored is not Dictionary<string, object?> map) return null;
        if (map.TryGetValue("modifier", out var name) && name is string word
            && Enum.TryParse<ModifierKey>(word, true, out var modifier) && Enum.IsDefined(typeof(ModifierKey), modifier))
            return Of(modifier);
        if (map.TryGetValue("keyCode", out var number) && number is double code && code is > 0 and < 256)
        {
            var mods = map.TryGetValue("mods", out var flags) && flags is double value ? (Mods)(int)value : Mods.None;
            var key = Of((int)code, mods & (Mods.Ctrl | Mods.Alt | Mods.Shift | Mods.Win));
            return key.IsUsable ? key : null;
        }
        return null;
    }
}

/// Names for the other keys, by virtual key code.
internal static class KeyNames
{
    public const int Escape = 0x1B;
    public const int Pause = 0x13;
    private const int capsLock = 0x14, insert = 0x2D, menu = 0x5D, scrollLock = 0x91, f1 = 0x70, f24 = 0x87;

    /// Keys nobody misses when they mean something else. A bare letter would
    /// be gone from the keyboard.
    public static bool CanStandAlone(int code) =>
        code is capsLock or Pause or scrollLock or insert or menu or (>= f1 and <= f24);

    public static string Name(int code)
    {
        if (code is >= f1 and <= f24) return "F" + (code - f1 + 1);
        if (code is >= 0x60 and <= 0x69) return "Num " + (code - 0x60);
        switch (code)
        {
            case 0x08: return Tr("Backspace", "Rücktaste");
            case 0x09: return "Tab";
            case 0x0D: return Tr("Enter", "Eingabe");
            case Pause: return "Pause";
            case capsLock: return Tr("Caps Lock", "Feststelltaste");
            case Escape: return "Esc";
            case 0x20: return Tr("Space", "Leertaste");
            case 0x21: return Tr("Page Up", "Bild auf");
            case 0x22: return Tr("Page Down", "Bild ab");
            case 0x23: return Tr("End", "Ende");
            case 0x24: return Tr("Home", "Pos1");
            case 0x25: return "\u2190";
            case 0x26: return "\u2191";
            case 0x27: return "\u2192";
            case 0x28: return "\u2193";
            case 0x2C: return Tr("Print Screen", "Druck");
            case insert: return Tr("Insert", "Einfg");
            case 0x2E: return Tr("Delete", "Entf");
            case menu: return Tr("Menu key", "Menütaste");
            case 0x6A: return "Num *";
            case 0x6B: return "Num +";
            case 0x6D: return "Num -";
            case 0x6E: return "Num ,";
            case 0x6F: return "Num /";
            case 0x90: return "Num Lock";
            case scrollLock: return Tr("Scroll Lock", "Rollen");
        }
        // Letters depend on the keyboard layout: on a German keyboard the key
        // between T and U is a Z. The high bit marks a dead key.
        var character = (char)(Win32.MapVirtualKeyW((uint)code, Win32.MAPVK_VK_TO_CHAR) & 0xFFFF);
        return char.IsControl(character) || char.IsWhiteSpace(character)
            ? Tr("Key ", "Taste ") + code
            : char.ToUpperInvariant(character).ToString();
    }
}

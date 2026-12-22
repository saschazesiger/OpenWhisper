using System;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using Microsoft.Win32;
using static OpenWhisper.Strings;

namespace OpenWhisper;

/// The names of the colours. A control never holds a colour, only its name,
/// so switching between light and dark changes everything that is open.
internal static class Tone
{
    public const string Page = "Tone.Page";
    /// A group of settings, a text field, a menu.
    public const string Surface = "Tone.Surface";
    public const string Line = "Tone.Line";
    /// The edge of something that can be typed into or clicked.
    public const string Edge = "Tone.Edge";
    public const string Text = "Tone.Text";
    public const string Muted = "Tone.Muted";
    public const string Ink = "Tone.Ink";
    public const string OnInk = "Tone.OnInk";
    public const string Hover = "Tone.Hover";
    public const string Pressed = "Tone.Pressed";
    /// It worked.
    public const string Good = "Tone.Good";
    /// It did not.
    public const string Bad = "Tone.Bad";

    // The bar and the card look the same in light and dark mode: they lie on
    // top of other apps, not in one of our windows.
    public const string Float = "Tone.Float";
    public const string FloatLine = "Tone.FloatLine";
    public const string FloatText = "Tone.FloatText";
    public const string FloatMuted = "Tone.FloatMuted";
    public const string FloatFill = "Tone.FloatFill";
    public const string FloatHover = "Tone.FloatHover";
    public const string FloatGood = "Tone.FloatGood";
    public const string FloatOnInk = "Tone.FloatOnInk";
}

internal static class Theme
{
    /// Raised after the colours have changed.
    public static event Action? Changed;

    public static bool IsDark { get; private set; }

    /// Text and titles. The variable Segoe came with Windows 11.
    public static FontFamily TextFont { get; private set; } = new("Segoe UI");
    public static FontFamily TitleFont { get; private set; } = new("Segoe UI");

    /// No movement: switched off in Windows under Accessibility.
    public static bool IsCalm => !SystemParameters.ClientAreaAnimation;

    /// The screenshots choose for themselves.
    public static bool? Forced { get; set; }

    private static Application? application;

    public static void Install(Application app)
    {
        application = app;
        TextFont = Usable("Segoe UI Variable Text");
        TitleFont = Usable("Segoe UI Variable Display");
        Paint();
        Controls.Install(app.Resources);
        SystemEvents.UserPreferenceChanged += (_, change) =>
        {
            if (change.Category is UserPreferenceCategory.General or UserPreferenceCategory.Color
                or UserPreferenceCategory.Accessibility or UserPreferenceCategory.VisualStyle)
                Ui.Post(Refresh);
        };
    }

    /// Reads the wish of Windows again.
    public static void Refresh()
    {
        Paint();
        Changed?.Invoke();
    }

    /// The taskbar has a setting of its own.
    public static bool IsTaskbarDark => !IsLight("SystemUsesLightTheme", false);

    private static bool IsLight(string name, bool otherwise)
    {
        try
        {
            var value = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", name, null);
            return value is int number ? number != 0 : otherwise;
        }
        catch (Exception error) when (error is System.Security.SecurityException or System.IO.IOException or UnauthorizedAccessException)
        {
            return otherwise;
        }
    }

    // ------------------------------------------------------------ colours

    private static void Paint()
    {
        if (application is null) return;
        IsDark = Forced ?? !IsLight("AppsUseLightTheme", true);
        var to = application.Resources;
        if (SystemParameters.HighContrast) PaintHighContrast(to);
        else if (IsDark) PaintDark(to);
        else PaintLight(to);
    }

    private static void PaintLight(ResourceDictionary to)
    {
        Set(to, Tone.Page, 0xFFFAFAFA);
        Set(to, Tone.Surface, 0xFFFFFFFF);
        Set(to, Tone.Line, 0xFFE8E8EA);
        Set(to, Tone.Edge, 0xFFD4D4D8);
        Set(to, Tone.Text, 0xFF18181B);
        Set(to, Tone.Muted, 0xFF66666E);
        Set(to, Tone.Ink, 0xFF18181B);
        Set(to, Tone.OnInk, 0xFFFFFFFF);
        Set(to, Tone.Hover, 0x0D000000);
        Set(to, Tone.Pressed, 0x17000000);
        Set(to, Tone.Good, 0xFF0F7B0F);
        Set(to, Tone.Bad, 0xFFC42B1C);
        PaintFloat(to);
    }

    private static void PaintDark(ResourceDictionary to)
    {
        Set(to, Tone.Page, 0xFF1C1C1C);
        Set(to, Tone.Surface, 0xFF262626);
        Set(to, Tone.Line, 0xFF343434);
        Set(to, Tone.Edge, 0xFF484848);
        Set(to, Tone.Text, 0xFFFAFAFA);
        Set(to, Tone.Muted, 0xFFA6A6AC);
        Set(to, Tone.Ink, 0xFFFAFAFA);
        Set(to, Tone.OnInk, 0xFF000000);
        Set(to, Tone.Hover, 0x12FFFFFF);
        Set(to, Tone.Pressed, 0x1FFFFFFF);
        Set(to, Tone.Good, 0xFF6CCB5F);
        Set(to, Tone.Bad, 0xFFFF99A4);
        PaintFloat(to);
    }

    private static void PaintFloat(ResourceDictionary to)
    {
        Set(to, Tone.Float, 0xF71C1C1E);
        Set(to, Tone.FloatLine, 0x1AFFFFFF);
        Set(to, Tone.FloatText, 0xFFFFFFFF);
        Set(to, Tone.FloatMuted, 0xA3FFFFFF);
        Set(to, Tone.FloatFill, 0x1FFFFFFF);
        Set(to, Tone.FloatHover, 0x38FFFFFF);
        Set(to, Tone.FloatGood, 0xFF6CCB5F);
        Set(to, Tone.FloatOnInk, 0xFF18181B);
    }

    private static void PaintHighContrast(ResourceDictionary to)
    {
        void Use(string name, Color color) => Set(to, name, color);
        Use(Tone.Page, SystemColors.WindowColor);
        Use(Tone.Surface, SystemColors.WindowColor);
        Use(Tone.Line, SystemColors.WindowTextColor);
        Use(Tone.Edge, SystemColors.WindowTextColor);
        Use(Tone.Text, SystemColors.WindowTextColor);
        Use(Tone.Muted, SystemColors.WindowTextColor);
        Use(Tone.Ink, SystemColors.HighlightColor);
        Use(Tone.OnInk, SystemColors.HighlightTextColor);
        // Half of the highlight: text on it stays readable either way.
        var tint = SystemColors.HighlightColor;
        tint.A = 0x50;
        Use(Tone.Hover, tint);
        Use(Tone.Pressed, tint);
        Use(Tone.Good, SystemColors.WindowTextColor);
        Use(Tone.Bad, SystemColors.WindowTextColor);
        Use(Tone.Float, SystemColors.WindowColor);
        Use(Tone.FloatLine, SystemColors.WindowTextColor);
        Use(Tone.FloatText, SystemColors.WindowTextColor);
        Use(Tone.FloatMuted, SystemColors.WindowTextColor);
        Use(Tone.FloatFill, SystemColors.WindowColor);
        Use(Tone.FloatHover, tint);
        Use(Tone.FloatGood, SystemColors.WindowTextColor);
        Use(Tone.FloatOnInk, SystemColors.WindowColor);
    }

    private static void Set(ResourceDictionary to, string name, uint argb) =>
        Set(to, name, Color.FromArgb((byte)(argb >> 24), (byte)(argb >> 16), (byte)(argb >> 8), (byte)argb));

    private static void Set(ResourceDictionary to, string name, Color color)
    {
        var brush = new SolidColorBrush(color);
        brush.Freeze();
        to[name] = brush;
    }

    public static Brush Brush(string name) => application?.Resources[name] as Brush ?? Brushes.Gray;

    // ------------------------------------------------------------ type

    /// WPF is older than variable fonts. Where it cannot tell their weights
    /// apart, a semibold title would come out thin, so then it is the classic
    /// Segoe UI, which every Windows has.
    private static FontFamily Usable(string name)
    {
        var classic = new FontFamily("Segoe UI");
        var family = new FontFamily(name);
        if (Width(family, FontWeights.Normal) is not { } regular || Width(family, FontWeights.SemiBold) is not { } strong
            || Math.Abs(regular - strong) < 0.001) return classic;
        return new FontFamily(name + ", Segoe UI");
    }

    private static double? Width(FontFamily family, FontWeight weight)
    {
        var face = new Typeface(family, FontStyles.Normal, weight, FontStretches.Normal);
        if (!face.TryGetGlyphTypeface(out var glyphs) || glyphs.Weight != weight || glyphs.StyleSimulations != StyleSimulations.None) return null;
        return glyphs.CharacterToGlyphMap.TryGetValue('m', out var index) ? glyphs.AdvanceWidths[index] : null;
    }

    // ------------------------------------------------------------ windows

    /// The look every window of ours shares, title bar included.
    public static void Dress(Window window)
    {
        window.FontFamily = TextFont;
        window.FontSize = 14;
        window.UseLayoutRounding = true;
        window.SnapsToDevicePixels = true;
        window.SetResourceReference(System.Windows.Controls.Control.BackgroundProperty, Tone.Page);
        window.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, Tone.Text);
        // Screen readers pronounce the text in this language.
        window.Language = System.Windows.Markup.XmlLanguage.GetLanguage(Tr("en-US", "de-CH"));
        void Sharpen(double scale) => TextOptions.SetTextFormattingMode(window,
            Forced is null && scale < 1.24 ? TextFormattingMode.Display : TextFormattingMode.Ideal);
        void Colour() => PaintTitleBar(window);
        window.SourceInitialized += (_, _) =>
        {
            Sharpen(VisualTreeHelper.GetDpi(window).DpiScaleX);
            Colour();
        };
        window.DpiChanged += (_, change) => Sharpen(change.NewDpi.DpiScaleX);
        Changed += Colour;
        window.Closed += (_, _) => Changed -= Colour;
    }

    private static void PaintTitleBar(Window window)
    {
        var handle = new WindowInteropHelper(window).Handle;
        if (handle == IntPtr.Zero) return;
        // Older versions of Windows know neither of them and say so. Then the
        // title bar simply keeps its own colour.
        try
        {
            var dark = IsDark && !SystemParameters.HighContrast ? 1 : 0;
            Native.DwmSetWindowAttribute(handle, Native.DWMWA_USE_IMMERSIVE_DARK_MODE, ref dark, sizeof(int));
            var caption = -1;   // DWMWA_COLOR_DEFAULT
            if (!SystemParameters.HighContrast && Brush(Tone.Page) is SolidColorBrush { Color: var page })
                caption = page.R | page.G << 8 | page.B << 16;
            Native.DwmSetWindowAttribute(handle, Native.DWMWA_CAPTION_COLOR, ref caption, sizeof(int));
        }
        catch (DllNotFoundException) { }
    }
}

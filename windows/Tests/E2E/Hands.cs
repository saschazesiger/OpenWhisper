using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Automation;

namespace OpenWhisper.EndToEnd;

// Keyboard and mouse, sent to Windows and not to the app. The app cannot tell
// them from a remote desktop, and must react as if they came from a person.

internal static class Hands
{
    public const ushort RightControl = 0xA3, Escape = 0x1B, C = 0x43;

    private const uint ExtendedKey = 0x0001, KeyUp = 0x0002;
    private const uint MouseMove = 0x0001, LeftDown = 0x0002, LeftUp = 0x0004, Absolute = 0x8000;

    public static void Key(ushort key, bool down)
    {
        var input = new Input { Type = 1 };
        input.Union.Keyboard = new KeyboardInput
        {
            Key = key,
            Scan = (ushort)MapVirtualKey(key, 0),
            Flags = (key == RightControl ? ExtendedKey : 0) | (down ? 0 : KeyUp),
        };
        Send(input);
    }

    public static void Press(ushort key)
    {
        Key(key, true);
        Thread.Sleep(20);
        Key(key, false);
    }

    public static void Move(Point point)
    {
        // Windows divides the screen into 65536 parts. The middle of a pixel
        // is meant, or rounding hits its neighbour.
        var screen = new Size(GetSystemMetrics(0), GetSystemMetrics(1));
        var input = new Input();
        input.Union.Mouse = new MouseInput
        {
            X = (int)((point.X * 65536L + 32768) / screen.Width),
            Y = (int)((point.Y * 65536L + 32768) / screen.Height),
            Flags = MouseMove | Absolute,
        };
        Send(input);
    }

    public static void Click(Point point)
    {
        Move(point);
        Thread.Sleep(80);
        foreach (var flag in new[] { LeftDown, LeftUp })
        {
            var input = new Input();
            input.Union.Mouse = new MouseInput { Flags = flag };
            Send(input);
            Thread.Sleep(40);
        }
    }

    private static void Send(Input input)
    {
        if (SendInput(1, new[] { input }, Marshal.SizeOf(typeof(Input))) != 1)
            throw new InvalidOperationException("Windows refuses the input, error " + Marshal.GetLastWin32Error());
    }

    // The union begins at the pointer's alignment, so that this is right for
    // 32 and 64 bit.
    [StructLayout(LayoutKind.Sequential)]
    private struct Input { public uint Type; public InputUnion Union; }

    [StructLayout(LayoutKind.Explicit)]
    private struct InputUnion
    {
        [FieldOffset(0)] public MouseInput Mouse;
        [FieldOffset(0)] public KeyboardInput Keyboard;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MouseInput { public int X, Y; public uint Data, Flags, Time; public IntPtr Extra; }

    [StructLayout(LayoutKind.Sequential)]
    private struct KeyboardInput { public ushort Key, Scan; public uint Flags, Time; public IntPtr Extra; }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint SendInput(uint count, Input[] inputs, int size);
    [DllImport("user32.dll")]
    private static extern uint MapVirtualKey(uint code, uint type);
    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int index);
}

/// <summary>The app's windows, seen from outside.</summary>
internal static class Windows
{
    private const int SessionChange = 0x02B1, SessionLock = 7, SessionUnlock = 8, QueryEndSession = 0x0011, EndSession = 0x0016;

    public static int ProcessInFront()
    {
        GetWindowThreadProcessId(GetForegroundWindow(), out var process);
        return process;
    }

    public static string TitleInFront()
    {
        var title = new StringBuilder(200);
        GetWindowText(GetForegroundWindow(), title, title.Capacity);
        return title.ToString();
    }

    public static List<IntPtr> Of(int process, bool onlyVisible)
    {
        var found = new List<IntPtr>();
        EnumWindows((window, _) =>
        {
            GetWindowThreadProcessId(window, out var owner);
            if (owner == process && (!onlyVisible || IsWindowVisible(window))) found.Add(window);
            return true;
        }, IntPtr.Zero);
        return found;
    }

    /// <summary>
    /// What Windows sends when the screen is locked or unlocked. Locking it for
    /// real would take the screen away from this test as well.
    /// </summary>
    public static void TellLocked(int process, bool isLocked)
    {
        ProcessIdToSessionId(process, out var session);
        var windows = Of(process, onlyVisible: false);
        // Windows for messages only are not in the list.
        for (var window = FindWindowEx(new IntPtr(-3), IntPtr.Zero, null, null); window != IntPtr.Zero;
             window = FindWindowEx(new IntPtr(-3), window, null, null))
        {
            GetWindowThreadProcessId(window, out var owner);
            if (owner == process) windows.Add(window);
        }
        foreach (var window in windows) PostMessage(window, SessionChange, new IntPtr(isLocked ? SessionLock : SessionUnlock), new IntPtr(session));
    }

    /// <summary>What Windows sends when the computer shuts down.</summary>
    public static void TellShutdown(int process)
    {
        var windows = Of(process, onlyVisible: false);
        foreach (var window in windows) SendMessageTimeout(window, QueryEndSession, IntPtr.Zero, IntPtr.Zero, 2, 3000, out _);
        foreach (var window in windows) SendMessageTimeout(window, EndSession, new IntPtr(1), IntPtr.Zero, 2, 3000, out _);
    }

    /// <summary>What the cross in the corner does.</summary>
    public static void CloseFront() => PostMessage(GetForegroundWindow(), 0x0010, IntPtr.Zero, IntPtr.Zero);

    private delegate bool WindowCallback(IntPtr window, IntPtr parameter);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(WindowCallback callback, IntPtr parameter);
    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")]
    private static extern int GetWindowThreadProcessId(IntPtr window, out int process);
    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowText(IntPtr window, StringBuilder text, int length);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string? className, string? title);
    [DllImport("user32.dll", EntryPoint = "PostMessageW")]
    private static extern bool PostMessage(IntPtr window, int message, IntPtr first, IntPtr second);
    [DllImport("user32.dll", EntryPoint = "SendMessageTimeoutW")]
    private static extern IntPtr SendMessageTimeout(IntPtr window, int message, IntPtr first, IntPtr second, uint flags, uint limit, out IntPtr result);
    [DllImport("kernel32.dll")]
    private static extern bool ProcessIdToSessionId(int process, out int session);
}

/// <summary>A button of the bar, found the way a screen reader does.</summary>
internal sealed class BarButton
{
    private readonly AutomationElement element;

    private BarButton(AutomationElement element, Rectangle frame) { this.element = element; Frame = frame; }

    public Rectangle Frame { get; }
    public Point Middle => new(Frame.Left + Frame.Width / 2, Frame.Top + Frame.Height / 2);

    /// <summary>All names in the app's visible windows, for the message when a button is missing.</summary>
    public static IReadOnlyList<string> Seen { get; private set; } = Array.Empty<string>();

    public static async Task<BarButton?> Find(int process, double seconds, params string[] names)
    {
        var end = DateTime.UtcNow.AddSeconds(seconds);
        do
        {
            // Not on the thread of this window: a question to a stranger's
            // window must not stop the test.
            var found = await Task.Run(() => Search(process, names));
            if (found != null) return found;
            await Task.Delay(100);
        } while (DateTime.UtcNow < end);
        return null;
    }

    private static BarButton? Search(int process, string[] names)
    {
        var seen = new List<string>();
        BarButton? result = null;
        foreach (var window in Windows.Of(process, onlyVisible: true))
        {
            try
            {
                var all = AutomationElement.FromHandle(window).FindAll(TreeScope.Subtree, Condition.TrueCondition);
                foreach (AutomationElement element in all)
                {
                    var name = element.Current.Name ?? "";
                    if (name.Length > 0) seen.Add($"{element.Current.ControlType.ProgrammaticName.Replace("ControlType.", "")} {name}");
                    var frame = element.Current.BoundingRectangle;
                    if (result != null || !names.Contains(name) || frame.IsEmpty || frame.Width < 1) continue;
                    // The text inside a button has the same name.
                    if (element.Current.ControlType == ControlType.Text || element.Current.IsOffscreen) continue;
                    result = new BarButton(element, Rectangle.Round(new RectangleF((float)frame.X, (float)frame.Y, (float)frame.Width, (float)frame.Height)));
                }
            }
            catch (Exception error) when (error is ElementNotAvailableException or COMException or InvalidOperationException or TimeoutException)
            {
                // It changed while it was being read. There is a next time.
            }
        }
        Seen = seen;
        return result;
    }

    /// <summary>Presses it without the mouse, as a screen reader does.</summary>
    public Task<bool> Invoke() => Task.Run(() =>
    {
        try
        {
            if (!element.TryGetCurrentPattern(InvokePattern.Pattern, out var pattern)) return false;
            ((InvokePattern)pattern).Invoke();
            return true;
        }
        catch (Exception error) when (error is ElementNotAvailableException or ElementNotEnabledException or COMException or InvalidOperationException)
        {
            return false;
        }
    });
}

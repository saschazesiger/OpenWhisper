using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace OpenWhisper.EndToEnd;

// Uses the finished app the way a person does: presses the key, clicks the
// bar, and looks at what arrives in a text field. Made for the build machines
// of GitHub: it needs the keyboard, the mouse and the default microphone.
//
//     E2E.exe --app OpenWhisper.exe --out <folder> --way direct|litellm

internal static class Program
{
    [STAThread]
    private static int Main(string[] arguments)
    {
        if (arguments.Length == 2 && arguments[0] == "--play")
        {
            Voice.Play(arguments[1]);
            return 0;
        }
        string Argument(string name)
        {
            var index = Array.IndexOf(arguments, name);
            if (index < 0 || index + 1 >= arguments.Length) throw new ArgumentException("missing: " + name);
            return arguments[index + 1];
        }
        Console.OutputEncoding = new UTF8Encoding(false);
        // All coordinates in real pixels, like those of the mouse.
        SetProcessDPIAware();
        var tester = new Tester(Path.GetFullPath(Argument("--app")), Path.GetFullPath(Argument("--out")), Argument("--way") == "direct");
        // Whatever hangs, the machine gets its result.
        using var watchdog = new System.Threading.Timer(_ =>
        {
            Console.WriteLine("  FAIL  the test did not come to an end");
            Voice.Hush();
            Helper.StopAll();
            Environment.Exit(2);
        }, null, TimeSpan.FromMinutes(9), Timeout.InfiniteTimeSpan);
        Application.EnableVisualStyles();
        Application.Run(tester);
        return tester.Result;
    }

    [DllImport("user32.dll")]
    private static extern bool SetProcessDPIAware();
}

internal sealed class Tester : Form
{
    private const string Expected = "Ich wollte kurz fragen, ob wir uns morgen um zehn Uhr treffen können.";
    private const string GoogleKey = "AIzaSyTest-0123456789-abcdefghijklmnop", LiteLlmKey = "sk-e2e";
    private const string OwnFormat = "OpenWhisper test";
    private const int GooglePort = 9931, LiteLlmPort = 4031;

    private static readonly string[] Again = { "Nochmal senden", "Try again" };
    private static readonly string[] Finish = { "Fertig, einfügen", "Finish and insert" };
    private static readonly string[] Begin = { "Diktat beginnen", "Start dictation" };

    private readonly string app, folder, data;
    private readonly bool isDirect;
    private readonly TextBox paper;
    private readonly List<Point> clicks = new();
    private readonly List<string> stolen = new();
    private readonly System.Windows.Forms.Timer guard;
    private readonly uint excluded = RegisterClipboardFormat("ExcludeClipboardContentFromMonitorProcessing");
    private Process? process;
    private Helper? google, gateway;
    private int checks, failures, pictures, marked;

    public int Result { get; private set; } = 1;

    public Tester(string app, string folder, bool isDirect)
    {
        this.app = app;
        this.folder = folder;
        this.isDirect = isDirect;
        data = Path.Combine(folder, "data");
        Directory.CreateDirectory(data);

        Text = "Test";
        StartPosition = FormStartPosition.Manual;
        Bounds = Screen.PrimaryScreen.WorkingArea;
        paper = new TextBox
        {
            Multiline = true, Dock = DockStyle.Fill, BorderStyle = BorderStyle.None,
            Font = new Font("Segoe UI", 18), AccessibleName = "Paper",
        };
        paper.MouseDown += (_, _) => clicks.Add(Cursor.Position);
        Controls.Add(paper);

        // The app must never come to the front by itself, not even for a
        // moment. This looks all the time.
        guard = new System.Windows.Forms.Timer { Interval = 30 };
        guard.Tick += (_, _) =>
        {
            if (process is { } running && Windows.ProcessInFront() == Id(running)) stolen.Add(Windows.TitleInFront());
        };

        Shown += async (_, _) =>
        {
            try
            {
                await Run();
            }
            catch (Exception error)
            {
                Check(false, "the test runs through", error.ToString());
            }
            Voice.Hush();
            Helper.StopAll();
            Kill();
            Console.WriteLine($"\n{checks - failures}/{checks} checks passed");
            Result = failures == 0 ? 0 : 1;
            Close();
        };
    }

    // ------------------------------------------------------------ the test

    private async Task Run()
    {
        Section(isDirect ? "Straight to Google" : "Through LiteLLM");
        Voice.Prepare(folder);
        StartGoogle();
        if (!isDirect) StartGateway();
        await TakeKeyboard();
        Check(HasKeyboard, "the test window has the keyboard", Windows.TitleInFront());
        await Voice.Speak();
        var loudness = await Voice.Loudness(folder);
        Check(loudness > 500, "the virtual microphone carries the voice", $"peak {loudness}");
        Check(await Network.WaitFor(GooglePort, 60), "the stand-in for Gemini is there");
        if (!isDirect) Check(await Network.WaitFor(LiteLlmPort, 180), "LiteLLM is there");

        StartApp();
        Check(await Until(() => Windows.Of(Id(process!), onlyVisible: true).Count > 0, 20), "the app starts and shows its bar");
        await Wait(2);
        guard.Start();
        AddClipboardFormatListener(Handle);
        Picture("idle");

        await Hold();
        await TwoInARow();
        if (isDirect)
        {
            await HandsFree();
            await Mouse();
            await ChangingOnesMind();
            await Resources();
            await ScreenLocks();
        }
        await GoogleIsGone();
        if (isDirect)
        {
            await SoundServiceStops();
            await StartedAgain();
            await MakesRoom();
            await Shutdown();
        }
        else
        {
            await ServerIsGone();
        }
        guard.Stop();

        Section("Afterwards");
        Check(stolen.Count == 0, "the app never took the keyboard", string.Join(", ", stolen.Distinct()));
        Check(marked > 0, "texts on their way are marked, so that no clipboard history keeps them");
        var log = await Task.Run(() => string.Join("\n", Logs().Select(Read)));
        Check(log.Length > 0, "there is a log");
        var secrets = new[] { "treffen", GoogleKey, LiteLlmKey, "127.0.0.1" }.Where(log.Contains).ToArray();
        Check(secrets.Length == 0, "without texts, keys and addresses", string.Join(", ", secrets));
        if (isDirect)
        {
            var heard = Read(Path.Combine(folder, "gemini.log"));
            Check(heard.Contains("\"has_key\": true") && !heard.Contains("\"has_key\": false"), "Google got the key where it belongs");
            Check(!heard.Contains(GoogleKey), "and not in the address");
        }
    }

    private async Task Hold()
    {
        Section("Hold the key");
        var borrowed = new DataObject();
        borrowed.SetText("Vorher");
        borrowed.SetData(OwnFormat, false, new MemoryStream(new byte[] { 1, 2, 3, 4 }));
        Clipboard.SetDataObject(borrowed, copy: true);
        paper.Clear();
        clicks.Clear();
        Hands.Key(Hands.RightControl, true);
        await Wait(0.6);
        // A held key repeats itself. That is no second press.
        for (var index = 0; index < 20; index++) { Hands.Key(Hands.RightControl, true); await Wait(0.03); }
        await Wait(1.6);
        Picture("speaking");
        // On the card, but not on the bar.
        Hands.Click(new Point(Line.X, Line.Y - 80));
        await Wait(0.8);
        Hands.Key(Hands.RightControl, false);
        var time = await TextIs(Expected, 6);
        Picture("arrived");
        Check(time != null, "the text lands in the field", paper.Text);
        Console.WriteLine($"        {Numbers.Text((time ?? 0) * 1000, "0")} ms after release, 300 of them spent by the stand-in for Gemini");
        Check((time ?? 9) < 1.5, "quickly");
        Check(clicks.Count == 1, "a click on the card reaches the app below", string.Join(" ", clicks));
        await Wait(1.5);
        CheckClipboard("the clipboard is as before");
    }

    private async Task TwoInARow()
    {
        Section("Two in a row");
        paper.Clear();
        for (var index = 0; index < 2; index++)
        {
            Hands.Key(Hands.RightControl, true);
            await Wait(2.6);
            Hands.Key(Hands.RightControl, false);
            await Wait(0.12);
        }
        Check(await TextIs(Expected + " " + Expected, 8) != null, "both arrive, in order", paper.Text);
        await Wait(1.8);
        CheckClipboard("the clipboard is still as before");
    }

    private async Task HandsFree()
    {
        Section("Hands free");
        paper.Clear();
        await DoubleTap();
        await Wait(3);
        Picture("hands-free");
        Check(paper.TextLength == 0, "it goes on without a finger", paper.Text);
        await Tap();
        Check(await TextIs(Expected, 5) != null, "a tap ends it", paper.Text);
        await Wait(1.8);
    }

    private async Task Mouse()
    {
        Section("With the mouse");
        paper.Clear();
        clicks.Clear();
        Hands.Move(Line);
        await Wait(0.8);
        Picture("hover");
        var line = await BarButton.Find(Id(process!), 2, Begin);
        Check(line != null, "a screen reader finds the bar", string.Join(" | ", BarButton.Seen));
        Hands.Click(Line);
        var tick = await BarButton.Find(Id(process!), 3, Finish);
        await Wait(3);
        Picture("with-buttons");
        Check(tick != null, "a click on the bar starts", string.Join(" | ", BarButton.Seen));
        // Looked up again: the bar grows while it appears.
        tick = await BarButton.Find(Id(process!), 2, Finish);
        if (tick != null) Hands.Click(tick.Middle);
        Check(await TextIs(Expected, 5) != null, "the tick ends it", paper.Text);
        Check(clicks.Count == 0, "the bar keeps its clicks to itself", string.Join(" ", clicks));
        Check(HasKeyboard, "without taking the keyboard away", Windows.TitleInFront());
        Hands.Move(new Point(Left + 200, Top + 200));
        await Wait(1.8);
    }

    private async Task ChangingOnesMind()
    {
        Section("Changing one's mind");
        paper.Clear();
        Hands.Key(Hands.RightControl, true);
        await Wait(1.6);
        Hands.Press(Hands.Escape);
        await Wait(0.1);
        Hands.Key(Hands.RightControl, false);
        await Wait(2);
        Check(paper.TextLength == 0, "Escape discards", paper.Text);
        // Ctrl and Escape together open the Start menu, if nobody holds on to
        // the Escape.
        var isMine = HasKeyboard;
        Check(isMine, "and the Start menu stays closed", Windows.TitleInFront());
        if (!isMine)
        {
            Picture("start-menu");
            Hands.Press(Hands.Escape);
            await Wait(0.5);
        }
        paper.Text = "Kopiert";
        paper.SelectAll();
        Hands.Key(Hands.RightControl, true);
        await Wait(0.1);
        Hands.Press(Hands.C);
        await Wait(0.1);
        Hands.Key(Hands.RightControl, false);
        await Wait(2);
        Check(paper.Text == "Kopiert", "a shortcut with the key is no dictation", paper.Text);
        Check(OnClipboard() == "Kopiert", "and still does what it should", OnClipboard());
        paper.Clear();
        await Tap();
        await Wait(1.5);
        Check(paper.TextLength == 0, "neither is a single tap", paper.Text);
        await Wait(2);
    }

    private async Task Resources()
    {
        Section("Resources");
        Voice.Hush();
        await Wait(5);
        var running = process!;
        running.Refresh();
        var before = running.TotalProcessorTime;
        await Wait(8);
        running.Refresh();
        var idle = (running.TotalProcessorTime - before).TotalSeconds / 8 * 100;
        var memory = running.PrivateMemorySize64 / 1048576.0;
        Console.WriteLine($"        idle: {Numbers.Text(idle, "0.00")} % of one core, {Numbers.Text(memory, "0")} MB, {running.Threads.Count} threads, {running.HandleCount} handles");
        Check(idle < 1, "idle costs next to nothing", Numbers.Text(idle, "0.00"));
        await Voice.Speak();
        paper.Clear();
        Hands.Key(Hands.RightControl, true);
        await Wait(1);
        running.Refresh();
        before = running.TotalProcessorTime;
        await Wait(3);
        running.Refresh();
        Console.WriteLine($"        dictating: {Numbers.Text((running.TotalProcessorTime - before).TotalSeconds / 3 * 100, "0")} % of one core, drawn without a graphics card");
        Hands.Key(Hands.RightControl, false);
        Check(await TextIs(Expected, 5) != null, "after a pause it works as before", paper.Text);
        running.Refresh();
        Check(running.PrivateMemorySize64 < 250L * 1048576, "memory stays small", Numbers.Text(running.PrivateMemorySize64 / 1048576.0, "0"));
        await Wait(1.8);
    }

    // Nothing that was said may be lost, whatever happens.

    private async Task ScreenLocks()
    {
        Section("The screen locks");
        paper.Clear();
        await DoubleTap();
        await Wait(3);
        Windows.TellLocked(Id(process!), isLocked: true);
        // The field with the cursor is now the one for the password.
        Check(await Until(() => OnClipboard() == Expected, 6), "nobody is recorded who has left, and the text waits on the clipboard", OnClipboard());
        Check(paper.TextLength == 0, "nothing is typed into the lock screen", paper.Text);
        Windows.TellLocked(Id(process!), isLocked: false);
        await Wait(3);
        await Dictate(3);
        Check(await TextIs(Expected, 6) != null, "after unlocking it goes on", paper.Text);
        await Wait(1.8);
    }

    private async Task GoogleIsGone()
    {
        Section("Google is gone");
        paper.Clear();
        google!.Dispose();
        var before = Unsent().Length;
        await Dictate(3);
        var again = await BarButton.Find(Id(process!), 25, Again);
        Picture("google-is-gone");
        Check(again != null, "the bar says so and offers to try again", string.Join(" | ", BarButton.Seen));
        Check(Unsent().Length == before + 1, "the recording is on the disk", Unsent().Length.ToString());
        Check(HasKeyboard, "without taking the keyboard away", Windows.TitleInFront());
        StartGoogle();
        await Network.WaitFor(GooglePort, 20);
        // One way with a screen reader, the other with the mouse.
        // Windows lends the bar the keyboard for a moment when a screen reader
        // presses a button. What counts is that it comes back.
        guard.Stop();
        if (again != null && (isDirect || !await again.Invoke())) Hands.Click(again.Middle);
        Check(await Until(() => HasKeyboard, 1), "the keyboard stays where it was", Windows.TitleInFront());
        guard.Start();
        Check(await TextIs(Expected, 10) != null, "and the second try brings the text", paper.Text);
        Hands.Move(new Point(Left + 200, Top + 200));
        Check(await Until(() => Unsent().Length == before, 3), "after which the recording is deleted", Unsent().Length.ToString());
        await Wait(1.8);
    }

    private async Task ServerIsGone()
    {
        Section("The server is gone");
        paper.Clear();
        gateway!.Dispose();
        var before = Unsent().Length;
        await Dictate(3);
        var again = await BarButton.Find(Id(process!), 25, Again);
        Picture("server-is-gone");
        Check(again != null, "the bar says so and offers to try again", string.Join(" | ", BarButton.Seen));
        Check(Unsent().Length == before + 1, "the recording is on the disk", Unsent().Length.ToString());
    }

    private async Task SoundServiceStops()
    {
        Section("The sound service stops");
        paper.Clear();
        Hands.Key(Hands.RightControl, true);
        await Wait(3);
        var problem = await SoundService.Restart();
        if (problem.Length > 0) Console.WriteLine("        it does not want to: " + problem);
        await Wait(1.5);
        Hands.Key(Hands.RightControl, false);
        Check(await TextIs(Expected, 12) != null, "what was said until then arrives", paper.Text);
        Picture("sound-service");
        Check(IsRunning, "the app is still there");
        Voice.Hush();
        await Voice.Speak();
        await Wait(4);
        paper.Clear();
        await Dictate(3);
        Check(await TextIs(Expected, 6) != null, "and the next dictation works", paper.Text);
        await Wait(1.8);
    }

    private async Task StartedAgain()
    {
        Section("Somebody starts it a second time");
        // This time it may come to the front.
        guard.Stop();
        var first = process!;
        StartApp();
        var second = process!;
        process = first;
        Check(await Until(() => second.HasExited, 12), "the second copy goes again");
        Check(IsRunning, "the first one stays");
        Check(await Until(() => Windows.ProcessInFront() == Id(first), 5), "and shows its window", Windows.TitleInFront());
        await Wait(1.5);
        Picture("window");
        if (Windows.ProcessInFront() == Id(first)) Windows.CloseFront();
        await Wait(0.8);
        await TakeKeyboard();
        guard.Start();
        paper.Clear();
        await Dictate(3);
        Check(await TextIs(Expected, 6) != null, "closing the window does not end the app", paper.Text);
        await Wait(1.8);
    }

    private async Task MakesRoom()
    {
        Section("An update asks it to leave in the middle of a sentence");
        paper.Clear();
        var before = Unsent().Length;
        var old = process!;
        Hands.Key(Hands.RightControl, true);
        await Wait(3);
        // The name in windows/System/SingleInstance.cs. A copy started by a
        // test has one of its own.
        var hash = 2166136261;
        foreach (var character in data.ToLowerInvariant()) hash = unchecked((hash ^ character) * 16777619);
        var isAsked = EventWaitHandle.TryOpenExisting($@"Local\OpenWhisper.test.{hash:x8}.quit", out var quit);
        using (quit) quit?.Set();
        Check(isAsked, "it listens to the installer");
        var hasLeft = await Until(() => old.HasExited, 8);
        Hands.Key(Hands.RightControl, false);
        Check(hasLeft, "it leaves");
        Check(Unsent().Length == before + 1, "and leaves the recording behind", $"{before} before, {Unsent().Length} now");
        if (!hasLeft) Kill(old);
        var kept = Kept();
        StartApp();
        await Wait(4);
        Check(IsRunning, "the next one starts");
        paper.Clear();
        await Dictate(3);
        Check(await TextIs(Expected, 6) != null, "and works", paper.Text);
        await Wait(1.8);
        Check(kept > 0 && Kept() > kept, "and still knows the texts of the one before", $"{kept} before, {Kept()} now");
    }

    /// How many texts the history on the disk has.
    private int Kept()
    {
        var file = Path.Combine(data, "history.json");
        return File.Exists(file) ? Read(file).Split(new[] { "\"id\"" }, StringSplitOptions.None).Length - 1 : 0;
    }

    private async Task Shutdown()
    {
        Section("The computer shuts down in the middle of a sentence");
        var before = Unsent().Length;
        Hands.Key(Hands.RightControl, true);
        await Wait(3);
        var id = Id(process!);
        await Task.Run(() => Windows.TellShutdown(id));
        var isSaved = await Until(() => Unsent().Length == before + 1, 3);
        Hands.Key(Hands.RightControl, false);
        Check(isSaved, "the recording is on the disk", $"{before} before, {Unsent().Length} now");
        await Wait(1);
        Console.WriteLine(IsRunning ? "        the app waits for Windows to end it" : "        the app has ended itself");
    }

    // ------------------------------------------------------------ hands

    /// <summary>With a click. Windows gives the keyboard to nobody who only asks.</summary>
    private async Task TakeKeyboard()
    {
        Hands.Click(new Point(Left + Width / 2, Top + 60));
        paper.Focus();
        await Wait(0.5);
    }

    private static async Task Tap()
    {
        Hands.Key(Hands.RightControl, true);
        await Wait(0.07);
        Hands.Key(Hands.RightControl, false);
    }

    private static async Task DoubleTap()
    {
        await Tap();
        await Wait(0.12);
        await Tap();
    }

    private static async Task Dictate(double seconds)
    {
        Hands.Key(Hands.RightControl, true);
        await Wait(seconds);
        Hands.Key(Hands.RightControl, false);
    }

    /// <summary>The middle of the thin line at the bottom of the screen.</summary>
    private static Point Line
    {
        get
        {
            var area = Screen.PrimaryScreen.WorkingArea;
            return new Point(area.Left + area.Width / 2, area.Bottom - 13);
        }
    }

    // ------------------------------------------------------------ the world

    private void StartGoogle() => google = new Helper(Environment.GetEnvironmentVariable("PYTHON") ?? "python",
        $"-B litellm/mock_gemini.py --port {GooglePort}", Path.Combine(folder, "gemini.log"), ("MOCK_SCENARIO", "normal"));

    private void StartGateway() => gateway = new Helper(Environment.GetEnvironmentVariable("LITELLM") ?? "litellm",
        $"--config litellm/config.yaml --host 127.0.0.1 --port {LiteLlmPort}", Path.Combine(folder, "litellm.log"),
        ("GEMINI_LIVE_BASE", $"ws://127.0.0.1:{GooglePort}"), ("GEMINI_API_KEY", "test"), ("LITELLM_MASTER_KEY", LiteLlmKey));

    private void StartApp()
    {
        var start = new ProcessStartInfo(app) { UseShellExecute = false };
        start.EnvironmentVariables["OPENWHISPER_DATA"] = data;
        start.EnvironmentVariables["OPENWHISPER_LANG"] = "de";
        start.EnvironmentVariables["OPENWHISPER_MOTION"] = "1";
        if (isDirect)
        {
            start.EnvironmentVariables["OPENWHISPER_GOOGLE_KEY"] = GoogleKey;
            start.EnvironmentVariables["OPENWHISPER_GEMINI_BASE"] = $"ws://127.0.0.1:{GooglePort}";
        }
        else
        {
            start.EnvironmentVariables["OPENWHISPER_SERVER"] = $"http://127.0.0.1:{LiteLlmPort}";
            start.EnvironmentVariables["OPENWHISPER_KEY"] = LiteLlmKey;
        }
        process = Process.Start(start);
    }

    private bool IsRunning => process is { HasExited: false };

    /// <summary>Also of a process that has ended in the meantime.</summary>
    private static int Id(Process process) { try { return process.Id; } catch (InvalidOperationException) { return -1; } }

    private void Kill(Process? victim = null)
    {
        victim ??= process;
        try { if (victim is { HasExited: false }) victim.Kill(); }
        catch (Exception error) when (error is InvalidOperationException or System.ComponentModel.Win32Exception) { }
    }

    private string[] Unsent()
    {
        var path = Path.Combine(data, "Unsent");
        return Directory.Exists(path) ? Directory.GetFiles(path, "*.pcm") : Array.Empty<string>();
    }

    private IEnumerable<string> Logs() =>
        new[] { data, Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OpenWhisper") }
            .Select(path => Path.Combine(path, "OpenWhisper.log")).Where(File.Exists);

    private static string Read(string path)
    {
        using var reader = new StreamReader(new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete));
        return reader.ReadToEnd();
    }

    // ------------------------------------------------------------ eyes

    private bool HasKeyboard => Windows.GetForegroundWindow() == Handle && paper.Focused;

    private Task<double?> TextIs(string wanted, double seconds) => Measure(() => paper.Text.Trim() == wanted, seconds);

    private static async Task<bool> Until(Func<bool> condition, double seconds) => await Measure(condition, seconds) != null;

    private static async Task<double?> Measure(Func<bool> condition, double seconds)
    {
        var clock = Stopwatch.StartNew();
        while (clock.Elapsed.TotalSeconds < seconds)
        {
            if (condition()) return clock.Elapsed.TotalSeconds;
            await Task.Delay(5);
        }
        return null;
    }

    private void CheckClipboard(string what)
    {
        var text = OnClipboard();
        byte[] rest = Array.Empty<byte>();
        try
        {
            if (Clipboard.GetData(OwnFormat) is MemoryStream stream) rest = stream.ToArray();
        }
        catch (ExternalException) { }
        // The memory may be larger than what was put into it.
        Check(text == "Vorher" && rest.Take(4).SequenceEqual(new byte[] { 1, 2, 3, 4 }), what, $"{text}, {rest.Length} bytes of another format");
    }

    private static string OnClipboard()
    {
        try { return Clipboard.GetText(); }
        catch (ExternalException error) { return error.Message; }
    }

    protected override void WndProc(ref Message message)
    {
        if (message.Msg == 0x031D && IsClipboardFormatAvailable(excluded)) marked++;
        base.WndProc(ref message);
    }

    private void Picture(string name)
    {
        var frame = Screen.PrimaryScreen.Bounds;
        using var picture = new Bitmap(frame.Width, frame.Height);
        using (var canvas = Graphics.FromImage(picture))
        {
            try { canvas.CopyFromScreen(frame.Location, Point.Empty, frame.Size); }
            catch (System.ComponentModel.Win32Exception error) { Console.WriteLine($"        no picture of {name}: {error.Message}"); return; }
        }
        picture.Save(Path.Combine(folder, $"{++pictures:00}-{name}.png"), ImageFormat.Png);
    }

    private static Task Wait(double seconds) => Task.Delay(TimeSpan.FromSeconds(seconds));

    private static void Section(string title) => Console.WriteLine("\n" + title);

    private void Check(bool condition, string what, string detail = "")
    {
        checks++;
        if (condition)
        {
            Console.WriteLine("  ok    " + what);
        }
        else
        {
            failures++;
            Console.WriteLine($"  FAIL  {what}  [{detail}]");
            Picture("fail");
        }
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern uint RegisterClipboardFormat(string name);
    [DllImport("user32.dll")]
    private static extern bool IsClipboardFormatAvailable(uint format);
    [DllImport("user32.dll")]
    private static extern bool AddClipboardFormatListener(IntPtr window);
}

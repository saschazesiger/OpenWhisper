using System;
using System.Globalization;
using System.Linq;

namespace OpenWhisper;

/// The address of the LiteLLM server, as people type it.
///
/// "litellm.example.com", "192.168.1.20:4000", "https://host/ui/" and
/// "http://localhost:4000/v1" all name a server without a doubt, so all of
/// them are accepted and turned into the same clean form.
internal sealed record ServerAddress
{
    private ServerAddress(string text, string host)
    {
        Text = text;
        Host = host;
    }

    /// The clean form, without a slash at the end.
    public string Text { get; }
    /// Without port, an IPv6 address without its brackets.
    public string Host { get; }
    public bool IsEncrypted => Text.StartsWith("https:", StringComparison.Ordinal);
    public bool IsLocal => IsLocalHost(Host);

    public Uri Url(string path) => new(Text + path);

    /// "http" becomes "ws", "https" becomes "wss".
    public Uri WebSocketUrl(string path) => new("ws" + Text.Substring(4) + path);

    public static ServerAddress? Parse(string typed)
    {
        var text = typed.Trim();
        if (text.Length == 0 || text.Any(char.IsWhiteSpace)) return null;

        if (StartsWith(text, "wss://")) text = "https://" + text.Substring(6);
        else if (StartsWith(text, "ws://")) text = "http://" + text.Substring(5);
        else if (text.IndexOf("://", StringComparison.Ordinal) < 0)
            text = (IsLocalHost(HostOf(text)) ? "http://" : "https://") + text;

        string scheme;
        if (StartsWith(text, "https://")) scheme = "https";
        else if (StartsWith(text, "http://")) scheme = "http";
        else return null;

        // By hand and not by `Uri`: that one repairs too much, and what it
        // makes of a typing error would be called with the key in hand.
        var rest = text.Substring(scheme.Length + 3);
        var end = rest.IndexOfAny(new[] { '/', '?', '#' });
        var authority = end < 0 ? rest : rest.Substring(0, end);
        var path = end < 0 ? "" : rest.Substring(end);
        var cut = path.IndexOfAny(new[] { '?', '#' });
        if (cut >= 0) path = path.Substring(0, cut);

        // A name and password in front of the host.
        authority = authority.Substring(authority.LastIndexOf('@') + 1);
        if (!Separate(authority, out var host, out var port)) return null;
        if (!host.Any(char.IsLetterOrDigit)) return null;

        path = path.TrimEnd('/');
        // Copied from the browser or from an OpenAI-style setting.
        foreach (var ending in new[] { "/ui/login", "/ui", "/v1" })
        {
            if (!path.EndsWith(ending, StringComparison.OrdinalIgnoreCase)) continue;
            path = path.Substring(0, path.Length - ending.Length);
            break;
        }
        path = path.TrimEnd('/');

        var isSix = host.IndexOf(':') >= 0;
        var clean = scheme + "://" + (isSix ? "[" + host + "]" : host) + (port is null ? "" : ":" + port) + path;
        if (!Uri.TryCreate(clean, UriKind.Absolute, out var uri)) return null;
        if (isSix ? uri.HostNameType != UriHostNameType.IPv6 : uri.HostNameType is not (UriHostNameType.Dns or UriHostNameType.IPv4)) return null;
        return new ServerAddress(clean, host);
    }

    /// "host", "host:80", "[::1]" and "[::1]:80".
    private static bool Separate(string authority, out string host, out string? port)
    {
        port = null;
        string after;
        if (authority.Length > 0 && authority[0] == '[')
        {
            var close = authority.IndexOf(']');
            host = close < 0 ? "" : authority.Substring(1, close - 1);
            after = close < 0 ? "" : authority.Substring(close + 1);
            if (host.IndexOf(':') < 0) return false;
        }
        else
        {
            var colon = authority.IndexOf(':');
            host = colon < 0 ? authority : authority.Substring(0, colon);
            after = colon < 0 ? "" : authority.Substring(colon);
        }
        if (host.Length == 0) return false;
        if (after is "" or ":") return true;
        if (after[0] != ':' || !TryNumber(after.Substring(1), out var number) || number is < 1 or > 65_535) return false;
        port = number.ToString(CultureInfo.InvariantCulture);
        return true;
    }

    private static string HostOf(string text)
    {
        if (text[0] == '[') return new string(text.Skip(1).TakeWhile(c => c != ']').ToArray());
        return new string(text.TakeWhile(c => c is not ('/' or ':')).ToArray());
    }

    /// Reached without the internet: this computer, the home network, a VPN.
    private static bool IsLocalHost(string name)
    {
        var host = name.ToLowerInvariant().Trim('[', ']');
        bool Ends(string ending) => host.EndsWith(ending, StringComparison.Ordinal);
        if (host is "localhost" or "::1" or "fritz.box" || Ends(".local") || Ends(".lan")
            || Ends(".fritz.box") || Ends(".internal") || Ends(".home.arpa")) return true;
        var parts = host.Split('.');
        if (parts.Length == 4)
        {
            var n = new int[4];
            var isNumeric = true;
            for (var index = 0; index < 4; index++) isNumeric &= TryNumber(parts[index], out n[index]);
            if (isNumeric)
            {
                return n[0] == 10 || n[0] == 127 || (n[0] == 192 && n[1] == 168)
                    || (n[0] == 172 && n[1] is >= 16 and <= 31)
                    || (n[0] == 100 && n[1] is >= 64 and <= 127)      // Tailscale
                    || (n[0] == 169 && n[1] == 254);
            }
        }
        var isSix = host.IndexOf(':') >= 0;
        if (isSix && (host.StartsWith("fd", StringComparison.Ordinal) || host.StartsWith("fe80:", StringComparison.Ordinal))) return true;
        return !isSix && host.IndexOf('.') < 0;
    }

    private static bool StartsWith(string text, string start) => text.StartsWith(start, StringComparison.OrdinalIgnoreCase);

    private static bool TryNumber(string text, out int number) =>
        int.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out number);
}

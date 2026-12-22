using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace OpenWhisper;

/// JSON, as much of it as the app needs. .NET Framework has no reader without
/// a further file next to the exe, and the app is to stay one single file.
///
/// Objects become `Dictionary<string, object?>`, lists `List<object?>`,
/// numbers `double`; the rest is `string`, `bool` and `null`.
internal static class Json
{
    /// Deeper than this nobody means it, and it would end the stack.
    private const int Deepest = 200;

    /// Throws FormatException if the text is not JSON.
    public static object? Parse(string text)
    {
        var reader = new Reader(text);
        var value = reader.Value(0);
        reader.End();
        return value;
    }

    /// Takes the same types `Parse` returns, and any number, list or
    /// dictionary with string keys besides. Everything on one line.
    public static string Write(object? value)
    {
        var text = new StringBuilder();
        Write(text, value, 0);
        return text.ToString();
    }

    // ------------------------------------------------------------ writing

    private static void Write(StringBuilder text, object? value, int depth)
    {
        if (depth > Deepest) throw new FormatException("JSON: nested too deeply");
        switch (value)
        {
            case null: text.Append("null"); break;
            case string words: WriteString(text, words); break;
            case bool flag: text.Append(flag ? "true" : "false"); break;
            case double number: WriteNumber(text, number); break;
            case float number: WriteNumber(text, number); break;
            case int or long or short or byte or uint or ulong or ushort or sbyte or decimal:
                text.Append(((IFormattable)value).ToString(null, CultureInfo.InvariantCulture));
                break;
            case IReadOnlyDictionary<string, object?> map:
                WriteMap(text, map, depth);
                break;
            case IDictionary map:
                var pairs = new List<KeyValuePair<string, object?>>();
                foreach (DictionaryEntry entry in map)
                    pairs.Add(new KeyValuePair<string, object?>((string)entry.Key, entry.Value));
                WriteMap(text, pairs, depth);
                break;
            case IEnumerable list:
                text.Append('[');
                var isFirst = true;
                foreach (var item in list)
                {
                    if (!isFirst) text.Append(',');
                    isFirst = false;
                    Write(text, item, depth + 1);
                }
                text.Append(']');
                break;
            default: throw new FormatException("JSON: no way to write a " + value.GetType().Name);
        }
    }

    private static void WriteMap(StringBuilder text, IEnumerable<KeyValuePair<string, object?>> map, int depth)
    {
        text.Append('{');
        var isFirst = true;
        foreach (var pair in map)
        {
            if (!isFirst) text.Append(',');
            isFirst = false;
            WriteString(text, pair.Key);
            text.Append(':');
            Write(text, pair.Value, depth + 1);
        }
        text.Append('}');
    }

    private static void WriteNumber(StringBuilder text, double number)
    {
        if (double.IsNaN(number) || double.IsInfinity(number)) throw new FormatException("JSON: not a number");
        // "R" of .NET Framework is wrong for a few numbers, "G17" never is.
        var written = number.ToString("R", CultureInfo.InvariantCulture);
        if (!double.TryParse(written, NumberStyles.Float, CultureInfo.InvariantCulture, out var back) || back != number)
            written = number.ToString("G17", CultureInfo.InvariantCulture);
        text.Append(written);
    }

    private static void WriteString(StringBuilder text, string words)
    {
        text.Append('"');
        for (var index = 0; index < words.Length; index++)
        {
            var c = words[index];
            switch (c)
            {
                case '"': text.Append("\\\""); break;
                case '\\': text.Append("\\\\"); break;
                case '\n': text.Append("\\n"); break;
                case '\r': text.Append("\\r"); break;
                case '\t': text.Append("\\t"); break;
                default:
                    if (char.IsHighSurrogate(c) && index + 1 < words.Length && char.IsLowSurrogate(words[index + 1]))
                    {
                        text.Append(c).Append(words[++index]);
                    }
                    // Half a character would not survive UTF-8.
                    else if (char.IsSurrogate(c)) text.Append('\uFFFD');
                    else if (c < ' ' || c is '\u007F' or '\u2028' or '\u2029')
                        text.Append("\\u").Append(((int)c).ToString("x4", CultureInfo.InvariantCulture));
                    else text.Append(c);
                    break;
            }
        }
        text.Append('"');
    }

    // ------------------------------------------------------------ reading

    private sealed class Reader
    {
        private readonly string text;
        private int at;

        public Reader(string text)
        {
            this.text = text;
            // A file saved with Notepad may begin with a byte order mark.
            if (text.Length > 0 && text[0] == '\uFEFF') at = 1;
        }

        public void End()
        {
            Skip();
            if (at < text.Length) throw Wrong();
        }

        public object? Value(int depth)
        {
            if (depth > Deepest) throw Wrong();
            Skip();
            if (at >= text.Length) throw Wrong();
            switch (text[at])
            {
                case '{': return Map(depth);
                case '[': return List(depth);
                case '"': return String();
                case 't': Expect("true"); return true;
                case 'f': Expect("false"); return false;
                case 'n': Expect("null"); return null;
                default: return Number();
            }
        }

        private Dictionary<string, object?> Map(int depth)
        {
            var map = new Dictionary<string, object?>(StringComparer.Ordinal);
            at++;
            Skip();
            if (Take('}')) return map;
            while (true)
            {
                Skip();
                if (at >= text.Length || text[at] != '"') throw Wrong();
                var key = String();
                Skip();
                if (!Take(':')) throw Wrong();
                map[key] = Value(depth + 1);
                Skip();
                if (Take('}')) return map;
                if (!Take(',')) throw Wrong();
            }
        }

        private List<object?> List(int depth)
        {
            var list = new List<object?>();
            at++;
            Skip();
            if (Take(']')) return list;
            while (true)
            {
                list.Add(Value(depth + 1));
                Skip();
                if (Take(']')) return list;
                if (!Take(',')) throw Wrong();
            }
        }

        private string String()
        {
            var start = ++at;
            // Most strings hold nothing to translate.
            while (at < text.Length && text[at] != '"' && text[at] != '\\' && text[at] >= ' ') at++;
            if (at < text.Length && text[at] == '"') return text.Substring(start, at++ - start);

            var result = new StringBuilder().Append(text, start, at - start);
            while (at < text.Length)
            {
                var c = text[at++];
                if (c == '"') return Whole(result);
                if (c < ' ') break;
                if (c != '\\') { result.Append(c); continue; }
                if (at >= text.Length) break;
                switch (text[at++])
                {
                    case '"': result.Append('"'); break;
                    case '\\': result.Append('\\'); break;
                    case '/': result.Append('/'); break;
                    case 'b': result.Append('\b'); break;
                    case 'f': result.Append('\f'); break;
                    case 'n': result.Append('\n'); break;
                    case 'r': result.Append('\r'); break;
                    case 't': result.Append('\t'); break;
                    case 'u': result.Append(Escaped()); break;
                    default: throw Wrong();
                }
            }
            throw Wrong();
        }

        private char Escaped()
        {
            var value = 0;
            for (var count = 0; count < 4; count++)
            {
                if (at >= text.Length) throw Wrong();
                var c = text[at++];
                var digit = c is >= '0' and <= '9' ? c - '0' : c is >= 'a' and <= 'f' ? c - 'a' + 10
                    : c is >= 'A' and <= 'F' ? c - 'A' + 10 : throw Wrong();
                value = value * 16 + digit;
            }
            return (char)value;
        }

        /// An escape can name half of a character. Such text makes other
        /// methods throw later on, so it is mended here.
        private static string Whole(StringBuilder result)
        {
            for (var index = 0; index < result.Length; index++)
            {
                if (!char.IsSurrogate(result[index])) continue;
                if (char.IsHighSurrogate(result[index]) && index + 1 < result.Length && char.IsLowSurrogate(result[index + 1])) index++;
                else result[index] = '\uFFFD';
            }
            return result.ToString();
        }

        private double Number()
        {
            var start = at;
            Take('-');
            if (!Take('0') && Digits() == 0) throw Wrong();
            if (Take('.') && Digits() == 0) throw Wrong();
            if (Take('e') || Take('E'))
            {
                if (!Take('+')) Take('-');
                if (Digits() == 0) throw Wrong();
            }
            return double.TryParse(text.Substring(start, at - start), NumberStyles.Float, CultureInfo.InvariantCulture, out var number)
                && !double.IsInfinity(number) ? number : throw Wrong();
        }

        private int Digits()
        {
            var start = at;
            while (at < text.Length && text[at] is >= '0' and <= '9') at++;
            return at - start;
        }

        private bool Take(char c)
        {
            if (at >= text.Length || text[at] != c) return false;
            at++;
            return true;
        }

        private void Expect(string word)
        {
            if (string.CompareOrdinal(text, at, word, 0, word.Length) != 0) throw Wrong();
            at += word.Length;
        }

        private void Skip()
        {
            while (at < text.Length && text[at] is ' ' or '\n' or '\r' or '\t') at++;
        }

        /// Says where and never what: the text may be private.
        private FormatException Wrong() => new("JSON: unexpected at " + at.ToString(CultureInfo.InvariantCulture));
    }
}

// What the C# compiler or today's .NET takes for granted and .NET Framework
// 4.8 does not have. Only names and one-liners, no behaviour of our own.
//
// Not covered: ranges on arrays (`array[1..]`). Strings can do them.

#if !NET
using System;
using System.Collections.Generic;

namespace System.Runtime.CompilerServices
{
    /// Makes `init` and records possible.
    internal static class IsExternalInit { }

    [AttributeUsage(AttributeTargets.All, AllowMultiple = false, Inherited = false)]
    internal sealed class RequiredMemberAttribute : Attribute { }

    [AttributeUsage(AttributeTargets.All, AllowMultiple = true, Inherited = false)]
    internal sealed class CompilerFeatureRequiredAttribute : Attribute
    {
        public CompilerFeatureRequiredAttribute(string featureName) => FeatureName = featureName;
        public string FeatureName { get; }
        public bool IsOptional { get; init; }
    }

    [AttributeUsage(AttributeTargets.Parameter)]
    internal sealed class CallerArgumentExpressionAttribute : Attribute
    {
        public CallerArgumentExpressionAttribute(string parameterName) => ParameterName = parameterName;
        public string ParameterName { get; }
    }
}

namespace System.Diagnostics.CodeAnalysis
{
    [AttributeUsage(AttributeTargets.Constructor)]
    internal sealed class SetsRequiredMembersAttribute : Attribute { }

    [AttributeUsage(AttributeTargets.Parameter)]
    internal sealed class NotNullWhenAttribute : Attribute
    {
        public NotNullWhenAttribute(bool returnValue) => ReturnValue = returnValue;
        public bool ReturnValue { get; }
    }

    [AttributeUsage(AttributeTargets.Parameter)]
    internal sealed class MaybeNullWhenAttribute : Attribute
    {
        public MaybeNullWhenAttribute(bool returnValue) => ReturnValue = returnValue;
        public bool ReturnValue { get; }
    }

    [AttributeUsage(AttributeTargets.Method | AttributeTargets.Property, AllowMultiple = true, Inherited = false)]
    internal sealed class MemberNotNullAttribute : Attribute
    {
        public MemberNotNullAttribute(params string[] members) => Members = members;
        public string[] Members { get; }
    }

    [AttributeUsage(AttributeTargets.Method, Inherited = false)]
    internal sealed class DoesNotReturnAttribute : Attribute { }
}

namespace System
{
    /// For `text[^1]` and `text[1..]`.
    internal readonly struct Index : IEquatable<Index>
    {
        private readonly int value;

        public Index(int value, bool fromEnd = false)
        {
            if (value < 0) throw new ArgumentOutOfRangeException(nameof(value));
            this.value = fromEnd ? ~value : value;
        }

        public static Index Start => new(0);
        public static Index End => new(0, true);
        public static Index FromStart(int value) => new(value);
        public static Index FromEnd(int value) => new(value, true);

        public int Value => value < 0 ? ~value : value;
        public bool IsFromEnd => value < 0;
        public int GetOffset(int length) => IsFromEnd ? length - Value : Value;

        public bool Equals(Index other) => value == other.value;
        public override bool Equals(object? other) => other is Index index && Equals(index);
        public override int GetHashCode() => value;
        public static implicit operator Index(int value) => new(value);
    }

    internal readonly struct Range : IEquatable<Range>
    {
        public Range(Index start, Index end) { Start = start; End = end; }

        public Index Start { get; }
        public Index End { get; }
        public static Range StartAt(Index start) => new(start, Index.End);
        public static Range EndAt(Index end) => new(Index.Start, end);
        public static Range All => new(Index.Start, Index.End);

        public bool Equals(Range other) => Start.Equals(other.Start) && End.Equals(other.End);
        public override bool Equals(object? other) => other is Range range && Equals(range);
        public override int GetHashCode() => Start.GetHashCode() * 31 + End.GetHashCode();
    }
}

namespace OpenWhisper
{
    /// Methods with the same name and meaning as in today's .NET.
    internal static class Backports
    {
        public static bool Contains(this string text, char value) => text.IndexOf(value) >= 0;
        public static bool Contains(this string text, string value, StringComparison how) => text.IndexOf(value, how) >= 0;
        public static bool StartsWith(this string text, char value) => text.Length > 0 && text[0] == value;
        public static bool EndsWith(this string text, char value) => text.Length > 0 && text[text.Length - 1] == value;

        public static TValue? GetValueOrDefault<TKey, TValue>(this IReadOnlyDictionary<TKey, TValue> source, TKey key) =>
            source.TryGetValue(key, out var value) ? value : default;

        public static void Deconstruct<TKey, TValue>(this KeyValuePair<TKey, TValue> pair, out TKey key, out TValue value)
        {
            key = pair.Key;
            value = pair.Value;
        }

        public static bool TryDequeue<T>(this Queue<T> queue, [System.Diagnostics.CodeAnalysis.MaybeNullWhen(false)] out T value)
        {
            if (queue.Count == 0) { value = default; return false; }
            value = queue.Dequeue();
            return true;
        }
    }
}
#endif

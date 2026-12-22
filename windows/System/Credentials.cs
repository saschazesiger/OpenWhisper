using System;
using System.Runtime.InteropServices;
using System.Text;

namespace OpenWhisper;

/// The keys for Google and for LiteLLM are the only secrets this app holds,
/// so they live in the Windows Credential Manager and never in the settings
/// file or in the log.
internal static class Credentials
{
    public const string Gemini = "OpenWhisper/gemini-api-key";
    public const string LiteLLM = "OpenWhisper/litellm-api-key";

    public static string? Read(string target)
    {
        if (!Win32.CredReadW(target, Win32.CRED_TYPE_GENERIC, 0, out var pointer)) return null;
        try
        {
            var found = Marshal.PtrToStructure<Win32.CREDENTIALW>(pointer);
            if (found.CredentialBlob == IntPtr.Zero || found.CredentialBlobSize == 0) return null;
            var bytes = new byte[found.CredentialBlobSize];
            Marshal.Copy(found.CredentialBlob, bytes, 0, bytes.Length);
            return Encoding.Unicode.GetString(bytes);
        }
        finally { Win32.CredFree(pointer); }
    }

    public static bool Write(string target, string secret)
    {
        if (secret.Length == 0) return Win32.CredDeleteW(target, Win32.CRED_TYPE_GENERIC, 0);
        var bytes = Encoding.Unicode.GetBytes(secret);
        var name = Marshal.StringToHGlobalUni(target);
        var user = Marshal.StringToHGlobalUni("OpenWhisper");
        var blob = Marshal.AllocHGlobal(bytes.Length);
        try
        {
            Marshal.Copy(bytes, 0, blob, bytes.Length);
            var credential = new Win32.CREDENTIALW
            {
                Type = Win32.CRED_TYPE_GENERIC,
                TargetName = name,
                UserName = user,
                CredentialBlob = blob,
                CredentialBlobSize = (uint)bytes.Length,
                // This computer only.
                Persist = Win32.CRED_PERSIST_LOCAL_MACHINE,
            };
            return Win32.CredWriteW(ref credential, 0);
        }
        finally
        {
            for (var index = 0; index < bytes.Length; index++) Marshal.WriteByte(blob, index, 0);
            Marshal.FreeHGlobal(blob);
            Marshal.FreeHGlobal(user);
            Marshal.FreeHGlobal(name);
        }
    }
}

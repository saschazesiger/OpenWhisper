using System;
using System.Runtime.InteropServices;

namespace OpenWhisper;

// The part of the Windows audio interfaces that a microphone needs. The order
// of the methods is the order in the headers (mmdeviceapi.h, audioclient.h,
// propsys.h) and must stay complete up to the last one used: COM calls by
// position, not by name.

internal static class Wasapi
{
    public static readonly Guid AudioClientId = new("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2");
    public static readonly Guid AudioCaptureClientId = new("C8ADBD64-E71E-48A0-A4DE-185C395CD317");

    public const uint DeviceStateActive = 0x1;
    public const uint ReadOnly = 0;                         // STGM_READ
    public const uint InProcess = 0x1;                      // CLSCTX_INPROC_SERVER

    public const int Shared = 0;                            // AUDCLNT_SHAREMODE_SHARED
    public const uint EventCallback = 0x0004_0000;          // AUDCLNT_STREAMFLAGS_EVENTCALLBACK
    public const uint SrcDefaultQuality = 0x0800_0000;      // AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY
    public const uint AutoConvertPcm = 0x8000_0000;         // AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM

    public const uint BufferIsSilent = 0x2;                 // AUDCLNT_BUFFERFLAGS_SILENT

    public const int AccessDenied = unchecked((int)0x8007_0005);        // E_ACCESSDENIED
    public const int NotFound = unchecked((int)0x8007_0490);            // ERROR_NOT_FOUND
    public const int DeviceInvalidated = unchecked((int)0x8889_0004);   // AUDCLNT_E_DEVICE_INVALIDATED
    public const int DeviceInUse = unchecked((int)0x8889_000A);         // AUDCLNT_E_DEVICE_IN_USE
    public const int ServiceNotRunning = unchecked((int)0x8889_0010);   // AUDCLNT_E_SERVICE_NOT_RUNNING

    /// PKEY_Device_FriendlyName: "Microphone (Realtek Audio)"
    public static readonly PropertyKey FriendlyName = new(new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0"), 14);
    /// PKEY_Device_EnumeratorName: the bus, such as HDAUDIO, USB or BTHHFENUM
    public static readonly PropertyKey Bus = new(new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0"), 24);
    /// PKEY_AudioEndpoint_FormFactor
    public static readonly PropertyKey FormFactor = new(new Guid("1DA5D803-D492-4EDD-8C23-E0C0FFEE7F0E"), 0);
    /// EndpointFormFactor.Microphone
    public const uint FormMicrophone = 4;

    [DllImport("ole32.dll")]
    public static extern int PropVariantClear(ref PropVariant value);
}

internal enum EDataFlow { Render, Capture, All }
internal enum ERole { Console, Multimedia, Communications }

[StructLayout(LayoutKind.Sequential, Pack = 4)]
internal struct PropertyKey
{
    public Guid Format;
    public uint Id;
    public PropertyKey(Guid format, uint id) { Format = format; Id = id; }
}

/// 24 bytes with 64 bit, 16 with 32.
[StructLayout(LayoutKind.Sequential)]
internal struct PropVariant
{
    public ushort Type;
    private readonly ushort reserved1, reserved2, reserved3;
    private IntPtr value;
    private readonly IntPtr more;

    private const ushort uint32 = 19, wideText = 31;        // VT_UI4, VT_LPWSTR

    public string? AsText => Type == wideText ? Marshal.PtrToStringUni(value) : null;
    public uint? AsNumber => Type == uint32 ? unchecked((uint)value.ToInt64()) : null;
}

/// WAVEFORMATEX, 18 bytes without padding.
[StructLayout(LayoutKind.Sequential, Pack = 1)]
internal struct WaveFormat
{
    public ushort Tag;
    public ushort Channels;
    public uint SamplesPerSecond;
    public uint BytesPerSecond;
    public ushort BlockAlign;
    public ushort BitsPerSample;
    public ushort ExtraSize;

    /// What Gemini wants. The system converts, whatever the device has.
    public static WaveFormat Speech => new()
    {
        Tag = 1,                                            // WAVE_FORMAT_PCM
        Channels = 1,
        SamplesPerSecond = GeminiLive.SampleRate,
        BytesPerSecond = GeminiLive.SampleRate * 2,
        BlockAlign = 2,
        BitsPerSample = 16,
    };
}

[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
internal class MMDeviceEnumerator { }

[ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IMMDeviceEnumerator
{
    [PreserveSig] int EnumAudioEndpoints(EDataFlow flow, uint states, out IMMDeviceCollection devices);
    [PreserveSig] int GetDefaultAudioEndpoint(EDataFlow flow, ERole role, out IMMDevice device);
    [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IMMDevice device);
    [PreserveSig] int RegisterEndpointNotificationCallback(IMMNotificationClient client);
    [PreserveSig] int UnregisterEndpointNotificationCallback(IMMNotificationClient client);
}

[ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IMMDeviceCollection
{
    [PreserveSig] int GetCount(out uint count);
    [PreserveSig] int Item(uint index, out IMMDevice device);
}

[ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IMMDevice
{
    [PreserveSig] int Activate(ref Guid id, uint context, IntPtr parameters, [MarshalAs(UnmanagedType.IUnknown)] out object result);
    [PreserveSig] int OpenPropertyStore(uint access, out IPropertyStore properties);
    [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
    [PreserveSig] int GetState(out uint state);
}

[ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IPropertyStore
{
    [PreserveSig] int GetCount(out uint count);
    [PreserveSig] int GetAt(uint index, out PropertyKey key);
    [PreserveSig] int GetValue(ref PropertyKey key, out PropVariant value);
    [PreserveSig] int SetValue(ref PropertyKey key, ref PropVariant value);
    [PreserveSig] int Commit();
}

/// Implemented by us, called by Windows on a thread of its own.
[ComImport, Guid("7991EEC9-7E89-4D85-8390-6C703CEC60C0"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IMMNotificationClient
{
    [PreserveSig] int OnDeviceStateChanged([MarshalAs(UnmanagedType.LPWStr)] string id, uint state);
    [PreserveSig] int OnDeviceAdded([MarshalAs(UnmanagedType.LPWStr)] string id);
    [PreserveSig] int OnDeviceRemoved([MarshalAs(UnmanagedType.LPWStr)] string id);
    [PreserveSig] int OnDefaultDeviceChanged(EDataFlow flow, ERole role, [MarshalAs(UnmanagedType.LPWStr)] string? id);
    [PreserveSig] int OnPropertyValueChanged([MarshalAs(UnmanagedType.LPWStr)] string id, PropertyKey key);
}

[ComImport, Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IAudioClient
{
    [PreserveSig] int Initialize(int shareMode, uint flags, long bufferDuration, long periodicity, ref WaveFormat format, IntPtr session);
    [PreserveSig] int GetBufferSize(out uint frames);
    [PreserveSig] int GetStreamLatency(out long latency);
    [PreserveSig] int GetCurrentPadding(out uint frames);
    [PreserveSig] int IsFormatSupported(int shareMode, ref WaveFormat format, out IntPtr closest);
    [PreserveSig] int GetMixFormat(out IntPtr format);
    [PreserveSig] int GetDevicePeriod(out long standard, out long minimum);
    [PreserveSig] int Start();
    [PreserveSig] int Stop();
    [PreserveSig] int Reset();
    [PreserveSig] int SetEventHandle(IntPtr handle);
    [PreserveSig] int GetService(ref Guid id, [MarshalAs(UnmanagedType.IUnknown)] out object service);
}

[ComImport, Guid("C8ADBD64-E71E-48A0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IAudioCaptureClient
{
    [PreserveSig] int GetBuffer(out IntPtr data, out uint frames, out uint flags, out ulong devicePosition, out ulong counter);
    [PreserveSig] int ReleaseBuffer(uint frames);
    [PreserveSig] int GetNextPacketSize(out uint frames);
}

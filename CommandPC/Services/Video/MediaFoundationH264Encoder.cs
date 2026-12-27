using System;
using System.Runtime.InteropServices;
using Microsoft.Extensions.Logging;

namespace Command.Services.Video
{
    /// <summary>
    /// Codificador H.264 Annex-B via Windows Media Foundation (IMFTransform),
    /// priorizando MFT de hardware (MFT_ENUM_FLAG_HARDWARE) com fallback automático para MFT de software.
    /// </summary>
    public sealed partial class MediaFoundationH264Encoder : IH264VideoEncoder
    {
        private readonly ILogger _logger;
        private IntPtr _transform;
        private IntPtr _codecApi;
        private bool _mfStarted;
        private bool _streamingStarted;
        private int _width;
        private int _height;
        private int _fps;
        private int _bitrateKbps;
        private byte[] _nv12Buffer = Array.Empty<byte>();
        private bool _disposed;

        public MediaFoundationH264Encoder(ILogger logger)
        {
            _logger = logger ?? throw new ArgumentNullException(nameof(logger));
        }

        public bool IsHardwareAccelerated { get; private set; }

        /// <summary>
        /// Verifica se o host Windows possui um codificador H.264 Media Foundation disponível (hardware ou software).
        /// </summary>
        public static bool ProbeAvailability(out bool hardwareAvailable)
        {
            hardwareAvailable = false;
            if (!OperatingSystem.IsWindows())
            {
                return false;
            }

            try
            {
                int hr = MfNative.MFStartup(MfNative.MF_VERSION, MfNative.MFSTARTUP_LITE);
                if (hr < 0)
                {
                    return false;
                }

                try
                {
                    if (HasEncoderMft(MfNative.MFT_ENUM_FLAG_HARDWARE | MfNative.MFT_ENUM_FLAG_SORTANDFILTER))
                    {
                        hardwareAvailable = true;
                        return true;
                    }

                    return HasEncoderMft(MfNative.MFT_ENUM_FLAG_SYNCMFT | MfNative.MFT_ENUM_FLAG_SORTANDFILTER);
                }
                finally
                {
                    MfNative.MFShutdown();
                }
            }
            catch (DllNotFoundException)
            {
                return false;
            }
            catch (EntryPointNotFoundException)
            {
                return false;
            }
            catch (COMException)
            {
                return false;
            }
        }

        public void Configure(int width, int height, int fps, int bitrateKbps)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (!OperatingSystem.IsWindows())
            {
                throw new PlatformNotSupportedException("Media Foundation H.264 encoder requer Windows.");
            }

            width = Math.Max(2, width & ~1);
            height = Math.Max(2, height & ~1);
            fps = Math.Clamp(fps, 1, H264StreamOptions.MaxFps);
            bitrateKbps = Math.Clamp(bitrateKbps, H264StreamOptions.MinBitrateKbps, H264StreamOptions.MaxBitrateKbps);

            ReleaseTransform();

            if (!_mfStarted)
            {
                int startHr = MfNative.MFStartup(MfNative.MF_VERSION, MfNative.MFSTARTUP_LITE);
                Marshal.ThrowExceptionForHR(startHr);
                _mfStarted = true;
            }

            if (TryActivateEncoderMft(MfNative.MFT_ENUM_FLAG_HARDWARE | MfNative.MFT_ENUM_FLAG_SORTANDFILTER, out _transform))
            {
                IsHardwareAccelerated = true;
            }
            else if (TryActivateEncoderMft(MfNative.MFT_ENUM_FLAG_SYNCMFT | MfNative.MFT_ENUM_FLAG_SORTANDFILTER, out _transform))
            {
                IsHardwareAccelerated = false;
            }
            else
            {
                throw new InvalidOperationException("Nenhum codificador Media Foundation H.264 (hardware ou software) disponível.");
            }

            _width = width;
            _height = height;
            _fps = fps;
            _bitrateKbps = bitrateKbps;

            Marshal.QueryInterface(_transform, ref MfNative.IID_ICodecAPI, out _codecApi);
            ConfigureLowLatencyCodecApi(fps, bitrateKbps);
            ConfigureMediaTypes(width, height, fps, bitrateKbps);

            Marshal.ThrowExceptionForHR(MfNative.ProcessMessage(_transform, MfNative.MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, IntPtr.Zero));
            Marshal.ThrowExceptionForHR(MfNative.ProcessMessage(_transform, MfNative.MFT_MESSAGE_NOTIFY_START_OF_STREAM, IntPtr.Zero));
            _streamingStarted = true;

            _logger.LogInformation(
                "Encoder Media Foundation H.264 iniciado ({Mode}): {Width}x{Height} @ {Fps} FPS, {Bitrate} kbps",
                IsHardwareAccelerated ? "hardware" : "software",
                _width,
                _height,
                _fps,
                _bitrateKbps);
        }

        public void UpdateRateControl(int fps, int bitrateKbps)
        {
            if (_disposed || _transform == IntPtr.Zero) return;

            _fps = Math.Clamp(fps, 1, H264StreamOptions.MaxFps);
            _bitrateKbps = Math.Clamp(bitrateKbps, H264StreamOptions.MinBitrateKbps, H264StreamOptions.MaxBitrateKbps);

            if (_codecApi != IntPtr.Zero)
            {
                TrySetCodecApiUInt32(MfNative.CODECAPI_AVEncCommonMeanBitRate, (uint)(_bitrateKbps * 1000));
                TrySetCodecApiUInt32(MfNative.CODECAPI_AVEncMPVGOPSize, (uint)Math.Max(15, _fps * 2));
            }
        }

        public void RequestKeyFrame()
        {
            if (_disposed || _codecApi == IntPtr.Zero) return;
            TrySetCodecApiUInt32(MfNative.CODECAPI_AVEncVideoForceKeyFrame, 1);
        }

        public H264EncodedFrame? Encode(RawVideoFrame frame)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (_transform == IntPtr.Zero || !_streamingStarted)
            {
                Configure(frame.Width, frame.Height, _fps > 0 ? _fps : 30, _bitrateKbps > 0 ? _bitrateKbps : 4500);
            }
            else if (frame.Width != _width || frame.Height != _height)
            {
                Configure(frame.Width, frame.Height, _fps, _bitrateKbps);
            }

            int nv12Size = _width * _height * 3 / 2;
            if (_nv12Buffer.Length < nv12Size)
            {
                _nv12Buffer = new byte[nv12Size];
            }

            ConvertBgraToNv12(frame.BgraPixels, frame.Stride, _width, _height, _nv12Buffer);

            IntPtr inputSample = IntPtr.Zero;
            IntPtr inputBuffer = IntPtr.Zero;
            try
            {
                Marshal.ThrowExceptionForHR(MfNative.MFCreateSample(out inputSample));
                Marshal.ThrowExceptionForHR(MfNative.MFCreateMemoryBuffer((uint)nv12Size, out inputBuffer));

                Marshal.ThrowExceptionForHR(MfNative.BufferLock(inputBuffer, out IntPtr destPtr, out _, out _));
                try
                {
                    Marshal.Copy(_nv12Buffer, 0, destPtr, nv12Size);
                }
                finally
                {
                    MfNative.BufferUnlock(inputBuffer);
                }

                Marshal.ThrowExceptionForHR(MfNative.BufferSetCurrentLength(inputBuffer, (uint)nv12Size));
                Marshal.ThrowExceptionForHR(MfNative.SampleAddBuffer(inputSample, inputBuffer));
                long hnsTime = frame.TimestampUs * 10L;
                long hnsDuration = 10_000_000L / Math.Max(1, _fps);
                MfNative.SampleSetSampleTime(inputSample, hnsTime);
                MfNative.SampleSetSampleDuration(inputSample, hnsDuration);

                int hr = MfNative.ProcessInput(_transform, 0, inputSample, 0);
                if (hr < 0 && hr != MfNative.MF_E_NOTACCEPTING)
                {
                    Marshal.ThrowExceptionForHR(hr);
                }
            }
            finally
            {
                if (inputBuffer != IntPtr.Zero) Marshal.Release(inputBuffer);
                if (inputSample != IntPtr.Zero) Marshal.Release(inputSample);
            }

            return DrainOutputSample(frame.TimestampUs);
        }

        private H264EncodedFrame? DrainOutputSample(long fallbackTimestampUs)
        {
            Marshal.ThrowExceptionForHR(MfNative.GetOutputStreamInfo(_transform, 0, out var streamInfo));
            bool mftProvidesSample = (streamInfo.dwFlags & MfNative.MFT_OUTPUT_STREAM_PROVIDES_SAMPLES) != 0;

            IntPtr outputSample = IntPtr.Zero;
            IntPtr outputBuffer = IntPtr.Zero;
            try
            {
                if (!mftProvidesSample)
                {
                    uint allocSize = Math.Max(streamInfo.cbSize, (uint)(_width * _height));
                    Marshal.ThrowExceptionForHR(MfNative.MFCreateSample(out outputSample));
                    Marshal.ThrowExceptionForHR(MfNative.MFCreateMemoryBuffer(allocSize, out outputBuffer));
                    Marshal.ThrowExceptionForHR(MfNative.SampleAddBuffer(outputSample, outputBuffer));
                }

                var outputDataBuffer = new MfNative.MFT_OUTPUT_DATA_BUFFER
                {
                    dwStreamID = 0,
                    pSample = outputSample,
                    dwStatus = 0,
                    pEvents = IntPtr.Zero
                };

                int hr = MfNative.ProcessOutput(_transform, 0, 1, ref outputDataBuffer, out _);
                if (outputDataBuffer.pEvents != IntPtr.Zero)
                {
                    Marshal.Release(outputDataBuffer.pEvents);
                }

                if (hr == MfNative.MF_E_TRANSFORM_NEED_MORE_INPUT)
                {
                    return null;
                }

                if (hr == MfNative.MF_E_TRANSFORM_STREAM_CHANGE)
                {
                    ConfigureOutputType(_width, _height, _fps, _bitrateKbps);
                    return null;
                }

                if (hr < 0)
                {
                    Marshal.ThrowExceptionForHR(hr);
                }

                IntPtr sampleToRead = outputDataBuffer.pSample;
                if (sampleToRead == IntPtr.Zero)
                {
                    return null;
                }

                try
                {
                    Marshal.ThrowExceptionForHR(MfNative.SampleConvertToContiguousBuffer(sampleToRead, out IntPtr contiguous));
                    try
                    {
                        Marshal.ThrowExceptionForHR(MfNative.BufferLock(contiguous, out IntPtr dataPtr, out _, out uint currentLen));
                        try
                        {
                            if (currentLen == 0)
                            {
                                return null;
                            }

                            var bytes = new byte[currentLen];
                            Marshal.Copy(dataPtr, bytes, 0, (int)currentLen);
                            var flags = H264PacketFraming.DetectFlags(bytes);
                            return new H264EncodedFrame(
                                AnnexBData: bytes,
                                IsKeyFrame: (flags & H264PacketFlags.KeyFrame) != 0,
                                IsConfig: (flags & H264PacketFlags.Config) != 0,
                                TimestampUs: fallbackTimestampUs,
                                Width: _width,
                                Height: _height);
                        }
                        finally
                        {
                            MfNative.BufferUnlock(contiguous);
                        }
                    }
                    finally
                    {
                        Marshal.Release(contiguous);
                    }
                }
                finally
                {
                    if (mftProvidesSample && sampleToRead != IntPtr.Zero)
                    {
                        Marshal.Release(sampleToRead);
                    }
                }
            }
            finally
            {
                if (outputBuffer != IntPtr.Zero) Marshal.Release(outputBuffer);
                if (outputSample != IntPtr.Zero) Marshal.Release(outputSample);
            }
        }

        private void ConfigureLowLatencyCodecApi(int fps, int bitrateKbps)
        {
            if (_codecApi == IntPtr.Zero) return;
            TrySetCodecApiBool(MfNative.CODECAPI_AVLowLatencyMode, true);
            TrySetCodecApiUInt32(MfNative.CODECAPI_AVEncCommonRateControlMode, MfNative.eAVEncCommonRateControlMode_CBR);
            TrySetCodecApiUInt32(MfNative.CODECAPI_AVEncCommonMeanBitRate, (uint)(bitrateKbps * 1000));
            TrySetCodecApiUInt32(MfNative.CODECAPI_AVEncMPVGOPSize, (uint)Math.Max(15, fps * 2));
        }

        private void ConfigureMediaTypes(int width, int height, int fps, int bitrateKbps)
        {
            ConfigureOutputType(width, height, fps, bitrateKbps);

            IntPtr inputType = IntPtr.Zero;
            try
            {
                Marshal.ThrowExceptionForHR(MfNative.MFCreateMediaType(out inputType));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetGUID(inputType, ref MfNative.MF_MT_MAJOR_TYPE, ref MfNative.MFMediaType_Video));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetGUID(inputType, ref MfNative.MF_MT_SUBTYPE, ref MfNative.MFVideoFormat_NV12));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetUINT32(inputType, ref MfNative.MF_MT_INTERLACE_MODE, MfNative.MFVideoInterlace_Progressive));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetUINT64(inputType, ref MfNative.MF_MT_FRAME_SIZE, PackUInt64((uint)width, (uint)height)));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetUINT64(inputType, ref MfNative.MF_MT_FRAME_RATE, PackUInt64((uint)fps, 1)));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetUINT64(inputType, ref MfNative.MF_MT_PIXEL_ASPECT_RATIO, PackUInt64(1, 1)));
                Marshal.ThrowExceptionForHR(MfNative.SetInputType(_transform, 0, inputType, 0));
            }
            finally
            {
                if (inputType != IntPtr.Zero) Marshal.Release(inputType);
            }
        }

        private void ConfigureOutputType(int width, int height, int fps, int bitrateKbps)
        {
            IntPtr outputType = IntPtr.Zero;
            try
            {
                Marshal.ThrowExceptionForHR(MfNative.MFCreateMediaType(out outputType));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetGUID(outputType, ref MfNative.MF_MT_MAJOR_TYPE, ref MfNative.MFMediaType_Video));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetGUID(outputType, ref MfNative.MF_MT_SUBTYPE, ref MfNative.MFVideoFormat_H264));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetUINT32(outputType, ref MfNative.MF_MT_AVG_BITRATE, (uint)(bitrateKbps * 1000)));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetUINT32(outputType, ref MfNative.MF_MT_INTERLACE_MODE, MfNative.MFVideoInterlace_Progressive));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetUINT32(outputType, ref MfNative.MF_MT_MPEG2_PROFILE, MfNative.eAVEncH264VProfile_Main));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetUINT64(outputType, ref MfNative.MF_MT_FRAME_SIZE, PackUInt64((uint)width, (uint)height)));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetUINT64(outputType, ref MfNative.MF_MT_FRAME_RATE, PackUInt64((uint)fps, 1)));
                Marshal.ThrowExceptionForHR(MfNative.AttributesSetUINT64(outputType, ref MfNative.MF_MT_PIXEL_ASPECT_RATIO, PackUInt64(1, 1)));
                Marshal.ThrowExceptionForHR(MfNative.SetOutputType(_transform, 0, outputType, 0));
            }
            finally
            {
                if (outputType != IntPtr.Zero) Marshal.Release(outputType);
            }
        }

        private void TrySetCodecApiUInt32(Guid apiGuid, uint value)
        {
            if (_codecApi == IntPtr.Zero) return;
            var variant = MfNative.PROPVARIANT.FromUInt32(value);
            MfNative.CodecApiSetValue(_codecApi, ref apiGuid, ref variant);
        }

        private void TrySetCodecApiBool(Guid apiGuid, bool value)
        {
            if (_codecApi == IntPtr.Zero) return;
            var variant = MfNative.PROPVARIANT.FromBool(value);
            MfNative.CodecApiSetValue(_codecApi, ref apiGuid, ref variant);
        }

        private static bool HasEncoderMft(uint flags)
        {
            var outputType = new MfNative.MFT_REGISTER_TYPE_INFO
            {
                guidMajorType = MfNative.MFMediaType_Video,
                guidSubtype = MfNative.MFVideoFormat_H264
            };

            int hr = MfNative.MFTEnumEx(
                MfNative.MFT_CATEGORY_VIDEO_ENCODER,
                flags,
                IntPtr.Zero,
                ref outputType,
                out IntPtr activatesPtr,
                out uint count);

            if (hr < 0 || activatesPtr == IntPtr.Zero)
            {
                return false;
            }

            try
            {
                for (int i = 0; i < count; i++)
                {
                    IntPtr activate = Marshal.ReadIntPtr(activatesPtr, i * IntPtr.Size);
                    if (activate != IntPtr.Zero)
                    {
                        Marshal.Release(activate);
                    }
                }
                return count > 0;
            }
            finally
            {
                Marshal.FreeCoTaskMem(activatesPtr);
            }
        }

        private static bool TryActivateEncoderMft(uint flags, out IntPtr transform)
        {
            transform = IntPtr.Zero;
            var outputType = new MfNative.MFT_REGISTER_TYPE_INFO
            {
                guidMajorType = MfNative.MFMediaType_Video,
                guidSubtype = MfNative.MFVideoFormat_H264
            };

            int hr = MfNative.MFTEnumEx(
                MfNative.MFT_CATEGORY_VIDEO_ENCODER,
                flags,
                IntPtr.Zero,
                ref outputType,
                out IntPtr activatesPtr,
                out uint count);

            if (hr < 0 || activatesPtr == IntPtr.Zero || count == 0)
            {
                if (activatesPtr != IntPtr.Zero) Marshal.FreeCoTaskMem(activatesPtr);
                return false;
            }

            try
            {
                for (int i = 0; i < count; i++)
                {
                    IntPtr activate = Marshal.ReadIntPtr(activatesPtr, i * IntPtr.Size);
                    if (activate == IntPtr.Zero) continue;
                    try
                    {
                        if (transform == IntPtr.Zero)
                        {
                            int actHr = MfNative.ActivateObject(activate, ref MfNative.IID_IMFTransform, out IntPtr candidate);
                            if (actHr >= 0 && candidate != IntPtr.Zero)
                            {
                                transform = candidate;
                            }
                        }
                    }
                    finally
                    {
                        Marshal.Release(activate);
                    }
                }

                return transform != IntPtr.Zero;
            }
            finally
            {
                Marshal.FreeCoTaskMem(activatesPtr);
            }
        }

        internal static void ConvertBgraToNv12(byte[] bgra, int stride, int width, int height, byte[] nv12)
        {
            int yPlaneSize = width * height;
            for (int y = 0; y < height; y++)
            {
                int rowOffset = y * stride;
                int yRowOffset = y * width;
                int uvRowOffset = yPlaneSize + ((y >> 1) * width);
                bool writeUvRow = (y & 1) == 0;

                for (int x = 0; x < width; x++)
                {
                    int px = rowOffset + (x * 4);
                    int b = bgra[px];
                    int g = bgra[px + 1];
                    int r = bgra[px + 2];

                    int yVal = ((66 * r + 129 * g + 25 * b + 128) >> 8) + 16;
                    nv12[yRowOffset + x] = (byte)Math.Clamp(yVal, 0, 255);

                    if (writeUvRow && (x & 1) == 0)
                    {
                        int uVal = ((-38 * r - 74 * g + 112 * b + 128) >> 8) + 128;
                        int vVal = ((112 * r - 94 * g - 18 * b + 128) >> 8) + 128;
                        nv12[uvRowOffset + x] = (byte)Math.Clamp(uVal, 0, 255);
                        nv12[uvRowOffset + x + 1] = (byte)Math.Clamp(vVal, 0, 255);
                    }
                }
            }
        }

        private static ulong PackUInt64(uint high, uint low) => ((ulong)high << 32) | low;

        private void ReleaseTransform()
        {
            if (_transform != IntPtr.Zero && _streamingStarted)
            {
                MfNative.ProcessMessage(_transform, MfNative.MFT_MESSAGE_NOTIFY_END_OF_STREAM, IntPtr.Zero);
                MfNative.ProcessMessage(_transform, MfNative.MFT_MESSAGE_NOTIFY_END_STREAMING, IntPtr.Zero);
                _streamingStarted = false;
            }

            if (_codecApi != IntPtr.Zero)
            {
                Marshal.Release(_codecApi);
                _codecApi = IntPtr.Zero;
            }

            if (_transform != IntPtr.Zero)
            {
                Marshal.Release(_transform);
                _transform = IntPtr.Zero;
            }
        }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            ReleaseTransform();
            if (_mfStarted)
            {
                MfNative.MFShutdown();
                _mfStarted = false;
            }
        }

        private static partial class MfNative
        {
            public const uint MF_VERSION = 0x00020070;
            public const uint MFSTARTUP_LITE = 1;
            public const uint MFT_ENUM_FLAG_SYNCMFT = 0x00000001;
            public const uint MFT_ENUM_FLAG_HARDWARE = 0x00000004;
            public const uint MFT_ENUM_FLAG_SORTANDFILTER = 0x00000040;
            public const uint MFT_OUTPUT_STREAM_PROVIDES_SAMPLES = 0x00000100;

            public const uint MFT_MESSAGE_NOTIFY_BEGIN_STREAMING = 0x10000000;
            public const uint MFT_MESSAGE_NOTIFY_END_STREAMING = 0x10000001;
            public const uint MFT_MESSAGE_NOTIFY_END_OF_STREAM = 0x10000002;
            public const uint MFT_MESSAGE_NOTIFY_START_OF_STREAM = 0x10000003;

            public const uint MFVideoInterlace_Progressive = 2;
            public const uint eAVEncH264VProfile_Main = 77;
            public const uint eAVEncCommonRateControlMode_CBR = 0;

            public const int MF_E_NOTACCEPTING = unchecked((int)0xC00D36B5);
            public const int MF_E_TRANSFORM_NEED_MORE_INPUT = unchecked((int)0xC00D6D72);
            public const int MF_E_TRANSFORM_STREAM_CHANGE = unchecked((int)0xC00D6D61);

            public static readonly Guid MFT_CATEGORY_VIDEO_ENCODER = new("f79eac7d-e545-4387-bdee-d647d7bde42a");
            public static Guid IID_IMFTransform = new("bf94c121-5b05-4e6f-8000-ba598961414d");
            public static Guid IID_ICodecAPI = new("901db4c7-31ce-41a2-85dc-8fa0bf41b8da");

            public static Guid MF_MT_MAJOR_TYPE = new("48eba18e-f8c9-4687-bf11-0a74c9f96a8f");
            public static Guid MF_MT_SUBTYPE = new("f7e34c9a-42e8-4714-b74b-cb29d72c35e5");
            public static Guid MF_MT_AVG_BITRATE = new("20332624-fb0d-4d9e-bd0d-cbf6786c102e");
            public static Guid MF_MT_INTERLACE_MODE = new("e2724bb8-e676-4806-b4b2-a8d6efb44ccd");
            public static Guid MF_MT_FRAME_SIZE = new("1652c33d-d6b2-4012-b834-72030849a37d");
            public static Guid MF_MT_FRAME_RATE = new("c459a2e8-3d2c-4e44-b132-fee5156c7bb0");
            public static Guid MF_MT_PIXEL_ASPECT_RATIO = new("c6376a1e-8d0a-4027-be45-6d9a0ad39bb6");
            public static Guid MF_MT_MPEG2_PROFILE = new("ad76a80b-2d5c-4e0b-b375-64e520137036");

            public static Guid MFMediaType_Video = new("73646976-0000-0010-8000-00aa00389b71");
            public static Guid MFVideoFormat_H264 = new("34363248-0000-0010-8000-00aa00389b71");
            public static Guid MFVideoFormat_NV12 = new("3231564E-0000-0010-8000-00aa00389b71");

            public static readonly Guid CODECAPI_AVLowLatencyMode = new("9c27891a-ed7a-40e1-88e8-b22727a024ee");
            public static readonly Guid CODECAPI_AVEncCommonRateControlMode = new("1c0608e9-370c-4710-8a58-cb6181c42423");
            public static readonly Guid CODECAPI_AVEncCommonMeanBitRate = new("f7222374-2144-4815-b550-a37f8e12ee52");
            public static readonly Guid CODECAPI_AVEncMPVGOPSize = new("95f31b26-95a4-41aa-9303-246a7fc6eef1");
            public static readonly Guid CODECAPI_AVEncVideoForceKeyFrame = new("398c1b98-8353-475a-9ef2-8f265d260345");

            [StructLayout(LayoutKind.Sequential)]
            public struct MFT_REGISTER_TYPE_INFO
            {
                public Guid guidMajorType;
                public Guid guidSubtype;
            }

            [StructLayout(LayoutKind.Sequential)]
            public struct MFT_OUTPUT_STREAM_INFO
            {
                public uint dwFlags;
                public uint cbSize;
                public uint cbAlignment;
            }

            [StructLayout(LayoutKind.Sequential)]
            public struct MFT_OUTPUT_DATA_BUFFER
            {
                public uint dwStreamID;
                public IntPtr pSample;
                public uint dwStatus;
                public IntPtr pEvents;
            }

            [StructLayout(LayoutKind.Explicit, Size = 24)]
            public struct PROPVARIANT
            {
                [FieldOffset(0)] public ushort vt;
                [FieldOffset(8)] public uint ulVal;
                [FieldOffset(8)] public short boolVal;

                public static PROPVARIANT FromUInt32(uint value) => new() { vt = 19 /* VT_UI4 */, ulVal = value };
                public static PROPVARIANT FromBool(bool value) => new() { vt = 11 /* VT_BOOL */, boolVal = value ? (short)-1 : (short)0 };
            }

            [LibraryImport("mfplat.dll")]
            public static partial int MFStartup(uint version, uint dwFlags);

            [LibraryImport("mfplat.dll")]
            public static partial int MFShutdown();

            [LibraryImport("mfplat.dll")]
            public static partial int MFTEnumEx(
                Guid guidCategory,
                uint flags,
                IntPtr pInputType,
                ref MFT_REGISTER_TYPE_INFO pOutputType,
                out IntPtr pppMFTActivate,
                out uint pnumMFTActivate);

            [LibraryImport("mfplat.dll")]
            public static partial int MFCreateMediaType(out IntPtr ppMFType);

            [LibraryImport("mfplat.dll")]
            public static partial int MFCreateSample(out IntPtr ppIMFSample);

            [LibraryImport("mfplat.dll")]
            public static partial int MFCreateMemoryBuffer(uint cbMaxLength, out IntPtr ppBuffer);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int ActivateObjectDelegate(IntPtr activate, ref Guid riid, out IntPtr ppv);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int AttributesSetUINT32Delegate(IntPtr attrs, ref Guid key, uint value);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int AttributesSetUINT64Delegate(IntPtr attrs, ref Guid key, ulong value);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int AttributesSetGUIDDelegate(IntPtr attrs, ref Guid key, ref Guid value);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int SetTypeDelegate(IntPtr mft, uint streamId, IntPtr type, uint flags);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int GetOutputStreamInfoDelegate(IntPtr mft, uint streamId, out MFT_OUTPUT_STREAM_INFO info);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int ProcessMessageDelegate(IntPtr mft, uint message, IntPtr param);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int ProcessInputDelegate(IntPtr mft, uint streamId, IntPtr sample, uint flags);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int ProcessOutputDelegate(IntPtr mft, uint flags, uint bufferCount, ref MFT_OUTPUT_DATA_BUFFER buffers, out uint status);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int CodecApiSetValueDelegate(IntPtr codecApi, ref Guid api, ref PROPVARIANT value);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int BufferLockDelegate(IntPtr buffer, out IntPtr ppbBuffer, out uint maxLen, out uint curLen);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int BufferUnlockDelegate(IntPtr buffer);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int BufferSetCurrentLengthDelegate(IntPtr buffer, uint len);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int SampleAddBufferDelegate(IntPtr sample, IntPtr buffer);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int SampleConvertToContiguousBufferDelegate(IntPtr sample, out IntPtr buffer);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int SampleSetLongDelegate(IntPtr sample, long value);

            private static T GetVTableDelegate<T>(IntPtr comObject, int slotIndex) where T : Delegate
            {
                IntPtr vtable = Marshal.ReadIntPtr(comObject);
                IntPtr fnPtr = Marshal.ReadIntPtr(vtable, slotIndex * IntPtr.Size);
                return Marshal.GetDelegateForFunctionPointer<T>(fnPtr);
            }

            // IMFActivate::ActivateObject is vtable slot 33 (IUnknown 3 + IMFAttributes 30)
            public static int ActivateObject(IntPtr activate, ref Guid riid, out IntPtr ppv)
                => GetVTableDelegate<ActivateObjectDelegate>(activate, 33)(activate, ref riid, out ppv);

            // IMFAttributes: SetUINT32 = 21, SetUINT64 = 22, SetGUID = 24
            public static int AttributesSetUINT32(IntPtr attrs, ref Guid key, uint value)
                => GetVTableDelegate<AttributesSetUINT32Delegate>(attrs, 21)(attrs, ref key, value);

            public static int AttributesSetUINT64(IntPtr attrs, ref Guid key, ulong value)
                => GetVTableDelegate<AttributesSetUINT64Delegate>(attrs, 22)(attrs, ref key, value);

            public static int AttributesSetGUID(IntPtr attrs, ref Guid key, ref Guid value)
                => GetVTableDelegate<AttributesSetGUIDDelegate>(attrs, 24)(attrs, ref key, ref value);

            // IMFTransform: GetOutputStreamInfo = 10, SetInputType = 15, SetOutputType = 16,
            // ProcessMessage = 23, ProcessInput = 24, ProcessOutput = 25
            public static int GetOutputStreamInfo(IntPtr mft, uint streamId, out MFT_OUTPUT_STREAM_INFO info)
                => GetVTableDelegate<GetOutputStreamInfoDelegate>(mft, 10)(mft, streamId, out info);

            public static int SetInputType(IntPtr mft, uint streamId, IntPtr type, uint flags)
                => GetVTableDelegate<SetTypeDelegate>(mft, 15)(mft, streamId, type, flags);

            public static int SetOutputType(IntPtr mft, uint streamId, IntPtr type, uint flags)
                => GetVTableDelegate<SetTypeDelegate>(mft, 16)(mft, streamId, type, flags);

            public static int ProcessMessage(IntPtr mft, uint message, IntPtr param)
                => GetVTableDelegate<ProcessMessageDelegate>(mft, 23)(mft, message, param);

            public static int ProcessInput(IntPtr mft, uint streamId, IntPtr sample, uint flags)
                => GetVTableDelegate<ProcessInputDelegate>(mft, 24)(mft, streamId, sample, flags);

            public static int ProcessOutput(IntPtr mft, uint flags, uint bufferCount, ref MFT_OUTPUT_DATA_BUFFER buffers, out uint status)
                => GetVTableDelegate<ProcessOutputDelegate>(mft, 25)(mft, flags, bufferCount, ref buffers, out status);

            // ICodecAPI::SetValue is vtable slot 8
            public static int CodecApiSetValue(IntPtr codecApi, ref Guid api, ref PROPVARIANT value)
                => GetVTableDelegate<CodecApiSetValueDelegate>(codecApi, 8)(codecApi, ref api, ref value);

            // IMFMediaBuffer: Lock = 3, Unlock = 4, SetCurrentLength = 6
            public static int BufferLock(IntPtr buffer, out IntPtr ptr, out uint maxLen, out uint curLen)
                => GetVTableDelegate<BufferLockDelegate>(buffer, 3)(buffer, out ptr, out maxLen, out curLen);

            public static int BufferUnlock(IntPtr buffer)
                => GetVTableDelegate<BufferUnlockDelegate>(buffer, 4)(buffer);

            public static int BufferSetCurrentLength(IntPtr buffer, uint len)
                => GetVTableDelegate<BufferSetCurrentLengthDelegate>(buffer, 6)(buffer, len);

            // IMFSample (IUnknown 3 + IMFAttributes 30): SetSampleTime = 36, SetSampleDuration = 38,
            // AddBuffer = 42, ConvertToContiguousBuffer = 46
            public static int SampleSetSampleTime(IntPtr sample, long hnsTime)
                => GetVTableDelegate<SampleSetLongDelegate>(sample, 36)(sample, hnsTime);

            public static int SampleSetSampleDuration(IntPtr sample, long hnsDuration)
                => GetVTableDelegate<SampleSetLongDelegate>(sample, 38)(sample, hnsDuration);

            public static int SampleAddBuffer(IntPtr sample, IntPtr buffer)
                => GetVTableDelegate<SampleAddBufferDelegate>(sample, 42)(sample, buffer);

            public static int SampleConvertToContiguousBuffer(IntPtr sample, out IntPtr buffer)
                => GetVTableDelegate<SampleConvertToContiguousBufferDelegate>(sample, 46)(sample, out buffer);
        }
    }
}

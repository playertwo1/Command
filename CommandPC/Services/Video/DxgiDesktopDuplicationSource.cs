using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Services.Video
{
    /// <summary>
    /// Fonte de captura de frames BGRA32 para o pipeline H.264 usando DXGI Desktop Duplication
    /// com resolução de monitor (displayId), verificação de sessão bloqueada/UAC via IDesktopCaptureProvider
    /// e fallback seguro para GDI quando DXGI não está disponível (ex.: sessão RDP ou driver sem duplicação).
    /// </summary>
    public sealed partial class DxgiDesktopDuplicationSource : IH264FrameCaptureSource
    {
        private readonly IDesktopCaptureProvider _captureProvider;
        private readonly ILogger _logger;
        private readonly Stopwatch _clock = Stopwatch.StartNew();

        private IntPtr _d3dDevice;
        private IntPtr _d3dContext;
        private IntPtr _duplication;
        private IntPtr _stagingTexture;
        private int _stagingWidth;
        private int _stagingHeight;
        private byte[] _frameBuffer = Array.Empty<byte>();
        private int[] _scaleXOffsets = Array.Empty<int>();
        private int _scaleLutSrcWidth;
        private int _scaleLutDstWidth;
        private string? _activeDisplayKey;
        private bool _dxgiDisabledForSession;
        private bool _disposed;

        public DxgiDesktopDuplicationSource(IDesktopCaptureProvider captureProvider, ILogger logger)
        {
            _captureProvider = captureProvider ?? throw new ArgumentNullException(nameof(captureProvider));
            _logger = logger ?? throw new ArgumentNullException(nameof(logger));
        }

        public Task<DesktopSessionState> CheckSessionStateAsync(CancellationToken cancellationToken)
        {
            return _captureProvider.CheckSessionStateAsync(cancellationToken);
        }

        public async Task<RawVideoFrame?> CaptureFrameAsync(
            string? displayId,
            int maxShortSide,
            int timeoutMs,
            CancellationToken cancellationToken)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            cancellationToken.ThrowIfCancellationRequested();

            if (OperatingSystem.IsWindows() && !_dxgiDisabledForSession)
            {
                try
                {
                    var dxgiFrame = TryCaptureDxgi(displayId, maxShortSide, timeoutMs);
                    if (dxgiFrame != null)
                    {
                        return dxgiFrame;
                    }
                }
                catch (COMException ex)
                {
                    _logger.LogDebug(ex, "DXGI Desktop Duplication indisponível ou perdido (0x{Hr:X8}); tentando fallback.", ex.HResult);
                    ReleaseDxgiResources();
                    if (ex.HResult == DxgiNative.E_ACCESSDENIED || ex.HResult == DxgiNative.DXGI_ERROR_UNSUPPORTED)
                    {
                        _dxgiDisabledForSession = true;
                    }
                }
            }

            return await CaptureViaProviderFallbackAsync(displayId, maxShortSide, cancellationToken).ConfigureAwait(false);
        }

        private RawVideoFrame? TryCaptureDxgi(string? displayId, int maxShortSide, int timeoutMs)
        {
            string normalizedKey = string.IsNullOrWhiteSpace(displayId) ? "__primary__" : displayId.Trim();
            if (_duplication == IntPtr.Zero || !string.Equals(_activeDisplayKey, normalizedKey, StringComparison.OrdinalIgnoreCase))
            {
                ReleaseDxgiResources();
                if (!InitializeDxgiDuplication(displayId))
                {
                    return null;
                }
                _activeDisplayKey = normalizedKey;
            }

            IntPtr desktopResource = IntPtr.Zero;
            int hr = DxgiNative.AcquireNextFrame(_duplication, (uint)Math.Clamp(timeoutMs, 1, 250), out _, out desktopResource);
            if (hr == DxgiNative.DXGI_ERROR_WAIT_TIMEOUT)
            {
                return null;
            }
            if (hr == DxgiNative.DXGI_ERROR_ACCESS_LOST)
            {
                ReleaseDxgiResources();
                return null;
            }
            if (hr < 0 || desktopResource == IntPtr.Zero)
            {
                Marshal.ThrowExceptionForHR(hr);
            }

            IntPtr frameTexture = IntPtr.Zero;
            try
            {
                hr = Marshal.QueryInterface(desktopResource, ref DxgiNative.IID_ID3D11Texture2D, out frameTexture);
                if (hr < 0 || frameTexture == IntPtr.Zero)
                {
                    Marshal.ThrowExceptionForHR(hr);
                }

                DxgiNative.GetTexture2DDesc(frameTexture, out var desc);
                if (desc.Width <= 0 || desc.Height <= 0)
                {
                    return null;
                }

                EnsureStagingTexture(desc);
                DxgiNative.CopyResource(_d3dContext, _stagingTexture, frameTexture);

                hr = DxgiNative.Map(_d3dContext, _stagingTexture, 0, DxgiNative.D3D11_MAP_READ, 0, out var mapped);
                if (hr < 0)
                {
                    Marshal.ThrowExceptionForHR(hr);
                }

                try
                {
                    return CopyAndScaleBgra(mapped.pData, (int)mapped.RowPitch, (int)desc.Width, (int)desc.Height, maxShortSide);
                }
                finally
                {
                    DxgiNative.Unmap(_d3dContext, _stagingTexture, 0);
                }
            }
            finally
            {
                if (frameTexture != IntPtr.Zero)
                {
                    Marshal.Release(frameTexture);
                }
                if (desktopResource != IntPtr.Zero)
                {
                    Marshal.Release(desktopResource);
                }
                DxgiNative.ReleaseFrame(_duplication);
            }
        }

        private bool InitializeDxgiDuplication(string? displayId)
        {
            var displays = _captureProvider.GetDisplays();
            DisplayInfo? targetDisplay = ResolveDisplayInfo(displays, displayId);

            uint[] featureLevels = { 0xb100, 0xb000 }; // D3D_FEATURE_LEVEL_11_1, 11_0
            int hr = DxgiNative.D3D11CreateDevice(
                IntPtr.Zero,
                DxgiNative.D3D_DRIVER_TYPE_HARDWARE,
                IntPtr.Zero,
                DxgiNative.D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                featureLevels,
                (uint)featureLevels.Length,
                DxgiNative.D3D11_SDK_VERSION,
                out _d3dDevice,
                out _,
                out _d3dContext);

            if (hr < 0 || _d3dDevice == IntPtr.Zero || _d3dContext == IntPtr.Zero)
            {
                ReleaseDxgiResources();
                return false;
            }

            IntPtr dxgiDevice = IntPtr.Zero;
            IntPtr dxgiAdapter = IntPtr.Zero;
            IntPtr selectedOutput = IntPtr.Zero;
            IntPtr output1 = IntPtr.Zero;

            try
            {
                hr = Marshal.QueryInterface(_d3dDevice, ref DxgiNative.IID_IDXGIDevice, out dxgiDevice);
                if (hr < 0) return false;

                hr = DxgiNative.GetAdapter(dxgiDevice, out dxgiAdapter);
                if (hr < 0 || dxgiAdapter == IntPtr.Zero) return false;

                uint outputIndex = 0;
                IntPtr fallbackOutput = IntPtr.Zero;
                while (DxgiNative.EnumOutputs(dxgiAdapter, outputIndex, out IntPtr candidate) == 0 && candidate != IntPtr.Zero)
                {
                    if (DxgiNative.GetOutputDesc(candidate, out var outputDesc) == 0)
                    {
                        string normalized = DisplayTopologyCache.NormalizeDisplayId(outputDesc.DeviceName, (int)outputIndex + 1);
                        if (targetDisplay != null &&
                            (string.Equals(normalized, targetDisplay.Id, StringComparison.OrdinalIgnoreCase) ||
                             (outputDesc.DesktopCoordinates.Left == targetDisplay.X &&
                              outputDesc.DesktopCoordinates.Top == targetDisplay.Y)))
                        {
                            selectedOutput = candidate;
                            break;
                        }
                    }

                    if (fallbackOutput == IntPtr.Zero)
                    {
                        fallbackOutput = candidate;
                    }
                    else
                    {
                        Marshal.Release(candidate);
                    }
                    outputIndex++;
                }

                if (selectedOutput == IntPtr.Zero)
                {
                    selectedOutput = fallbackOutput;
                }
                else if (fallbackOutput != IntPtr.Zero)
                {
                    Marshal.Release(fallbackOutput);
                }

                if (selectedOutput == IntPtr.Zero)
                {
                    return false;
                }

                hr = Marshal.QueryInterface(selectedOutput, ref DxgiNative.IID_IDXGIOutput1, out output1);
                if (hr < 0 || output1 == IntPtr.Zero) return false;

                hr = DxgiNative.DuplicateOutput(output1, _d3dDevice, out _duplication);
                if (hr < 0 || _duplication == IntPtr.Zero)
                {
                    return false;
                }

                return true;
            }
            finally
            {
                if (output1 != IntPtr.Zero) Marshal.Release(output1);
                if (selectedOutput != IntPtr.Zero) Marshal.Release(selectedOutput);
                if (dxgiAdapter != IntPtr.Zero) Marshal.Release(dxgiAdapter);
                if (dxgiDevice != IntPtr.Zero) Marshal.Release(dxgiDevice);
                if (_duplication == IntPtr.Zero)
                {
                    ReleaseDxgiResources();
                }
            }
        }

        private void EnsureStagingTexture(DxgiNative.D3D11_TEXTURE2D_DESC sourceDesc)
        {
            if (_stagingTexture != IntPtr.Zero &&
                _stagingWidth == (int)sourceDesc.Width &&
                _stagingHeight == (int)sourceDesc.Height)
            {
                return;
            }

            if (_stagingTexture != IntPtr.Zero)
            {
                Marshal.Release(_stagingTexture);
                _stagingTexture = IntPtr.Zero;
            }

            var stagingDesc = new DxgiNative.D3D11_TEXTURE2D_DESC
            {
                Width = sourceDesc.Width,
                Height = sourceDesc.Height,
                MipLevels = 1,
                ArraySize = 1,
                Format = sourceDesc.Format,
                SampleDescCount = 1,
                SampleDescQuality = 0,
                Usage = DxgiNative.D3D11_USAGE_STAGING,
                BindFlags = 0,
                CPUAccessFlags = DxgiNative.D3D11_CPU_ACCESS_READ,
                MiscFlags = 0
            };

            int hr = DxgiNative.CreateTexture2D(_d3dDevice, ref stagingDesc, IntPtr.Zero, out _stagingTexture);
            if (hr < 0)
            {
                Marshal.ThrowExceptionForHR(hr);
            }

            _stagingWidth = (int)sourceDesc.Width;
            _stagingHeight = (int)sourceDesc.Height;
        }

        internal unsafe RawVideoFrame CopyAndScaleBgra(IntPtr srcPtr, int srcRowPitch, int srcWidth, int srcHeight, int maxShortSide)
        {
            int dstWidth = srcWidth;
            int dstHeight = srcHeight;
            if (maxShortSide > 0)
            {
                var scaled = WindowsDesktopCaptureProvider.PreviewSize(srcWidth, srcHeight, 1.0, maxShortSide);
                dstWidth = scaled.Width;
                dstHeight = scaled.Height;
            }

            // H.264 NV12 requer dimensões pares.
            dstWidth = Math.Max(2, dstWidth & ~1);
            dstHeight = Math.Max(2, dstHeight & ~1);

            int dstStride = dstWidth * 4;
            int requiredBytes = dstStride * dstHeight;
            byte[] dst = EnsureFrameBuffer(requiredBytes);

            byte* srcBase = (byte*)srcPtr;
            fixed (byte* dstBase = dst)
            {
                if (dstWidth == srcWidth && dstHeight == srcHeight)
                {
                    if (srcRowPitch == dstStride)
                    {
                        Buffer.MemoryCopy(srcBase, dstBase, requiredBytes, requiredBytes);
                    }
                    else
                    {
                        for (int y = 0; y < dstHeight; y++)
                        {
                            Buffer.MemoryCopy(srcBase + ((long)y * srcRowPitch), dstBase + ((long)y * dstStride), dstStride, dstStride);
                        }
                    }
                }
                else
                {
                    // Downscale rápido nearest/box por linha com LUT pré-computada sem alocação por frame.
                    int[] xOffsets = EnsureScaleXOffsets(srcWidth, dstWidth);
                    fixed (int* xLut = xOffsets)
                    {
                        for (int y = 0; y < dstHeight; y++)
                        {
                            int srcY = (int)((long)y * srcHeight / dstHeight);
                            byte* srcRow = srcBase + ((long)srcY * srcRowPitch);
                            uint* dstRow = (uint*)(dstBase + ((long)y * dstStride));
                            for (int x = 0; x < dstWidth; x++)
                            {
                                dstRow[x] = (*(uint*)(srcRow + xLut[x])) | 0xFF000000u;
                            }
                        }
                    }
                }
            }

            long timestampUs = (long)(_clock.Elapsed.TotalMilliseconds * 1000.0);
            return new RawVideoFrame(dst, dstWidth, dstHeight, dstStride, timestampUs);
        }

        private byte[] EnsureFrameBuffer(int requiredBytes)
        {
            if (_frameBuffer.Length < requiredBytes)
            {
                _frameBuffer = new byte[requiredBytes];
            }
            return _frameBuffer;
        }

        private int[] EnsureScaleXOffsets(int srcWidth, int dstWidth)
        {
            if (_scaleLutSrcWidth != srcWidth || _scaleLutDstWidth != dstWidth || _scaleXOffsets.Length < dstWidth)
            {
                var lut = _scaleXOffsets.Length >= dstWidth ? _scaleXOffsets : new int[dstWidth];
                for (int x = 0; x < dstWidth; x++)
                {
                    lut[x] = (int)((long)x * srcWidth / dstWidth) * 4;
                }
                _scaleXOffsets = lut;
                _scaleLutSrcWidth = srcWidth;
                _scaleLutDstWidth = dstWidth;
            }
            return _scaleXOffsets;
        }

        private async Task<RawVideoFrame?> CaptureViaProviderFallbackAsync(
            string? displayId,
            int maxShortSide,
            CancellationToken cancellationToken)
        {
            byte[] jpeg = string.IsNullOrWhiteSpace(displayId)
                ? await _captureProvider.CapturePreviewAsync(1.0, 90, maxShortSide, cancellationToken).ConfigureAwait(false)
                : await _captureProvider.CapturePreviewAsync(1.0, 90, maxShortSide, displayId, cancellationToken).ConfigureAwait(false);

            if (jpeg.Length == 0 || !OperatingSystem.IsWindows())
            {
                return null;
            }

            using var ms = new MemoryStream(jpeg);
            using var bmp = new Bitmap(ms);
            int width = Math.Max(2, bmp.Width & ~1);
            int height = Math.Max(2, bmp.Height & ~1);
            var rect = new Rectangle(0, 0, width, height);
            var data = bmp.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            try
            {
                int stride = width * 4;
                var buffer = EnsureFrameBuffer(stride * height);
                for (int y = 0; y < height; y++)
                {
                    Marshal.Copy(IntPtr.Add(data.Scan0, y * data.Stride), buffer, y * stride, stride);
                }

                long timestampUs = (long)(_clock.Elapsed.TotalMilliseconds * 1000.0);
                return new RawVideoFrame(buffer, width, height, stride, timestampUs);
            }
            finally
            {
                bmp.UnlockBits(data);
            }
        }

        private static DisplayInfo? ResolveDisplayInfo(System.Collections.Generic.IReadOnlyList<DisplayInfo> displays, string? displayId)
        {
            if (displays.Count == 0)
            {
                return null;
            }

            if (!string.IsNullOrWhiteSpace(displayId))
            {
                string trimmed = displayId.Trim();
                for (int i = 0; i < displays.Count; i++)
                {
                    if (string.Equals(displays[i].Id, trimmed, StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(displays[i].Index.ToString(System.Globalization.CultureInfo.InvariantCulture), trimmed, StringComparison.Ordinal))
                    {
                        return displays[i];
                    }
                }
            }

            for (int i = 0; i < displays.Count; i++)
            {
                if (displays[i].IsPrimary)
                {
                    return displays[i];
                }
            }

            return displays[0];
        }

        private void ReleaseDxgiResources()
        {
            if (_stagingTexture != IntPtr.Zero)
            {
                Marshal.Release(_stagingTexture);
                _stagingTexture = IntPtr.Zero;
            }
            _stagingWidth = 0;
            _stagingHeight = 0;

            if (_duplication != IntPtr.Zero)
            {
                Marshal.Release(_duplication);
                _duplication = IntPtr.Zero;
            }

            if (_d3dContext != IntPtr.Zero)
            {
                Marshal.Release(_d3dContext);
                _d3dContext = IntPtr.Zero;
            }

            if (_d3dDevice != IntPtr.Zero)
            {
                Marshal.Release(_d3dDevice);
                _d3dDevice = IntPtr.Zero;
            }

            _activeDisplayKey = null;
        }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            ReleaseDxgiResources();
        }

        private static partial class DxgiNative
        {
            public const int D3D_DRIVER_TYPE_HARDWARE = 1;
            public const uint D3D11_CREATE_DEVICE_BGRA_SUPPORT = 0x20;
            public const uint D3D11_SDK_VERSION = 7;
            public const uint D3D11_USAGE_STAGING = 3;
            public const uint D3D11_CPU_ACCESS_READ = 0x20000;
            public const uint D3D11_MAP_READ = 1;

            public const int E_ACCESSDENIED = unchecked((int)0x80070005);
            public const int DXGI_ERROR_WAIT_TIMEOUT = unchecked((int)0x887A0027);
            public const int DXGI_ERROR_ACCESS_LOST = unchecked((int)0x887A0026);
            public const int DXGI_ERROR_UNSUPPORTED = unchecked((int)0x887A0004);

            public static Guid IID_IDXGIDevice = new("54ec77fa-1377-44e6-8c32-88fd5f44c84c");
            public static Guid IID_IDXGIOutput1 = new("00cddea8-939b-4b83-a340-a685226666cc");
            public static Guid IID_ID3D11Texture2D = new("6f15aaf2-d208-4e89-9ab4-489535d34f9c");

            [StructLayout(LayoutKind.Sequential)]
            public struct RECT
            {
                public int Left;
                public int Top;
                public int Right;
                public int Bottom;
            }

            [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
            public struct DXGI_OUTPUT_DESC
            {
                [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
                public string DeviceName;
                public RECT DesktopCoordinates;
                public int AttachedToDesktop;
                public int Rotation;
                public IntPtr Monitor;
            }

            [StructLayout(LayoutKind.Sequential)]
            public struct DXGI_OUTDUPL_FRAME_INFO
            {
                public long LastPresentTime;
                public long LastMouseUpdateTime;
                public uint AccumulatedFrames;
                public int RectsCoalesced;
                public int ProtectedContentMaskedOut;
                public int PointerPosX;
                public int PointerPosY;
                public int PointerVisible;
                public uint TotalMetadataBufferSize;
                public uint PointerShapeBufferSize;
            }

            [StructLayout(LayoutKind.Sequential)]
            public struct D3D11_TEXTURE2D_DESC
            {
                public uint Width;
                public uint Height;
                public uint MipLevels;
                public uint ArraySize;
                public uint Format;
                public uint SampleDescCount;
                public uint SampleDescQuality;
                public uint Usage;
                public uint BindFlags;
                public uint CPUAccessFlags;
                public uint MiscFlags;
            }

            [StructLayout(LayoutKind.Sequential)]
            public struct D3D11_MAPPED_SUBRESOURCE
            {
                public IntPtr pData;
                public uint RowPitch;
                public uint DepthPitch;
            }

            [LibraryImport("d3d11.dll")]
            public static partial int D3D11CreateDevice(
                IntPtr pAdapter,
                int driverType,
                IntPtr software,
                uint flags,
                [In] uint[] pFeatureLevels,
                uint featureLevels,
                uint sdkVersion,
                out IntPtr ppDevice,
                out uint pFeatureLevel,
                out IntPtr ppImmediateContext);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int GetAdapterDelegate(IntPtr dxgiDevice, out IntPtr adapter);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int EnumOutputsDelegate(IntPtr adapter, uint outputIndex, out IntPtr output);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int GetOutputDescDelegate(IntPtr output, out DXGI_OUTPUT_DESC desc);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int DuplicateOutputDelegate(IntPtr output1, IntPtr device, out IntPtr duplication);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int AcquireNextFrameDelegate(IntPtr duplication, uint timeoutInMs, out DXGI_OUTDUPL_FRAME_INFO frameInfo, out IntPtr desktopResource);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int ReleaseFrameDelegate(IntPtr duplication);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate void GetTexture2DDescDelegate(IntPtr texture, out D3D11_TEXTURE2D_DESC desc);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int CreateTexture2DDelegate(IntPtr device, ref D3D11_TEXTURE2D_DESC desc, IntPtr initialData, out IntPtr texture);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate void CopyResourceDelegate(IntPtr context, IntPtr dstResource, IntPtr srcResource);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate int MapDelegate(IntPtr context, IntPtr resource, uint subresource, uint mapType, uint mapFlags, out D3D11_MAPPED_SUBRESOURCE mapped);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate void UnmapDelegate(IntPtr context, IntPtr resource, uint subresource);

            private static T GetVTableDelegate<T>(IntPtr comObject, int slotIndex) where T : Delegate
            {
                IntPtr vtable = Marshal.ReadIntPtr(comObject);
                IntPtr fnPtr = Marshal.ReadIntPtr(vtable, slotIndex * IntPtr.Size);
                return Marshal.GetDelegateForFunctionPointer<T>(fnPtr);
            }

            // IDXGIDevice::GetAdapter is vtable slot 7
            public static int GetAdapter(IntPtr dxgiDevice, out IntPtr adapter)
                => GetVTableDelegate<GetAdapterDelegate>(dxgiDevice, 7)(dxgiDevice, out adapter);

            // IDXGIAdapter::EnumOutputs is vtable slot 7
            public static int EnumOutputs(IntPtr adapter, uint index, out IntPtr output)
                => GetVTableDelegate<EnumOutputsDelegate>(adapter, 7)(adapter, index, out output);

            // IDXGIOutput::GetDesc is vtable slot 7
            public static int GetOutputDesc(IntPtr output, out DXGI_OUTPUT_DESC desc)
                => GetVTableDelegate<GetOutputDescDelegate>(output, 7)(output, out desc);

            // IDXGIOutput1::DuplicateOutput is vtable slot 22
            public static int DuplicateOutput(IntPtr output1, IntPtr device, out IntPtr duplication)
                => GetVTableDelegate<DuplicateOutputDelegate>(output1, 22)(output1, device, out duplication);

            // IDXGIOutputDuplication::AcquireNextFrame is vtable slot 8
            public static int AcquireNextFrame(IntPtr duplication, uint timeoutMs, out DXGI_OUTDUPL_FRAME_INFO info, out IntPtr resource)
                => GetVTableDelegate<AcquireNextFrameDelegate>(duplication, 8)(duplication, timeoutMs, out info, out resource);

            // IDXGIOutputDuplication::ReleaseFrame is vtable slot 14
            public static int ReleaseFrame(IntPtr duplication)
                => GetVTableDelegate<ReleaseFrameDelegate>(duplication, 14)(duplication);

            // ID3D11Texture2D::GetDesc is vtable slot 10
            public static void GetTexture2DDesc(IntPtr texture, out D3D11_TEXTURE2D_DESC desc)
                => GetVTableDelegate<GetTexture2DDescDelegate>(texture, 10)(texture, out desc);

            // ID3D11Device::CreateTexture2D is vtable slot 5
            public static int CreateTexture2D(IntPtr device, ref D3D11_TEXTURE2D_DESC desc, IntPtr initialData, out IntPtr texture)
                => GetVTableDelegate<CreateTexture2DDelegate>(device, 5)(device, ref desc, initialData, out texture);

            // ID3D11DeviceContext::CopyResource is vtable slot 47
            public static void CopyResource(IntPtr context, IntPtr dst, IntPtr src)
                => GetVTableDelegate<CopyResourceDelegate>(context, 47)(context, dst, src);

            // ID3D11DeviceContext::Map is vtable slot 14
            public static int Map(IntPtr context, IntPtr resource, uint subresource, uint mapType, uint mapFlags, out D3D11_MAPPED_SUBRESOURCE mapped)
                => GetVTableDelegate<MapDelegate>(context, 14)(context, resource, subresource, mapType, mapFlags, out mapped);

            // ID3D11DeviceContext::Unmap is vtable slot 15
            public static void Unmap(IntPtr context, IntPtr resource, uint subresource)
                => GetVTableDelegate<UnmapDelegate>(context, 15)(context, resource, subresource);
        }
    }
}

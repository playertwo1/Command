using System;
using System.Buffers;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Command.Lib.Input;
using Command.Models;
using Command.Services;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public class WindowsDesktopCaptureProviderTests
    {
        [Fact]
        public async Task WorkerThread_IsLazilyStarted_AndReusedAcrossPreviewAndPrimaryCaptures()
        {
            var backend = new FakeCaptureBackend();
            using var provider = new WindowsDesktopCaptureProvider(backend);

            // Não inicia thread na construção nem em CheckSessionState síncrono.
            Assert.False(provider.IsWorkerAlive);
            Assert.Null(provider.WorkerThreadId);
            Assert.Equal(DesktopSessionState.Ready, provider.CheckSessionState());
            Assert.False(provider.IsWorkerAlive);

            int callerThreadId = Environment.CurrentManagedThreadId;

            for (int i = 0; i < 10; i++)
            {
                byte[] preview = await provider.CapturePreviewAsync(1.0, 70, 720);
                Assert.NotEmpty(preview);
            }

            byte[] syncPreview = provider.CapturePreview(0.67, 70, 720);
            Assert.NotEmpty(syncPreview);

            byte[] primary = provider.CapturePrimaryScreen(out int width, out int height);
            Assert.NotEmpty(primary);
            Assert.Equal(1920, width);
            Assert.Equal(1080, height);

            Assert.True(provider.IsWorkerAlive);
            Assert.NotNull(provider.WorkerThreadId);

            var distinctThreads = backend.CaptureThreadIds.Distinct().ToArray();
            Assert.Single(distinctThreads);
            Assert.Equal(provider.WorkerThreadId!.Value, distinctThreads[0]);
            Assert.NotEqual(callerThreadId, distinctThreads[0]);
            Assert.All(backend.CaptureThreadIsBackground, Assert.True);
            Assert.All(backend.CaptureThreadIsThreadPool, isPool => Assert.False(isPool));
            Assert.Equal(12, backend.CaptureThreadIds.Count);
        }

        [Fact]
        public async Task DesktopHandleLifecycle_ClosesPreviousHandleOnlyAfterRebind_AndReleasesOnDispose()
        {
            var backend = new FakeCaptureBackend();
            var provider = new WindowsDesktopCaptureProvider(backend);

            for (int i = 0; i < 5; i++)
            {
                await provider.CapturePreviewAsync(1.0, 70, 720);
            }

            // Apenas o handle do último frame permanece aberto enquanto o worker está vivo.
            Assert.Equal(0, backend.BusyCloseViolations);
            Assert.Equal(0, backend.InitialDesktopCloseViolations);
            Assert.Equal(1, backend.OpenHandleCount);

            provider.Dispose();

            Assert.False(provider.IsWorkerAlive);
            Assert.Equal(0, backend.BusyCloseViolations);
            Assert.Equal(0, backend.InitialDesktopCloseViolations);
            Assert.Equal(0, backend.OpenHandleCount);
            Assert.Equal(backend.InitialDesktopHandle, backend.CurrentBoundDesktop);
        }

        [Fact]
        public async Task DesktopTransitions_AcrossLockedSecureAndNotInteractive_ReleaseHandleAndRecoverAutomatically()
        {
            var backend = new FakeCaptureBackend();
            using var provider = new WindowsDesktopCaptureProvider(backend);

            // 1. Estado Ready: captura normal e retém handle do desktop.
            byte[] frame1 = await provider.CapturePreviewAsync(1.0, 70, 720);
            Assert.NotEmpty(frame1);
            int workerId = provider.WorkerThreadId!.Value;
            Assert.Equal(1, backend.OpenHandleCount);

            // 2. Transição para SessionLocked (OpenInputDesktop retorna ERROR_ACCESS_DENIED = 5).
            backend.SessionState = DesktopSessionState.SessionLocked;
            backend.OpenDesktopError = 5;
            var lockEx = await Assert.ThrowsAsync<InvalidOperationException>(
                () => provider.CapturePreviewAsync(1.0, 70, 720));
            Assert.Contains("SESSION_LOCKED", lockEx.Message);
            Assert.Equal(0, backend.OpenHandleCount);
            Assert.Equal(backend.InitialDesktopHandle, backend.CurrentBoundDesktop);

            // 3. Transições SecureDesktop e NotInteractive via CheckSessionStateAsync.
            backend.SessionState = DesktopSessionState.SecureDesktop;
            Assert.Equal(DesktopSessionState.SecureDesktop, await provider.CheckSessionStateAsync());
            Assert.Equal(0, backend.OpenHandleCount);

            backend.SessionState = DesktopSessionState.NotInteractive;
            Assert.Equal(DesktopSessionState.NotInteractive, await provider.CheckSessionStateAsync());
            Assert.Equal(0, backend.OpenHandleCount);

            // 4. Retorno para Ready: recupera automaticamente na mesma thread worker.
            backend.SessionState = DesktopSessionState.Ready;
            backend.OpenDesktopError = 0;
            Assert.Equal(DesktopSessionState.Ready, await provider.CheckSessionStateAsync());
            byte[] frame2 = await provider.CapturePreviewAsync(1.0, 70, 720);
            Assert.NotEmpty(frame2);

            Assert.Equal(workerId, provider.WorkerThreadId);
            Assert.Equal(0, backend.BusyCloseViolations);
            Assert.Equal(1, backend.OpenHandleCount);
        }

        [Fact]
        public async Task CapturePreviewAsync_CancellationWhileQueuedOrInFlight_UnblocksPromptlyAndWorkerContinues()
        {
            using var firstEntered = new ManualResetEventSlim(false);
            using var releaseFirst = new ManualResetEventSlim(false);
            int callIndex = 0;

            var backend = new FakeCaptureBackend
            {
                OnCapture = () =>
                {
                    if (Interlocked.Increment(ref callIndex) == 1)
                    {
                        firstEntered.Set();
                        releaseFirst.Wait(TimeSpan.FromSeconds(5));
                    }
                }
            };

            using var provider = new WindowsDesktopCaptureProvider(backend);

            var firstTask = provider.CapturePreviewAsync(1.0, 70, 720);
            Assert.True(firstEntered.Wait(TimeSpan.FromSeconds(2)));

            using var cts = new CancellationTokenSource();
            var secondTask = provider.CapturePreviewAsync(1.0, 70, 720, cts.Token);

            // Cancela a segunda captura enquanto a primeira ainda está em andamento.
            cts.Cancel();
            await Assert.ThrowsAnyAsync<OperationCanceledException>(
                () => secondTask.WaitAsync(TimeSpan.FromSeconds(2)));

            // Libera a primeira e confirma que a terceira captura executa normalmente na mesma thread.
            releaseFirst.Set();
            Assert.NotEmpty(await firstTask.WaitAsync(TimeSpan.FromSeconds(2)));
            Assert.NotEmpty(await provider.CapturePreviewAsync(1.0, 70, 720).WaitAsync(TimeSpan.FromSeconds(2)));

            Assert.Equal(2, callIndex);
            Assert.Single(backend.CaptureThreadIds.Distinct());
        }

        [Fact]
        public async Task CapturePreviewAsync_ContinuationDoesNotRunOnCaptureWorkerThread()
        {
            var backend = new FakeCaptureBackend();
            using var provider = new WindowsDesktopCaptureProvider(backend);

            await provider.CapturePreviewAsync(1.0, 70, 720);
            int continuationThreadId = Environment.CurrentManagedThreadId;

            Assert.NotNull(provider.WorkerThreadId);
            Assert.NotEqual(provider.WorkerThreadId!.Value, continuationThreadId);
        }

        [Fact]
        public async Task Dispose_TerminatesWorkerThreadCleanly_IsIdempotent_AndRejectsSubsequentCalls()
        {
            var backend = new FakeCaptureBackend();
            var provider = new WindowsDesktopCaptureProvider(backend);

            await provider.CapturePreviewAsync(1.0, 70, 720);
            Assert.True(provider.IsWorkerAlive);

            provider.Dispose();
            provider.Dispose(); // Idempotente

            Assert.False(provider.IsWorkerAlive);
            Assert.Equal(0, backend.OpenHandleCount);

            Assert.Throws<ObjectDisposedException>(() => provider.CheckSessionState());
            Assert.Throws<ObjectDisposedException>(() => provider.CapturePreview(1.0, 70, 720));
            Assert.Throws<ObjectDisposedException>(() => provider.CapturePrimaryScreen(out _, out _));
            await Assert.ThrowsAsync<ObjectDisposedException>(() => provider.CheckSessionStateAsync());
            await Assert.ThrowsAsync<ObjectDisposedException>(() => provider.CapturePreviewAsync(1.0, 70, 720));
        }

        [Fact]
        public void ServiceProviderDispose_DisposesRegisteredSingletonProvider()
        {
            var services = new ServiceCollection();
            services.AddSingleton<IDesktopCaptureProvider, WindowsDesktopCaptureProvider>();

            IDesktopCaptureProvider provider;
            using (var sp = services.BuildServiceProvider())
            {
                provider = sp.GetRequiredService<IDesktopCaptureProvider>();
                Assert.IsType<WindowsDesktopCaptureProvider>(provider);
            }

            Assert.Throws<ObjectDisposedException>(() => provider.CheckSessionState());
        }

        [Fact]
        public async Task MultiMonitor_GetDisplaysAndCaptureDisplay_SelectsRequestedOrFallsBackToPrimary()
        {
            var primary = new DisplayDescriptor(
                new DisplayInfo { Id = "DISPLAY1", Index = 1, Name = "Monitor 1", IsPrimary = true, X = 0, Y = 0, Width = 1920, Height = 1080 },
                new Rectangle(0, 0, 1920, 1080),
                new Rectangle(0, 0, 1920, 1080));
            var secondary = new DisplayDescriptor(
                new DisplayInfo { Id = "DISPLAY2", Index = 2, Name = "Monitor 2", IsPrimary = false, X = -2560, Y = 0, Width = 2560, Height = 1440 },
                new Rectangle(-2048, 0, 2048, 1152),
                new Rectangle(-2560, 0, 2560, 1440));

            var backend = new FakeCaptureBackend { Displays = new[] { primary, secondary } };
            using var provider = new WindowsDesktopCaptureProvider(backend);

            var displays = provider.GetDisplays();
            Assert.Equal(2, displays.Count);
            Assert.Equal("DISPLAY1", displays[0].Id);
            Assert.True(displays[0].IsPrimary);
            Assert.Equal("DISPLAY2", displays[1].Id);
            Assert.Equal(-2560, displays[1].X);

            // Capture secondary by ID
            byte[] secFrame = provider.CaptureDisplay("DISPLAY2", out int secW, out int secH);
            Assert.NotEmpty(secFrame);
            Assert.Equal(2560, secW);
            Assert.Equal(1440, secH);
            Assert.Equal(new Rectangle(-2560, 0, 2560, 1440), backend.LastCapturedPhysicalBounds);

            // Capture secondary by raw Windows device name
            await provider.CapturePreviewAsync(1.0, 70, 720, @"\\.\DISPLAY2");
            Assert.Equal(new Rectangle(-2560, 0, 2560, 1440), backend.LastCapturedPhysicalBounds);

            // Capture secondary by 1-based index
            await provider.CapturePreviewAsync(1.0, 70, 720, "2");
            Assert.Equal(new Rectangle(-2560, 0, 2560, 1440), backend.LastCapturedPhysicalBounds);

            // Invalid or disconnected displayId falls back safely to primary
            byte[] fallbackFrame = provider.CaptureDisplay("DISPLAY99", out int fbW, out int fbH);
            Assert.NotEmpty(fallbackFrame);
            Assert.Equal(1920, fbW);
            Assert.Equal(1080, fbH);
            Assert.Equal(new Rectangle(0, 0, 1920, 1080), backend.LastCapturedPhysicalBounds);
        }

        [Fact]
        public void TryMapCursorToDisplay_OffsetsAndScalesMixedDpiAndSuppressesOutsideCursor()
        {
            // Secondary monitor positioned left of primary at negative X, 125% scaling
            var logicalBounds = new Rectangle(-2048, -100, 2048, 1152);
            var physicalSize = new Size(2560, 1440);

            // Cursor at center of secondary monitor
            Assert.True(WindowsDesktopCaptureProvider.TryMapCursorToDisplay(
                new Point(-1024, 476), logicalBounds, physicalSize, out var mapped));
            Assert.Equal(new Point(1280, 720), mapped);

            // Cursor on primary monitor (outside secondary) -> suppressed
            Assert.False(WindowsDesktopCaptureProvider.TryMapCursorToDisplay(
                new Point(500, 500), logicalBounds, physicalSize, out _));

            // Cursor just at right/bottom exclusive edge -> suppressed
            Assert.False(WindowsDesktopCaptureProvider.TryMapCursorToDisplay(
                new Point(0, 476), logicalBounds, physicalSize, out _));
        }

        [Fact]
        public async Task DisplayCache_RepeatedGetDisplaysCapturesAndClicks_ReusesCachedSnapshotUntilInvalidated()
        {
            var backend = new FakeCaptureBackend();
            var clock = new FakeTimeProvider();
            using var provider = new WindowsDesktopCaptureProvider(backend, clock, TimeSpan.FromSeconds(2));

            for (int i = 0; i < 10; i++)
            {
                var displays = provider.GetDisplays();
                Assert.Single(displays);
                Assert.NotNull(WindowsRemoteInputInjector.ResolveTargetDisplay(displays, "DISPLAY1"));
                Assert.NotEqual(Rectangle.Empty, WindowsRemoteInputInjector.ComputeVirtualDesktopBounds(displays));
                await provider.CapturePreviewAsync(1.0, 70, 720);
            }

            provider.CapturePrimaryScreen(out _, out _);

            Assert.Equal(1, backend.GetDisplaysCallCount);
        }

        [Fact]
        public async Task DisplayCache_InvalidatesOnDisplaySettingsChangedTtlUnknownDisplayAndCaptureFailure()
        {
            var display1 = new DisplayDescriptor(
                new DisplayInfo { Id = "DISPLAY1", Index = 1, Name = "Monitor 1", IsPrimary = true, X = 0, Y = 0, Width = 1920, Height = 1080 },
                new Rectangle(0, 0, 1920, 1080),
                new Rectangle(0, 0, 1920, 1080));
            var display2 = new DisplayDescriptor(
                new DisplayInfo { Id = "DISPLAY2", Index = 2, Name = "Monitor 2", IsPrimary = false, X = 1920, Y = 0, Width = 2560, Height = 1440 },
                new Rectangle(1920, 0, 2560, 1440),
                new Rectangle(1920, 0, 2560, 1440));
            var display3 = new DisplayDescriptor(
                new DisplayInfo { Id = "DISPLAY3", Index = 3, Name = "Monitor 3", IsPrimary = false, X = -1920, Y = 0, Width = 1920, Height = 1080 },
                new Rectangle(-1920, 0, 1920, 1080),
                new Rectangle(-1920, 0, 1920, 1080));

            var backend = new FakeCaptureBackend { Displays = new[] { display1 } };
            var clock = new FakeTimeProvider();
            using var provider = new WindowsDesktopCaptureProvider(backend, clock, TimeSpan.FromSeconds(2));

            // 1. Initial warm-up
            Assert.Single(provider.GetDisplays());
            Assert.Equal(1, backend.GetDisplaysCallCount);

            // 2. Within TTL -> still cached even if backend topology changed
            backend.Displays = new[] { display1, display2 };
            clock.Advance(TimeSpan.FromSeconds(1));
            Assert.Single(provider.GetDisplays());
            Assert.Equal(1, backend.GetDisplaysCallCount);

            // 3. TTL expiry -> refreshes topology
            clock.Advance(TimeSpan.FromSeconds(1.5));
            Assert.Equal(2, provider.GetDisplays().Count);
            Assert.Equal(2, backend.GetDisplaysCallCount);

            // 4. DisplaySettingsChanged -> invalidates immediately
            backend.Displays = new[] { display1 };
            provider.NotifyDisplaySettingsChanged();
            Assert.Single(provider.GetDisplays());
            Assert.Equal(3, backend.GetDisplaysCallCount);

            // 5. Unknown displayId lookup -> invalidates and refreshes once
            backend.Displays = new[] { display1, display3 };
            await provider.CapturePreviewAsync(1.0, 70, 720, "DISPLAY3");
            Assert.Equal(4, backend.GetDisplaysCallCount);
            Assert.Equal(new Rectangle(-1920, 0, 1920, 1080), backend.LastCapturedPhysicalBounds);

            // 6. Capture failure -> invalidates cache for subsequent call
            backend.OnCapture = () => throw new InvalidOperationException("Simulated device error");
            await Assert.ThrowsAsync<InvalidOperationException>(() => provider.CapturePreviewAsync(1.0, 70, 720));
            backend.OnCapture = null;
            Assert.Equal(2, provider.GetDisplays().Count);
            Assert.Equal(5, backend.GetDisplaysCallCount);
        }

        [Fact]
        public async Task StreamCapture_SingleWorkerTrip_CallsOpenInputDesktopOnceAndSkipsCheckSessionState()
        {
            var backend = new FakeCaptureBackend { UsePooledStreamBuffer = true };
            var clock = new FakeTimeProvider();
            var provider = new WindowsDesktopCaptureProvider(backend, clock, TimeSpan.FromSeconds(2));
            var service = new ScreenStreamService(provider, NullLogger<ScreenStreamService>.Instance);

            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            using var output = new CountingFlushStream(targetFlushes: 5, cts);

            await service.WriteStreamAsync(output, fps: 20, quality: 70, scale: 1.0, cts.Token, maxShortSide: 720);

            Assert.Equal(5, output.FlushCount);
            Assert.Equal(0, backend.CheckSessionStateCallCount);
            Assert.Equal(5, backend.OpenInputDesktopCallCount);
            Assert.Equal(5, backend.CaptureThreadIds.Count);
            Assert.Equal(1, backend.GetDisplaysCallCount);
            Assert.Equal(0, backend.BusyCloseViolations);
            Assert.Equal(0, backend.InitialDesktopCloseViolations);
            Assert.Equal(1, backend.OpenHandleCount);

            string mjpeg = Encoding.ASCII.GetString(output.ToArray());
            Assert.Contains("--frame", mjpeg);
            Assert.Contains("Content-Type: image/jpeg", mjpeg);
            Assert.Contains("Content-Length: 4", mjpeg);

            provider.Dispose();
            Assert.Equal(0, backend.OpenHandleCount);
            Assert.Equal(1, backend.ReleaseCaptureResourcesCallCount);
        }

        [Fact]
        public async Task StreamCapture_LockedAndNotInteractive_ReleaseDesktopHandleAndRecoverAutomatically()
        {
            var backend = new FakeCaptureBackend { UsePooledStreamBuffer = true };
            using var provider = new WindowsDesktopCaptureProvider(backend);
            IStreamingDesktopCaptureProvider streaming = provider;

            // 1. Ready frame
            using (var ready1 = await streaming.CaptureStreamFrameAsync(1.0, 70, 720, null))
            {
                Assert.Equal(DesktopSessionState.Ready, ready1.SessionState);
                Assert.Equal(4, ready1.FrameBytes.Length);
            }
            int workerId = provider.WorkerThreadId!.Value;
            Assert.Equal(1, backend.OpenHandleCount);
            Assert.Equal(1, backend.OpenInputDesktopCallCount);

            // 2. SessionLocked (ERROR_ACCESS_DENIED = 5)
            backend.OpenDesktopError = 5;
            using (var locked = await streaming.CaptureStreamFrameAsync(1.0, 70, 720, null))
            {
                Assert.Equal(DesktopSessionState.SessionLocked, locked.SessionState);
                Assert.True(locked.FrameBytes.IsEmpty);
            }
            Assert.Equal(0, backend.OpenHandleCount);
            Assert.Equal(backend.InitialDesktopHandle, backend.CurrentBoundDesktop);

            // 3. NotInteractive (other Win32 error)
            backend.OpenDesktopError = 2;
            using (var nonInteractive = await streaming.CaptureStreamFrameAsync(1.0, 70, 720, null))
            {
                Assert.Equal(DesktopSessionState.NotInteractive, nonInteractive.SessionState);
                Assert.True(nonInteractive.FrameBytes.IsEmpty);
            }
            Assert.Equal(0, backend.OpenHandleCount);

            // 4. Recovery back to Ready on same worker thread
            backend.OpenDesktopError = 0;
            using (var ready2 = await streaming.CaptureStreamFrameAsync(1.0, 70, 720, null))
            {
                Assert.Equal(DesktopSessionState.Ready, ready2.SessionState);
                Assert.Equal(4, ready2.FrameBytes.Length);
            }
            Assert.Equal(workerId, provider.WorkerThreadId);
            Assert.Equal(0, backend.BusyCloseViolations);
            Assert.Equal(0, backend.InitialDesktopCloseViolations);
            Assert.Equal(1, backend.OpenHandleCount);
            Assert.Equal(4, backend.OpenInputDesktopCallCount);
        }

        [Fact]
        public async Task StreamCapture_SteadyState_KeepsManagedAllocationsLowAndSkipsDisplayReenumeration()
        {
            var backend = new FakeCaptureBackend { UsePooledStreamBuffer = true };
            var clock = new FakeTimeProvider();
            using var provider = new WindowsDesktopCaptureProvider(backend, clock, TimeSpan.FromSeconds(2));
            IStreamingDesktopCaptureProvider streaming = provider;

            // Warm-up
            for (int i = 0; i < 5; i++)
            {
                using var warmup = await streaming.CaptureStreamFrameAsync(1.0, 70, 720, null);
                Assert.Equal(DesktopSessionState.Ready, warmup.SessionState);
            }

            const int iterations = 50;
            long allocatedBefore = 0;
            long allocatedAfter = 0;
            // The per-thread counter only means something if every read happens on the same thread. An
            // await may resume on another pool thread, so the measured loop blocks a dedicated one.
            var measuring = Task.Factory.StartNew(() =>
            {
                (allocatedBefore, allocatedAfter) = MeasureCaptureAllocationsOnCurrentThread(streaming, iterations);
            }, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default);
            await measuring;
            double bytesPerFrame = (double)(allocatedAfter - allocatedBefore) / iterations;

            Assert.Equal(1, backend.GetDisplaysCallCount);
            Assert.Equal(5 + iterations, backend.OpenInputDesktopCallCount);
            Assert.True(bytesPerFrame < 4096, $"Expected < 4096 bytes/frame on caller thread, got {bytesPerFrame:F1} bytes/frame");
        }

        private static (long Before, long After) MeasureCaptureAllocationsOnCurrentThread(
            IStreamingDesktopCaptureProvider streaming,
            int iterations)
        {
            long allocatedBefore = GC.GetAllocatedBytesForCurrentThread();
            for (int i = 0; i < iterations; i++)
            {
                using var result = streaming.CaptureStreamFrameAsync(1.0, 70, 720, null).GetAwaiter().GetResult();
                Assert.Equal(DesktopSessionState.Ready, result.SessionState);
                Assert.Equal(4, result.FrameBytes.Length);
            }
            long allocatedAfter = GC.GetAllocatedBytesForCurrentThread();
            return (allocatedBefore, allocatedAfter);
        }

        private sealed class CountingFlushStream : MemoryStream
        {
            private readonly int _targetFlushes;
            private readonly CancellationTokenSource _cts;

            public CountingFlushStream(int targetFlushes, CancellationTokenSource cts)
            {
                _targetFlushes = targetFlushes;
                _cts = cts;
            }

            public int FlushCount { get; private set; }

            public override Task FlushAsync(CancellationToken cancellationToken)
            {
                FlushCount++;
                if (FlushCount >= _targetFlushes)
                {
                    _cts.Cancel();
                }
                return Task.CompletedTask;
            }
        }

        private sealed class FakeTimeProvider : TimeProvider
        {
            private long _ticks;

            public override long TimestampFrequency => TimeSpan.TicksPerSecond;

            public override long GetTimestamp() => Volatile.Read(ref _ticks);

            public void Advance(TimeSpan delta) => Interlocked.Add(ref _ticks, delta.Ticks);
        }

        private sealed class FakeCaptureBackend : IDesktopCaptureBackend
        {
            private readonly object _handleLock = new();
            private readonly HashSet<IntPtr> _openHandles = new();
            private long _nextHandle = 100;
            private int _getDisplaysCallCount;
            private int _openInputDesktopCallCount;
            private int _checkSessionStateCallCount;
            private int _releaseCaptureResourcesCallCount;

            public IntPtr InitialDesktopHandle { get; } = new(1);
            public IntPtr CurrentBoundDesktop { get; private set; } = new(1);
            public DesktopSessionState SessionState { get; set; } = DesktopSessionState.Ready;
            public int OpenDesktopError { get; set; }
            public int BusyCloseViolations { get; private set; }
            public int InitialDesktopCloseViolations { get; private set; }
            public bool UsePooledStreamBuffer { get; set; }
            public Action? OnCapture { get; set; }

            public int GetDisplaysCallCount => Volatile.Read(ref _getDisplaysCallCount);
            public int OpenInputDesktopCallCount => Volatile.Read(ref _openInputDesktopCallCount);
            public int CheckSessionStateCallCount => Volatile.Read(ref _checkSessionStateCallCount);
            public int ReleaseCaptureResourcesCallCount => Volatile.Read(ref _releaseCaptureResourcesCallCount);

            public ConcurrentQueue<int> CaptureThreadIds { get; } = new();
            public ConcurrentQueue<bool> CaptureThreadIsBackground { get; } = new();
            public ConcurrentQueue<bool> CaptureThreadIsThreadPool { get; } = new();

            public int OpenHandleCount
            {
                get
                {
                    lock (_handleLock)
                    {
                        return _openHandles.Count;
                    }
                }
            }

            public IReadOnlyList<DisplayDescriptor> Displays { get; set; } = new[]
            {
                new DisplayDescriptor(
                    new DisplayInfo { Id = "DISPLAY1", Index = 1, Name = "Monitor 1", IsPrimary = true, X = 0, Y = 0, Width = 1920, Height = 1080 },
                    new Rectangle(0, 0, 1920, 1080),
                    new Rectangle(0, 0, 1920, 1080))
            };

            public Rectangle LastCapturedLogicalBounds { get; private set; }
            public Rectangle LastCapturedPhysicalBounds { get; private set; }

            public DesktopSessionState CheckSessionState()
            {
                Interlocked.Increment(ref _checkSessionStateCallCount);
                return SessionState;
            }

            public IReadOnlyList<DisplayDescriptor> GetDisplays()
            {
                Interlocked.Increment(ref _getDisplaysCallCount);
                return Displays;
            }

            public IntPtr GetCurrentThreadDesktop() => InitialDesktopHandle;

            public IntPtr OpenInputDesktop(uint desiredAccess, out int win32Error)
            {
                Interlocked.Increment(ref _openInputDesktopCallCount);
                if (OpenDesktopError != 0)
                {
                    win32Error = OpenDesktopError;
                    return IntPtr.Zero;
                }

                lock (_handleLock)
                {
                    var handle = new IntPtr(++_nextHandle);
                    _openHandles.Add(handle);
                    win32Error = 0;
                    return handle;
                }
            }

            public bool SetThreadDesktop(IntPtr hDesktop, out int win32Error)
            {
                lock (_handleLock)
                {
                    CurrentBoundDesktop = hDesktop;
                    win32Error = 0;
                    return true;
                }
            }

            public bool CloseDesktop(IntPtr hDesktop)
            {
                lock (_handleLock)
                {
                    if (hDesktop == InitialDesktopHandle)
                    {
                        InitialDesktopCloseViolations++;
                        return false;
                    }

                    if (hDesktop == CurrentBoundDesktop)
                    {
                        BusyCloseViolations++;
                        return false;
                    }

                    return _openHandles.Remove(hDesktop);
                }
            }

            public CapturedFrame CaptureFromBoundDesktop(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide)
            {
                OnCapture?.Invoke();
                LastCapturedLogicalBounds = logicalBounds;
                LastCapturedPhysicalBounds = physicalBounds;
                CaptureThreadIds.Enqueue(Environment.CurrentManagedThreadId);
                CaptureThreadIsBackground.Enqueue(Thread.CurrentThread.IsBackground);
                CaptureThreadIsThreadPool.Enqueue(Thread.CurrentThread.IsThreadPoolThread);
                return new CapturedFrame(new byte[] { 0xFF, 0xD8, 0xFF, 0xD9 }, physicalBounds.Width, physicalBounds.Height);
            }

            public PooledCapturedFrame CapturePooledFromBoundDesktop(Rectangle logicalBounds, Rectangle physicalBounds, double scale, int? quality, int maxShortSide)
            {
                if (!UsePooledStreamBuffer)
                {
                    var frame = CaptureFromBoundDesktop(logicalBounds, physicalBounds, scale, quality, maxShortSide);
                    return new PooledCapturedFrame(frame.Bytes, frame.Bytes.Length, frame.Width, frame.Height, ReturnToPool: false);
                }

                OnCapture?.Invoke();
                LastCapturedLogicalBounds = logicalBounds;
                LastCapturedPhysicalBounds = physicalBounds;
                CaptureThreadIds.Enqueue(Environment.CurrentManagedThreadId);
                CaptureThreadIsBackground.Enqueue(Thread.CurrentThread.IsBackground);
                CaptureThreadIsThreadPool.Enqueue(Thread.CurrentThread.IsThreadPoolThread);

                byte[] rented = ArrayPool<byte>.Shared.Rent(4);
                rented[0] = 0xFF;
                rented[1] = 0xD8;
                rented[2] = 0xFF;
                rented[3] = 0xD9;
                return new PooledCapturedFrame(rented, 4, physicalBounds.Width, physicalBounds.Height, ReturnToPool: true);
            }

            public void ReleaseCaptureResources()
            {
                Interlocked.Increment(ref _releaseCaptureResourcesCallCount);
            }
        }
    }
}

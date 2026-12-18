using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Command.Services;
using Microsoft.Extensions.DependencyInjection;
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

        private sealed class FakeCaptureBackend : IDesktopCaptureBackend
        {
            private readonly object _handleLock = new();
            private readonly HashSet<IntPtr> _openHandles = new();
            private long _nextHandle = 100;

            public IntPtr InitialDesktopHandle { get; } = new(1);
            public IntPtr CurrentBoundDesktop { get; private set; } = new(1);
            public DesktopSessionState SessionState { get; set; } = DesktopSessionState.Ready;
            public int OpenDesktopError { get; set; }
            public int BusyCloseViolations { get; private set; }
            public int InitialDesktopCloseViolations { get; private set; }
            public Action? OnCapture { get; set; }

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

            public DesktopSessionState CheckSessionState() => SessionState;

            public Size GetPrimaryScreenBounds() => new(1920, 1080);

            public IntPtr GetCurrentThreadDesktop() => InitialDesktopHandle;

            public IntPtr OpenInputDesktop(uint desiredAccess, out int win32Error)
            {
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

            public CapturedFrame CaptureFromBoundDesktop(Size logicalBounds, double scale, int? quality, int maxShortSide)
            {
                OnCapture?.Invoke();
                CaptureThreadIds.Enqueue(Environment.CurrentManagedThreadId);
                CaptureThreadIsBackground.Enqueue(Thread.CurrentThread.IsBackground);
                CaptureThreadIsThreadPool.Enqueue(Thread.CurrentThread.IsThreadPoolThread);
                return new CapturedFrame(new byte[] { 0xFF, 0xD8, 0xFF, 0xD9 }, logicalBounds.Width, logicalBounds.Height);
            }
        }
    }
}

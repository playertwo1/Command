using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace Command.Services
{
    internal sealed partial class ClipboardListenerHost : IDisposable
    {
        private const int WmClipboardUpdate = 0x031D;
        private const int WmQuit = 0x0012;
        private static readonly IntPtr HwndMessage = new(-3);

        private readonly object _listenerLock = new();
        private readonly Action _onClipboardUpdated;
        private Thread? _listenerThread;
        private ClipboardListenerWindow? _listenerWindow;
        private uint _listenerThreadId;
        private bool _disposed;

        public ClipboardListenerHost(Action onClipboardUpdated)
        {
            _onClipboardUpdated = onClipboardUpdated ?? throw new ArgumentNullException(nameof(onClipboardUpdated));
        }

        public bool Start()
        {
            if (!OperatingSystem.IsWindows())
            {
                return false;
            }

            lock (_listenerLock)
            {
                if (_disposed || _listenerThread is not null)
                {
                    return _listenerWindow is not null;
                }

                using var readyEvent = new ManualResetEventSlim(false);
                var started = false;

                var thread = new Thread(() =>
                {
                    ClipboardListenerWindow? window = null;
                    try
                    {
                        _listenerThreadId = GetCurrentThreadId();
                        window = new ClipboardListenerWindow(_onClipboardUpdated);
                        if (!window.Start())
                        {
                            window.Dispose();
                            window = null;
                            readyEvent.Set();
                            return;
                        }

                        _listenerWindow = window;
                        started = true;
                        readyEvent.Set();
                        Application.Run();
                    }
#pragma warning disable CA1031 // Headless or restricted desktop sessions may refuse Win32 message windows
                    catch (Exception ex)
                    {
                        Lib.Log.Warning($"Clipboard: listener Win32 indisponível ({ex.GetType().Name})");
                        readyEvent.Set();
                    }
#pragma warning restore CA1031
                    finally
                    {
                        try
                        {
                            window?.Dispose();
                        }
#pragma warning disable CA1031 // Best-effort cleanup of native listener window
                        catch (Exception ex)
                        {
                            Lib.Log.Debug(ex, "Clipboard: erro ao liberar janela listener");
                        }
#pragma warning restore CA1031
                        _listenerWindow = null;
                        _listenerThreadId = 0;
                    }
                })
                {
                    IsBackground = true,
                    Name = "CommandClipboardListenerSTA",
                };

                thread.SetApartmentState(ApartmentState.STA);
                _listenerThread = thread;
                thread.Start();

                if (!readyEvent.Wait(ClipboardStaDispatcher.StaTimeout) || !started)
                {
                    StopLocked();
                    return false;
                }

                return true;
            }
        }

        public void Stop()
        {
            lock (_listenerLock)
            {
                if (_listenerThread is not null)
                {
                    StopLocked();
                }
            }
        }

        public void Dispose()
        {
            lock (_listenerLock)
            {
                if (_disposed)
                {
                    return;
                }

                _disposed = true;
                if (_listenerThread is not null)
                {
                    StopLocked();
                }
            }
        }

        private void StopLocked()
        {
            var thread = _listenerThread;
            var threadId = _listenerThreadId;
            if (thread is null)
            {
                return;
            }

            if (threadId != 0)
            {
                try
                {
                    _ = PostThreadMessage(threadId, WmQuit, IntPtr.Zero, IntPtr.Zero);
                }
#pragma warning disable CA1031 // Best-effort thread quit signal during shutdown
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "Clipboard: falha ao sinalizar encerramento da thread listener");
                }
#pragma warning restore CA1031
            }

            if (thread.IsAlive && Thread.CurrentThread != thread)
            {
                thread.Join(TimeSpan.FromSeconds(2));
            }

            _listenerThread = null;
            _listenerWindow = null;
            _listenerThreadId = 0;
        }

        internal static IReadOnlyCollection<string> ReadWindowsSensitiveClipboardFormats()
        {
            if (!OperatingSystem.IsWindows())
            {
                return Array.Empty<string>();
            }

            var matched = new List<string>();
            for (var i = 0; i < WindowsClipboardService.SensitiveClipboardFormats.Count; i++)
            {
                var formatName = WindowsClipboardService.SensitiveClipboardFormats[i];
                var formatId = RegisterClipboardFormat(formatName);
                if (formatId != 0 && IsClipboardFormatAvailable(formatId))
                {
                    matched.Add(formatName);
                }
            }

            return matched;
        }

        private sealed class ClipboardListenerWindow : NativeWindow, IDisposable
        {
            private readonly Action _onClipboardUpdated;
            private bool _registered;
            private bool _disposed;

            public ClipboardListenerWindow(Action onClipboardUpdated)
            {
                _onClipboardUpdated = onClipboardUpdated;
            }

            public bool Start()
            {
                CreateHandle(new CreateParams
                {
                    Caption = "CommandClipboardListener",
                    Parent = HwndMessage,
                });

                if (Handle == IntPtr.Zero)
                {
                    return false;
                }

                _registered = AddClipboardFormatListener(Handle);
                return _registered;
            }

            protected override void WndProc(ref Message m)
            {
                if (m.Msg == WmClipboardUpdate)
                {
                    _onClipboardUpdated();
                }

                base.WndProc(ref m);
            }

            public void Dispose()
            {
                if (_disposed)
                {
                    return;
                }

                _disposed = true;
                if (_registered && Handle != IntPtr.Zero)
                {
                    _ = RemoveClipboardFormatListener(Handle);
                    _registered = false;
                }

                if (Handle != IntPtr.Zero)
                {
                    DestroyHandle();
                }
            }
        }

        [LibraryImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool AddClipboardFormatListener(IntPtr hwnd);

        [LibraryImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool RemoveClipboardFormatListener(IntPtr hwnd);

        [LibraryImport("user32.dll", EntryPoint = "RegisterClipboardFormatW", StringMarshalling = StringMarshalling.Utf16, SetLastError = true)]
        private static partial uint RegisterClipboardFormat(string lpszFormat);

        [LibraryImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool IsClipboardFormatAvailable(uint format);

        [LibraryImport("user32.dll", EntryPoint = "PostThreadMessageW", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool PostThreadMessage(uint idThread, int msg, IntPtr wParam, IntPtr lParam);

        [LibraryImport("kernel32.dll")]
        private static partial uint GetCurrentThreadId();
    }
}

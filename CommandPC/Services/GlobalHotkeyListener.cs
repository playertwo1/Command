using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Threading;
using Command.Lib.Input;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public sealed record HotkeyChord(uint Modifiers, uint VirtualKey, string CanonicalString);

    public interface IGlobalHotkeyRegistrar : IDisposable
    {
        event Action<string>? HotkeyPressed;
        bool TryRegister(string triggerId, HotkeyChord chord, out string? errorReason);
        void Unregister(string triggerId);
        void UnregisterAll();
    }

    public static class HotkeyChordParser
    {
        public const uint ModAlt = 0x0001;
        public const uint ModControl = 0x0002;
        public const uint ModShift = 0x0004;
        public const uint ModWin = 0x0008;
        public const uint ModNoRepeat = 0x4000;

        private static readonly Dictionary<string, (uint Vk, string Canonical)> NamedKeyVkMap =
            new(StringComparer.OrdinalIgnoreCase)
            {
                ["ESC"] = (0x1B, "Esc"),
                ["ESCAPE"] = (0x1B, "Esc"),
                ["TAB"] = (0x09, "Tab"),
                ["ENTER"] = (0x0D, "Enter"),
                ["RETURN"] = (0x0D, "Enter"),
                ["BACKSPACE"] = (0x08, "Backspace"),
                ["BS"] = (0x08, "Backspace"),
                ["BKSP"] = (0x08, "Backspace"),
                ["SPACE"] = (0x20, "Space"),
                ["DELETE"] = (0x2E, "Delete"),
                ["DEL"] = (0x2E, "Delete"),
                ["INSERT"] = (0x2D, "Insert"),
                ["INS"] = (0x2D, "Insert"),
                ["HOME"] = (0x24, "Home"),
                ["END"] = (0x23, "End"),
                ["PGUP"] = (0x21, "PgUp"),
                ["PAGEUP"] = (0x21, "PgUp"),
                ["PGDN"] = (0x22, "PgDn"),
                ["PAGEDOWN"] = (0x22, "PgDn"),
                ["UP"] = (0x26, "Up"),
                ["DOWN"] = (0x28, "Down"),
                ["LEFT"] = (0x25, "Left"),
                ["RIGHT"] = (0x27, "Right"),
                ["PRTSC"] = (0x2C, "PrintScreen"),
                ["PRINTSCREEN"] = (0x2C, "PrintScreen"),
                ["VOLUME_MUTE"] = (0xAD, "Volume_Mute"),
                ["MUTE"] = (0xAD, "Volume_Mute"),
                ["VOLUME_DOWN"] = (0xAE, "Volume_Down"),
                ["VOLUME_UP"] = (0xAF, "Volume_Up"),
                ["MEDIA_NEXT"] = (0xB0, "Media_Next"),
                ["NEXT"] = (0xB0, "Media_Next"),
                ["MEDIA_PREV"] = (0xB1, "Media_Prev"),
                ["PREV"] = (0xB1, "Media_Prev"),
                ["MEDIA_STOP"] = (0xB2, "Media_Stop"),
                ["STOP"] = (0xB2, "Media_Stop"),
                ["MEDIA_PLAY_PAUSE"] = (0xB3, "Media_Play_Pause"),
                ["PLAY_PAUSE"] = (0xB3, "Media_Play_Pause"),
            };

        static HotkeyChordParser()
        {
            for (uint i = 1; i <= 12; i++)
            {
                var name = $"F{i}";
                NamedKeyVkMap[name] = (0x70 + (i - 1), name);
            }
        }

        public static bool TryParse(string? input, out HotkeyChord chord, out string? errorReason)
        {
            chord = new HotkeyChord(0, 0, string.Empty);
            errorReason = null;

            if (!KeyAllowlist.TryNormalizeAndValidate(input, out _, out var allowlistError))
            {
                errorReason = allowlistError ?? "INVALID_HOTKEY";
                return false;
            }

            var parts = input!.Trim().Split('+', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length == 0)
            {
                errorReason = "HOTKEY_EMPTY";
                return false;
            }

            uint modifiers = 0;
            for (int i = 0; i < parts.Length - 1; i++)
            {
                switch (parts[i].ToLowerInvariant())
                {
                    case "ctrl":
                    case "control":
                        modifiers |= ModControl;
                        break;
                    case "alt":
                        modifiers |= ModAlt;
                        break;
                    case "shift":
                        modifiers |= ModShift;
                        break;
                    case "win":
                    case "windows":
                    case "meta":
                        modifiers |= ModWin;
                        break;
                    default:
                        errorReason = $"UNKNOWN_MODIFIER_{parts[i]}";
                        return false;
                }
            }

            var baseToken = parts[^1];
            uint vk;
            string canonicalBase;
            bool isFunctionKey = false;

            if (NamedKeyVkMap.TryGetValue(baseToken, out var named))
            {
                vk = named.Vk;
                canonicalBase = named.Canonical;
                isFunctionKey = vk >= 0x70 && vk <= 0x7B; // F1-F12
            }
            else if (baseToken.Length == 1 && char.IsAsciiLetter(baseToken[0]))
            {
                var upper = char.ToUpperInvariant(baseToken[0]);
                vk = upper;
                canonicalBase = upper.ToString();
            }
            else if (baseToken.Length == 1 && char.IsAsciiDigit(baseToken[0]))
            {
                vk = baseToken[0];
                canonicalBase = baseToken;
            }
            else
            {
                errorReason = "UNSUPPORTED_HOTKEY_KEY";
                return false;
            }

            // Require at least one modifier or a function key (F1-F12) so bare keys never hijack typing.
            if (modifiers == 0 && !isFunctionKey)
            {
                errorReason = "MODIFIER_REQUIRED";
                return false;
            }

            var canonicalParts = new List<string>(5);
            if ((modifiers & ModControl) != 0) canonicalParts.Add("Ctrl");
            if ((modifiers & ModAlt) != 0) canonicalParts.Add("Alt");
            if ((modifiers & ModShift) != 0) canonicalParts.Add("Shift");
            if ((modifiers & ModWin) != 0) canonicalParts.Add("Win");
            canonicalParts.Add(canonicalBase);

            chord = new HotkeyChord(modifiers, vk, string.Join("+", canonicalParts));
            return true;
        }
    }

    /// <summary>
    /// Registers global Win32 hotkeys on a dedicated message-loop thread using RegisterHotKey/UnregisterHotKey.
    /// On non-Windows platforms, safely tracks registrations in memory as a no-op backend.
    /// </summary>
    public sealed partial class WindowsGlobalHotkeyListener : IGlobalHotkeyRegistrar
    {
        private const uint WmHotkey = 0x0312;
        private const uint WmQuit = 0x0012;
        private const uint WmApp = 0x8000;
        private const uint WmProcessQueue = WmApp + 1;

        private readonly ILogger<WindowsGlobalHotkeyListener>? _logger;
        private readonly object _lock = new();
        private readonly Dictionary<string, int> _triggerToAtom = new(StringComparer.OrdinalIgnoreCase);
        private readonly Dictionary<int, string> _atomToTrigger = new();
        private readonly ConcurrentQueue<Action> _queue = new();
        private int _nextAtomId = 1000;
        private Thread? _loopThread;
        private uint _loopThreadId;
        private readonly ManualResetEventSlim _loopReady = new(false);
        private bool _disposed;

        public event Action<string>? HotkeyPressed;

        public WindowsGlobalHotkeyListener(ILogger<WindowsGlobalHotkeyListener>? logger = null)
        {
            _logger = logger;
        }

        public bool TryRegister(string triggerId, HotkeyChord chord, out string? errorReason)
        {
            ArgumentException.ThrowIfNullOrWhiteSpace(triggerId);
            ArgumentNullException.ThrowIfNull(chord);
            errorReason = null;

            lock (_lock)
            {
                if (_disposed)
                {
                    errorReason = "REGISTRAR_DISPOSED";
                    return false;
                }

                // Replace any existing registration for this triggerId first.
                if (_triggerToAtom.TryGetValue(triggerId, out var existingAtom))
                {
                    UnregisterAtomInternal(existingAtom);
                    _triggerToAtom.Remove(triggerId);
                    _atomToTrigger.Remove(existingAtom);
                }

                var atomId = Interlocked.Increment(ref _nextAtomId);
                if (!OperatingSystem.IsWindows())
                {
                    _triggerToAtom[triggerId] = atomId;
                    _atomToTrigger[atomId] = triggerId;
                    return true;
                }

                EnsureMessageLoopStarted();
                bool ok = false;
                int lastError = 0;
                using var done = new ManualResetEventSlim(false);
                PostToLoop(() =>
                {
                    ok = RegisterHotKey(IntPtr.Zero, atomId, chord.Modifiers | HotkeyChordParser.ModNoRepeat, chord.VirtualKey);
                    if (!ok)
                    {
                        lastError = Marshal.GetLastWin32Error();
                    }
                    done.Set();
                });

                if (!done.Wait(TimeSpan.FromSeconds(3)))
                {
                    errorReason = "HOTKEY_REGISTER_TIMEOUT";
                    return false;
                }

                if (!ok)
                {
                    errorReason = lastError == 1409 ? "HOTKEY_ALREADY_IN_USE" : $"WIN32_ERROR_{lastError}";
                    _logger?.LogWarning("Falha ao registrar atalho global {Chord} para gatilho {TriggerId}: {Error}", chord.CanonicalString, triggerId, errorReason);
                    return false;
                }

                _triggerToAtom[triggerId] = atomId;
                _atomToTrigger[atomId] = triggerId;
                return true;
            }
        }

        public void Unregister(string triggerId)
        {
            if (string.IsNullOrWhiteSpace(triggerId)) return;
            lock (_lock)
            {
                if (_triggerToAtom.Remove(triggerId, out var atomId))
                {
                    _atomToTrigger.Remove(atomId);
                    UnregisterAtomInternal(atomId);
                }
            }
        }

        public void UnregisterAll()
        {
            lock (_lock)
            {
                foreach (var atomId in _triggerToAtom.Values)
                {
                    UnregisterAtomInternal(atomId);
                }
                _triggerToAtom.Clear();
                _atomToTrigger.Clear();
            }
        }

        public void Dispose()
        {
            lock (_lock)
            {
                if (_disposed) return;
                _disposed = true;
                UnregisterAll();
                if (OperatingSystem.IsWindows() && _loopThreadId != 0)
                {
                    PostThreadMessage(_loopThreadId, WmQuit, UIntPtr.Zero, IntPtr.Zero);
                }
            }
            _loopThread?.Join(TimeSpan.FromSeconds(2));
            _loopReady.Dispose();
        }

        private void UnregisterAtomInternal(int atomId)
        {
            if (!OperatingSystem.IsWindows() || _loopThreadId == 0) return;
            using var done = new ManualResetEventSlim(false);
            PostToLoop(() =>
            {
                _ = UnregisterHotKey(IntPtr.Zero, atomId);
                done.Set();
            });
            done.Wait(TimeSpan.FromSeconds(2));
        }

        [SupportedOSPlatform("windows")]
        private void EnsureMessageLoopStarted()
        {
            if (_loopThread is not null) return;
            _loopThread = new Thread(RunMessageLoop)
            {
                Name = "Command.GlobalHotkeyLoop",
                IsBackground = true,
            };
            _loopThread.Start();
            _loopReady.Wait(TimeSpan.FromSeconds(3));
        }

        [SupportedOSPlatform("windows")]
        private void PostToLoop(Action action)
        {
            _queue.Enqueue(action);
            if (_loopThreadId != 0)
            {
                _ = PostThreadMessage(_loopThreadId, WmProcessQueue, UIntPtr.Zero, IntPtr.Zero);
            }
        }

        [SupportedOSPlatform("windows")]
        private void RunMessageLoop()
        {
            _loopThreadId = GetCurrentThreadId();
            // Force message queue creation before signaling readiness.
            _ = PeekMessage(out _, IntPtr.Zero, 0, 0, 0);
            _loopReady.Set();

            while (GetMessage(out var msg, IntPtr.Zero, 0, 0) > 0)
            {
                if (msg.message == WmProcessQueue)
                {
                    while (_queue.TryDequeue(out var work))
                    {
                        try { work(); }
#pragma warning disable CA1031 // Message loop worker must not crash thread
                        catch (Exception ex) { _logger?.LogDebug(ex, "Erro ao processar fila de hotkeys"); }
#pragma warning restore CA1031
                    }
                    continue;
                }

                if (msg.message == WmHotkey)
                {
                    var atomId = unchecked((int)msg.wParam.ToUInt64());
                    string? triggerId = null;
                    lock (_lock)
                    {
                        _atomToTrigger.TryGetValue(atomId, out triggerId);
                    }
                    if (!string.IsNullOrEmpty(triggerId))
                    {
                        try { HotkeyPressed?.Invoke(triggerId); }
#pragma warning disable CA1031 // Callback must not crash message loop
                        catch (Exception ex) { _logger?.LogWarning(ex, "Erro ao disparar callback de hotkey {TriggerId}", triggerId); }
#pragma warning restore CA1031
                    }
                }
            }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct WinMsg
        {
            public IntPtr hwnd;
            public uint message;
            public UIntPtr wParam;
            public IntPtr lParam;
            public uint time;
            public int ptX;
            public int ptY;
        }

        [LibraryImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

        [LibraryImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool UnregisterHotKey(IntPtr hWnd, int id);

        [LibraryImport("user32.dll", EntryPoint = "GetMessageW")]
        private static partial int GetMessage(out WinMsg lpMsg, IntPtr hWnd, uint wMsgFilterMin, uint wMsgFilterMax);

        [LibraryImport("user32.dll", EntryPoint = "PeekMessageW")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool PeekMessage(out WinMsg lpMsg, IntPtr hWnd, uint wMsgFilterMin, uint wMsgFilterMax, uint wRemoveMsg);

        [LibraryImport("user32.dll", EntryPoint = "PostThreadMessageW", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool PostThreadMessage(uint threadId, uint msg, UIntPtr wParam, IntPtr lParam);

        [LibraryImport("kernel32.dll")]
        private static partial uint GetCurrentThreadId();
    }
}

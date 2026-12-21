using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Threading;
using Command.Models;
using Command.Services;

namespace Command.Lib.Input
{
    public class WindowsRemoteInputInjector : IRemoteInputInjector
    {
        private const uint INPUT_MOUSE = 0;
        private const uint MOUSEEVENTF_MOVE = 0x0001;
        private const uint MOUSEEVENTF_LEFTDOWN = 0x0002;
        private const uint MOUSEEVENTF_LEFTUP = 0x0004;
        private const uint MOUSEEVENTF_RIGHTDOWN = 0x0008;
        private const uint MOUSEEVENTF_RIGHTUP = 0x0010;
        private const uint MOUSEEVENTF_MIDDLEDOWN = 0x0020;
        private const uint MOUSEEVENTF_MIDDLEUP = 0x0040;
        private const uint MOUSEEVENTF_WHEEL = 0x0800;
        private const uint MOUSEEVENTF_HWHEEL = 0x1000;
        private const uint MOUSEEVENTF_VIRTUALDESK = 0x4000;
        private const uint MOUSEEVENTF_ABSOLUTE = 0x8000;

        private readonly IDesktopCaptureProvider? _captureProvider;

        public WindowsRemoteInputInjector(IDesktopCaptureProvider? captureProvider = null)
        {
            _captureProvider = captureProvider;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MOUSEINPUT
        {
            public int dx;
            public int dy;
            public uint mouseData;
            public uint dwFlags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct KEYBDINPUT
        {
            public ushort wVk;
            public ushort wScan;
            public uint dwFlags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        [StructLayout(LayoutKind.Explicit)]
        private struct InputUnion
        {
            [FieldOffset(0)] public MOUSEINPUT mi;
            [FieldOffset(0)] public KEYBDINPUT ki;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct INPUT
        {
            public uint type;
            public InputUnion u;
        }

        [DllImport("user32.dll", SetLastError = true)]
        private static extern uint SendInput(uint nInputs, INPUT[] pInputs, int cbSize);

        public void SendMouseMove(int dx, int dy)
        {
            if (!OperatingSystem.IsWindows()) return;

            var input = new INPUT
            {
                type = INPUT_MOUSE,
                u = new InputUnion
                {
                    mi = new MOUSEINPUT
                    {
                        dx = dx,
                        dy = dy,
                        dwFlags = MOUSEEVENTF_MOVE
                    }
                }
            };
            Dispatch(new[] { input });
        }

        public void SendMouseButton(MouseButton button, MouseAction action)
        {
            if (!OperatingSystem.IsWindows()) return;

            uint downFlag = button switch
            {
                MouseButton.Right => MOUSEEVENTF_RIGHTDOWN,
                MouseButton.Middle => MOUSEEVENTF_MIDDLEDOWN,
                _ => MOUSEEVENTF_LEFTDOWN
            };

            uint upFlag = button switch
            {
                MouseButton.Right => MOUSEEVENTF_RIGHTUP,
                MouseButton.Middle => MOUSEEVENTF_MIDDLEUP,
                _ => MOUSEEVENTF_LEFTUP
            };

            switch (action)
            {
                case MouseAction.Down:
                    Dispatch(new[] { MakeMouseInput(downFlag) });
                    break;
                case MouseAction.Up:
                    Dispatch(new[] { MakeMouseInput(upFlag) });
                    break;
                case MouseAction.DoubleClick:
                    Dispatch(new[] { MakeMouseInput(downFlag), MakeMouseInput(upFlag) });
                    Thread.Sleep(20);
                    Dispatch(new[] { MakeMouseInput(downFlag), MakeMouseInput(upFlag) });
                    break;
                case MouseAction.Click:
                default:
                    Dispatch(new[] { MakeMouseInput(downFlag), MakeMouseInput(upFlag) });
                    break;
            }
        }

        internal static Rectangle ComputeVirtualDesktopBounds(IReadOnlyList<DisplayInfo> displays)
        {
            if (displays == null || displays.Count == 0)
            {
                return Rectangle.Empty;
            }

            int minX = int.MaxValue;
            int minY = int.MaxValue;
            int maxX = int.MinValue;
            int maxY = int.MinValue;

            for (int i = 0; i < displays.Count; i++)
            {
                var d = displays[i];
                if (d.Width <= 0 || d.Height <= 0) continue;
                if (d.X < minX) minX = d.X;
                if (d.Y < minY) minY = d.Y;
                if (d.X + d.Width > maxX) maxX = d.X + d.Width;
                if (d.Y + d.Height > maxY) maxY = d.Y + d.Height;
            }

            if (minX >= maxX || minY >= maxY)
            {
                return Rectangle.Empty;
            }

            return new Rectangle(minX, minY, maxX - minX, maxY - minY);
        }

        internal static DisplayInfo? ResolveTargetDisplay(IReadOnlyList<DisplayInfo> displays, string? displayId)
        {
            if (displays == null || displays.Count == 0)
            {
                return null;
            }

            if (!string.IsNullOrWhiteSpace(displayId))
            {
                string requested = displayId.Trim();
                string normalized = WindowsDesktopCaptureProvider.NormalizeDisplayId(requested, 0);
                for (int i = 0; i < displays.Count; i++)
                {
                    var d = displays[i];
                    if (string.Equals(d.Id, requested, StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(d.Id, normalized, StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(d.Index.ToString(System.Globalization.CultureInfo.InvariantCulture), requested, StringComparison.Ordinal))
                    {
                        return d;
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

        internal static (int AbsX, int AbsY) MapNormalizedToVirtualDesktop(
            double normalizedX,
            double normalizedY,
            Rectangle targetDisplay,
            Rectangle virtualDesktop)
        {
            normalizedX = Math.Clamp(normalizedX, 0.0, 1.0);
            normalizedY = Math.Clamp(normalizedY, 0.0, 1.0);

            if (targetDisplay.Width <= 0 || targetDisplay.Height <= 0 ||
                virtualDesktop.Width <= 0 || virtualDesktop.Height <= 0)
            {
                return ((int)Math.Round(normalizedX * 65535.0), (int)Math.Round(normalizedY * 65535.0));
            }

            double pixelX = targetDisplay.Left + normalizedX * Math.Max(0, targetDisplay.Width - 1);
            double pixelY = targetDisplay.Top + normalizedY * Math.Max(0, targetDisplay.Height - 1);

            double normVirtualX = virtualDesktop.Width <= 1
                ? 0.0
                : (pixelX - virtualDesktop.Left) / (virtualDesktop.Width - 1);
            double normVirtualY = virtualDesktop.Height <= 1
                ? 0.0
                : (pixelY - virtualDesktop.Top) / (virtualDesktop.Height - 1);

            int absX = (int)Math.Round(Math.Clamp(normVirtualX, 0.0, 1.0) * 65535.0);
            int absY = (int)Math.Round(Math.Clamp(normVirtualY, 0.0, 1.0) * 65535.0);
            return (absX, absY);
        }

        public void SendMouseClickAt(MouseButton button, MouseAction action, double normalizedX, double normalizedY)
            => SendMouseClickAt(button, action, normalizedX, normalizedY, null);

        public void SendMouseClickAt(MouseButton button, MouseAction action, double normalizedX, double normalizedY, string? displayId)
        {
            if (!OperatingSystem.IsWindows()) return;

            normalizedX = Math.Clamp(normalizedX, 0.0, 1.0);
            normalizedY = Math.Clamp(normalizedY, 0.0, 1.0);

            int absX;
            int absY;
            uint moveFlags;

            var displays = _captureProvider?.GetDisplays();
            var targetDisplay = displays != null ? ResolveTargetDisplay(displays, displayId) : null;
            var virtualDesktop = displays != null ? ComputeVirtualDesktopBounds(displays) : Rectangle.Empty;

            if (targetDisplay != null && virtualDesktop.Width > 0 && virtualDesktop.Height > 0)
            {
                var targetRect = new Rectangle(targetDisplay.X, targetDisplay.Y, targetDisplay.Width, targetDisplay.Height);
                (absX, absY) = MapNormalizedToVirtualDesktop(normalizedX, normalizedY, targetRect, virtualDesktop);
                moveFlags = MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK;
            }
            else
            {
                absX = (int)Math.Round(normalizedX * 65535.0);
                absY = (int)Math.Round(normalizedY * 65535.0);
                moveFlags = MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE;
            }

            var moveInput = new INPUT
            {
                type = INPUT_MOUSE,
                u = new InputUnion
                {
                    mi = new MOUSEINPUT
                    {
                        dx = absX,
                        dy = absY,
                        dwFlags = moveFlags
                    }
                }
            };

            uint downFlag = button switch
            {
                MouseButton.Right => MOUSEEVENTF_RIGHTDOWN,
                MouseButton.Middle => MOUSEEVENTF_MIDDLEDOWN,
                _ => MOUSEEVENTF_LEFTDOWN
            };

            uint upFlag = button switch
            {
                MouseButton.Right => MOUSEEVENTF_RIGHTUP,
                MouseButton.Middle => MOUSEEVENTF_MIDDLEUP,
                _ => MOUSEEVENTF_LEFTUP
            };

            var inputs = new List<INPUT>(5) { moveInput };
            switch (action)
            {
                case MouseAction.Down:
                    inputs.Add(MakeMouseInput(downFlag));
                    break;
                case MouseAction.Up:
                    inputs.Add(MakeMouseInput(upFlag));
                    break;
                case MouseAction.DoubleClick:
                    inputs.Add(MakeMouseInput(downFlag));
                    inputs.Add(MakeMouseInput(upFlag));
                    inputs.Add(MakeMouseInput(downFlag));
                    inputs.Add(MakeMouseInput(upFlag));
                    break;
                case MouseAction.Click:
                default:
                    inputs.Add(MakeMouseInput(downFlag));
                    inputs.Add(MakeMouseInput(upFlag));
                    break;
            }

            Dispatch(inputs.ToArray());
        }

        public void SendMouseScroll(int deltaX, int deltaY)
        {
            if (!OperatingSystem.IsWindows()) return;

            var inputs = new List<INPUT>(2);
            if (deltaY != 0)
            {
                inputs.Add(new INPUT
                {
                    type = INPUT_MOUSE,
                    u = new InputUnion
                    {
                        mi = new MOUSEINPUT
                        {
                            mouseData = (uint)deltaY,
                            dwFlags = MOUSEEVENTF_WHEEL
                        }
                    }
                });
            }

            if (deltaX != 0)
            {
                inputs.Add(new INPUT
                {
                    type = INPUT_MOUSE,
                    u = new InputUnion
                    {
                        mi = new MOUSEINPUT
                        {
                            mouseData = (uint)deltaX,
                            dwFlags = MOUSEEVENTF_HWHEEL
                        }
                    }
                });
            }

            if (inputs.Count > 0)
            {
                Dispatch(inputs.ToArray());
            }
        }

        public void SendKey(string normalizedSequence)
        {
            if (!OperatingSystem.IsWindows() || string.IsNullOrEmpty(normalizedSequence)) return;

            var strokes = KeySequence.Parse(normalizedSequence);
            KeyboardInput.Send(strokes);
        }

        private const ushort VK_RETURN = 0x0D;

        public void SendText(string text)
        {
            if (!OperatingSystem.IsWindows() || string.IsNullOrEmpty(text)) return;

            KeyboardInput.Send(BuildTextStrokes(text));
        }

        /// <summary>
        /// Converte texto arbitrário em toques de teclado, normalizando quebras de linha
        /// (CRLF, LF e CR) para VK_RETURN (0x0D).
        /// </summary>
        public static List<KeyStroke> BuildTextStrokes(string? text)
        {
            if (string.IsNullOrEmpty(text)) return new List<KeyStroke>();

            var strokes = new List<KeyStroke>(text.Length);
            for (int i = 0; i < text.Length; i++)
            {
                char c = text[i];
                if (c == '\r')
                {
                    if (i + 1 < text.Length && text[i + 1] == '\n')
                        i++;
                    strokes.Add(KeyStroke.ForKey(KeyModifiers.None, VK_RETURN));
                }
                else if (c == '\n')
                {
                    strokes.Add(KeyStroke.ForKey(KeyModifiers.None, VK_RETURN));
                }
                else
                {
                    strokes.Add(KeyStroke.ForChar(KeyModifiers.None, c));
                }
            }
            return strokes;
        }

        private static INPUT MakeMouseInput(uint flags) => new()
        {
            type = INPUT_MOUSE,
            u = new InputUnion
            {
                mi = new MOUSEINPUT { dwFlags = flags }
            }
        };

        private static void Dispatch(INPUT[] inputs)
        {
            if (inputs.Length == 0) return;
            uint sent = SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<INPUT>());
            if (sent != inputs.Length)
            {
                // Janelas elevadas ou desktop bloqueado podem descartar
                int err = Marshal.GetLastWin32Error();
                if (err != 0)
                {
                    throw new Win32Exception(err, "SendInput falhou.");
                }
            }
        }
    }
}

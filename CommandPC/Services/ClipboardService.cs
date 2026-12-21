using System;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Command.Models;

namespace Command.Services
{
    public sealed record ClipboardReadResult(
        bool HasText,
        string? Text,
        int ByteLength,
        bool TooLarge);

    public interface IClipboardService
    {
        ClipboardReadResult ReadText();
        int WriteText(string text);
        bool TryValidateWebUrl(string? text, out Uri? uri);
        void OpenUrl(Uri uri);
    }

    public sealed class WindowsClipboardService : IClipboardService
    {
        private const int MaxClipboardAttempts = 4;
        private const int RetryDelayMs = 25;
        private static readonly TimeSpan StaTimeout = TimeSpan.FromSeconds(5);

        private readonly Func<string?> _readClipboardText;
        private readonly Action<string> _writeClipboardText;
        private readonly Action<Uri> _launchUrl;

        public WindowsClipboardService(
            Func<string?>? readClipboardText = null,
            Action<string>? writeClipboardText = null,
            Action<Uri>? launchUrl = null)
        {
            _readClipboardText = readClipboardText ?? ReadWindowsClipboardSta;
            _writeClipboardText = writeClipboardText ?? WriteWindowsClipboardSta;
            _launchUrl = launchUrl ?? LaunchDefaultBrowser;
        }

        public ClipboardReadResult ReadText()
        {
            var text = _readClipboardText();
            if (string.IsNullOrEmpty(text))
            {
                return new ClipboardReadResult(false, null, 0, false);
            }

            var byteLength = Encoding.UTF8.GetByteCount(text);
            if (byteLength > ClipboardLimits.MaxUtf8Bytes)
            {
                return new ClipboardReadResult(true, null, byteLength, true);
            }

            return new ClipboardReadResult(true, text, byteLength, false);
        }

        public int WriteText(string text)
        {
            if (string.IsNullOrEmpty(text))
            {
                throw new ArgumentException("Clipboard text must not be empty.", nameof(text));
            }

            var byteLength = Encoding.UTF8.GetByteCount(text);
            if (byteLength > ClipboardLimits.MaxUtf8Bytes)
            {
                throw new InvalidOperationException("Clipboard text exceeds 64 KiB UTF-8 limit.");
            }

            _writeClipboardText(text);
            return byteLength;
        }

        public bool TryValidateWebUrl(string? text, out Uri? uri)
        {
            uri = null;
            if (string.IsNullOrWhiteSpace(text))
            {
                return false;
            }

            var trimmed = text.Trim();
            if (trimmed.Any(c => char.IsWhiteSpace(c) || char.IsControl(c)))
            {
                return false;
            }

            if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var parsed) || parsed == null)
            {
                return false;
            }

            var isHttp = parsed.Scheme.Equals(Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase)
                || parsed.Scheme.Equals(Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase);

            if (!isHttp || string.IsNullOrWhiteSpace(parsed.Host))
            {
                return false;
            }

            uri = parsed;
            return true;
        }

        public void OpenUrl(Uri uri)
        {
            if (uri == null || !TryValidateWebUrl(uri.AbsoluteUri, out var validated) || validated == null)
            {
                throw new ArgumentException("Only validated http and https URLs can be opened.", nameof(uri));
            }

            _launchUrl(validated);
        }

        private static string? ReadWindowsClipboardSta()
        {
            return RunOnStaThread(() =>
            {
                return ExecuteWithRetry(() =>
                {
                    if (!Clipboard.ContainsText(TextDataFormat.UnicodeText))
                    {
                        return null;
                    }

                    return Clipboard.GetText(TextDataFormat.UnicodeText);
                });
            });
        }

        private static void WriteWindowsClipboardSta(string text)
        {
            RunOnStaThread(() =>
            {
                ExecuteWithRetry(() =>
                {
                    Clipboard.SetText(text, TextDataFormat.UnicodeText);
                    return true;
                });
                return true;
            });
        }

        private static void LaunchDefaultBrowser(Uri uri)
        {
            Process.Start(new ProcessStartInfo
            {
                FileName = uri.AbsoluteUri,
                UseShellExecute = true
            });
        }

        private static T ExecuteWithRetry<T>(Func<T> action)
        {
            Exception? lastError = null;
            for (var attempt = 0; attempt < MaxClipboardAttempts; attempt++)
            {
                try
                {
                    return action();
                }
                catch (ExternalException ex)
                {
                    lastError = ex;
                    if (attempt + 1 < MaxClipboardAttempts)
                    {
                        Thread.Sleep(RetryDelayMs);
                    }
                }
            }

            throw lastError ?? new InvalidOperationException("Failed to access Windows clipboard.");
        }

        private static T RunOnStaThread<T>(Func<T> action)
        {
            if (Thread.CurrentThread.GetApartmentState() == ApartmentState.STA)
            {
                return action();
            }

            T? result = default;
            Exception? captured = null;

            var thread = new Thread(() =>
            {
                try
                {
                    result = action();
                }
#pragma warning disable CA1031 // Capture any STA worker exception so it is marshaled and rethrown on the caller thread
                catch (Exception ex)
                {
                    captured = ex;
                }
#pragma warning restore CA1031
            })
            {
                IsBackground = true,
                Name = "CommandClipboardSTA"
            };

            thread.SetApartmentState(ApartmentState.STA);
            thread.Start();

            if (!thread.Join(StaTimeout))
            {
                throw new TimeoutException("Timed out waiting for Windows clipboard STA operation.");
            }

            if (captured != null)
            {
                throw new InvalidOperationException("Windows clipboard operation failed.", captured);
            }

            return result!;
        }
    }
}

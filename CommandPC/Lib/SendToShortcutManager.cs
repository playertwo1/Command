using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Command.Lib
{
    internal interface ISendToShortcutStore
    {
        bool Exists(string shortcutPath);
        string? ReadTargetPath(string shortcutPath);
        void CreateOrUpdate(string shortcutPath, string targetPath, string arguments, string workingDirectory, string description, string iconLocation);
        void Delete(string shortcutPath);
    }

    internal sealed class WindowsShellSendToShortcutStore : ISendToShortcutStore
    {
        public bool Exists(string shortcutPath) => File.Exists(shortcutPath);

        public string? ReadTargetPath(string shortcutPath)
        {
            if (!File.Exists(shortcutPath)) return null;

            object? shell = null;
            object? shortcut = null;
            try
            {
                var shellType = Type.GetTypeFromProgID("WScript.Shell");
                if (shellType is null) return null;

                shell = Activator.CreateInstance(shellType);
                if (shell is null) return null;

                shortcut = shellType.InvokeMember(
                    "CreateShortcut",
                    BindingFlags.InvokeMethod,
                    null,
                    shell,
                    new object[] { shortcutPath });
                if (shortcut is null) return null;

                var target = shortcut.GetType().InvokeMember(
                    "TargetPath",
                    BindingFlags.GetProperty,
                    null,
                    shortcut,
                    null) as string;
                return string.IsNullOrWhiteSpace(target) ? null : target;
            }
            finally
            {
                ReleaseComSafe(shortcut);
                ReleaseComSafe(shell);
            }
        }

        public void CreateOrUpdate(
            string shortcutPath,
            string targetPath,
            string arguments,
            string workingDirectory,
            string description,
            string iconLocation)
        {
            var dir = Path.GetDirectoryName(shortcutPath);
            if (!string.IsNullOrEmpty(dir))
            {
                Directory.CreateDirectory(dir);
            }

            object? shell = null;
            object? shortcut = null;
            try
            {
                var shellType = Type.GetTypeFromProgID("WScript.Shell")
                    ?? throw new InvalidOperationException("WScript.Shell COM object is unavailable.");
                shell = Activator.CreateInstance(shellType)
                    ?? throw new InvalidOperationException("Unable to instantiate WScript.Shell.");
                shortcut = shellType.InvokeMember(
                    "CreateShortcut",
                    BindingFlags.InvokeMethod,
                    null,
                    shell,
                    new object[] { shortcutPath })
                    ?? throw new InvalidOperationException("Unable to create Windows shortcut.");

                var scType = shortcut.GetType();
                scType.InvokeMember("TargetPath", BindingFlags.SetProperty, null, shortcut, new object[] { targetPath });
                scType.InvokeMember("Arguments", BindingFlags.SetProperty, null, shortcut, new object[] { arguments });
                scType.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, shortcut, new object[] { workingDirectory });
                scType.InvokeMember("Description", BindingFlags.SetProperty, null, shortcut, new object[] { description });
                scType.InvokeMember("IconLocation", BindingFlags.SetProperty, null, shortcut, new object[] { iconLocation });
                scType.InvokeMember("Save", BindingFlags.InvokeMethod, null, shortcut, null);
            }
            finally
            {
                ReleaseComSafe(shortcut);
                ReleaseComSafe(shell);
            }
        }

        public void Delete(string shortcutPath)
        {
            if (File.Exists(shortcutPath))
            {
                File.Delete(shortcutPath);
            }
        }

        private static void ReleaseComSafe(object? comObject)
        {
            if (comObject is not null && OperatingSystem.IsWindows() && Marshal.IsComObject(comObject))
            {
                Marshal.ReleaseComObject(comObject);
            }
        }
    }

    /// <summary>
    /// Gerencia o atalho per-user em %APPDATA%\Microsoft\Windows\SendTo\Command.lnk
    /// apontando para "Command.exe --send-files", sem exigir privilégios de administrador.
    /// </summary>
    public static class SendToShortcutManager
    {
        public const string ShortcutFileName = "Command.lnk";
        public const string SendFilesArgument = "--send-files";

        private static readonly ISendToShortcutStore DefaultStore = new WindowsShellSendToShortcutStore();

        public static string GetDefaultShortcutPath()
        {
            var sendToDir = Environment.GetFolderPath(Environment.SpecialFolder.SendTo);
            return Path.Combine(sendToDir, ShortcutFileName);
        }

        public static bool IsEnabled() =>
            IsEnabled(GetDefaultShortcutPath(), Application.ExecutablePath, DefaultStore);

        internal static bool IsEnabled(string shortcutPath, string executablePath, ISendToShortcutStore store)
        {
            try
            {
                if (!store.Exists(shortcutPath)) return false;
                var target = store.ReadTargetPath(shortcutPath);
                return PathsReferToSameFile(target, executablePath);
            }
#pragma warning disable CA1031 // Best-effort Windows SendTo shortcut inspection boundary
            catch (Exception ex)
            {
                Log.Warning($"Falha ao verificar atalho Enviar para: {ex.Message}");
                return false;
            }
#pragma warning restore CA1031
        }

        public static bool SetEnabled(bool enable) =>
            SetEnabled(enable, GetDefaultShortcutPath(), Application.ExecutablePath, DefaultStore);

        internal static bool SetEnabled(bool enable, string shortcutPath, string executablePath, ISendToShortcutStore store)
        {
            try
            {
                if (enable)
                {
                    var fullExe = Path.GetFullPath(executablePath);
                    var workingDir = Path.GetDirectoryName(fullExe) ?? string.Empty;
                    store.CreateOrUpdate(
                        shortcutPath,
                        fullExe,
                        SendFilesArgument,
                        workingDir,
                        L.Ui("Enviar arquivos para o celular via Command"),
                        $"{fullExe},0");
                }
                else
                {
                    store.Delete(shortcutPath);
                }

                return true;
            }
#pragma warning disable CA1031 // Best-effort Windows SendTo shortcut configuration boundary
            catch (Exception ex)
            {
                Log.Error($"Falha ao configurar atalho Enviar para: {ex.Message}");
                return false;
            }
#pragma warning restore CA1031
        }

        /// <summary>
        /// Desinstalação: remove o atalho SendTo somente se ele aponta para esta instalação.
        /// Outra cópia do Command (ex.: .zip ou build de dev) continua intacta.
        /// </summary>
        public static void RemoveIfOurs() =>
            RemoveIfOurs(GetDefaultShortcutPath(), Application.ExecutablePath, DefaultStore);

        internal static void RemoveIfOurs(string shortcutPath, string executablePath, ISendToShortcutStore store)
        {
            try
            {
                if (!store.Exists(shortcutPath)) return;
                var target = store.ReadTargetPath(shortcutPath);
                if (PathsReferToSameFile(target, executablePath))
                {
                    store.Delete(shortcutPath);
                }
            }
#pragma warning disable CA1031 // Best-effort Velopack uninstall cleanup boundary
            catch (Exception ex)
            {
                Log.Error($"Falha ao remover atalho Enviar para na desinstalação: {ex.Message}");
            }
#pragma warning restore CA1031
        }

        private static bool PathsReferToSameFile(string? candidate, string expected)
        {
            if (string.IsNullOrWhiteSpace(candidate) || string.IsNullOrWhiteSpace(expected))
                return false;

            try
            {
                var normalizedCandidate = Path.GetFullPath(candidate.Trim().Trim('"'));
                var normalizedExpected = Path.GetFullPath(expected.Trim().Trim('"'));
                return string.Equals(normalizedCandidate, normalizedExpected, StringComparison.OrdinalIgnoreCase);
            }
            catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
            {
                return string.Equals(candidate.Trim().Trim('"'), expected.Trim().Trim('"'), StringComparison.OrdinalIgnoreCase);
            }
        }
    }
}

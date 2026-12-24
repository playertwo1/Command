using System;
using System.Diagnostics;
using System.IO;

namespace Command.Lib
{
    /// <summary>
    /// Gerencia o atalho por usuário em `%APPDATA%\Microsoft\Windows\SendTo` para
    /// enviar um ou vários arquivos selecionados no Explorer diretamente para o celular
    /// sem exigir privilégios de administrador (UAC).
    /// </summary>
    public static class SendToShortcutHelper
    {
        public const string ShortcutFileName = "Enviar para o celular (Command).lnk";

        public static string GetShortcutPath()
        {
            var sendToDir = Environment.GetFolderPath(Environment.SpecialFolder.SendTo);
            return Path.Combine(sendToDir, ShortcutFileName);
        }

        public static bool IsInstalled()
        {
            if (!OperatingSystem.IsWindows()) return false;
            try
            {
                return File.Exists(GetShortcutPath());
            }
#pragma warning disable CA1031 // Filesystem probe should fail gracefully.
            catch (Exception)
            {
                return false;
            }
#pragma warning restore CA1031
        }

        public static bool Install()
        {
            if (!OperatingSystem.IsWindows()) return false;
            try
            {
                var exePath = Environment.ProcessPath;
                if (string.IsNullOrWhiteSpace(exePath) || !File.Exists(exePath))
                {
                    return false;
                }

                var lnkPath = GetShortcutPath();
                var dir = Path.GetDirectoryName(lnkPath);
                if (!string.IsNullOrEmpty(dir))
                {
                    Directory.CreateDirectory(dir);
                }

                var escapedLnk = lnkPath.Replace("'", "''");
                var escapedExe = exePath.Replace("'", "''");
                var workDir = (Path.GetDirectoryName(exePath) ?? string.Empty).Replace("'", "''");
                var script =
                    $"$ws = New-Object -ComObject WScript.Shell; " +
                    $"$s = $ws.CreateShortcut('{escapedLnk}'); " +
                    $"$s.TargetPath = '{escapedExe}'; " +
                    $"$s.Arguments = '--send-files'; " +
                    $"$s.WorkingDirectory = '{workDir}'; " +
                    $"$s.Description = 'Enviar arquivos para o celular via Command'; " +
                    $"$s.Save()";

                using var proc = new Process();
                proc.StartInfo = new ProcessStartInfo
                {
                    FileName = "powershell.exe",
                    Arguments = $"-NoProfile -NonInteractive -WindowStyle Hidden -Command \"{script}\"",
                    UseShellExecute = false,
                    CreateNoWindow = true,
                };
                if (!proc.Start()) return false;
                proc.WaitForExit(5000);
                return File.Exists(lnkPath);
            }
#pragma warning disable CA1031 // Optional Windows SendTo shortcut installation must not crash host.
            catch (Exception ex)
            {
                Log.Warning($"Falha ao criar atalho SendTo: {ex.Message}");
                return false;
            }
#pragma warning restore CA1031
        }

        public static bool Remove()
        {
            if (!OperatingSystem.IsWindows()) return false;
            try
            {
                var lnkPath = GetShortcutPath();
                if (File.Exists(lnkPath))
                {
                    File.Delete(lnkPath);
                }
                return true;
            }
#pragma warning disable CA1031 // Best-effort shortcut removal.
            catch (Exception ex)
            {
                Log.Warning($"Falha ao remover atalho SendTo: {ex.Message}");
                return false;
            }
#pragma warning restore CA1031
        }
    }
}

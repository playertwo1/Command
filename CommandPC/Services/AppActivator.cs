using System.Runtime.InteropServices;
using Command.Lib.Input;

namespace Command.Services
{
    public partial class AppActivator : IAppActivator
    {
        [LibraryImport("USER32.DLL")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool SetForegroundWindow(System.IntPtr hWnd);

        [LibraryImport("USER32.DLL", EntryPoint = "FindWindowW", StringMarshalling = StringMarshalling.Utf16)]
        private static partial System.IntPtr FindWindow(string? lpClassName, string? lpWindowName);

        public void ActivateWindow(string? name)
        {
            if (string.IsNullOrEmpty(name)) return;
            var h = FindWindow(null, name);
            if (h != System.IntPtr.Zero)
                SetForegroundWindow(h);
        }

        /// <summary>
        /// Sintaxe do SendKeys (^ Ctrl, + Shift, % Alt, {ENTER}...) mais # = Win, enviada
        /// com SendInput. Sintaxe invalida lanca FormatException antes de apertar qualquer tecla.
        /// </summary>
        public void SendKeys(string keys)
        {
            if (string.IsNullOrEmpty(keys)) return;
            KeyboardInput.Send(KeySequence.Parse(keys));
        }

        public void LaunchApp(string path, string? arguments = null)
        {
            var startInfo = new System.Diagnostics.ProcessStartInfo
            {
                FileName = path,
                Arguments = arguments ?? "",
                UseShellExecute = true // Allows opening URLs and documents
            };
            System.Diagnostics.Process.Start(startInfo);
        }
    }
}

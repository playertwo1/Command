using System.Collections.Concurrent;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32;
using Microsoft.Extensions.Logging;

namespace Command.Services;

public sealed record InstalledApp(
    string Id,
    string Name,
    string Target,
    string? Arguments,
    string Kind,
    string? IconBase64 = null);
public static class InstalledAppIds
{
    public const string Prefix = "installed:";
    public static string Encode(string id) => Prefix + id;
    public static bool TryParse(string? value, out string id)
    {
        if (value?.StartsWith(Prefix, StringComparison.Ordinal) == true) { id = value[Prefix.Length..]; return id.Length > 0; }
        id = ""; return false;
    }
}
public interface IInstalledAppDiscoveryService
{
    IReadOnlyList<InstalledApp> Refresh();
    IReadOnlyList<InstalledApp> GetAll();
    InstalledApp? Find(string id);
    bool IsLaunchable(string id);
}

public interface IInstalledAppLauncher { void Launch(InstalledApp app); }
public sealed class ProcessInstalledAppLauncher : IInstalledAppLauncher
{
    public void Launch(InstalledApp app)
    {
        if (!InstalledAppLaunchPolicy.IsAllowed(app.Target, app.Arguments)) return;
        Process.Start(new ProcessStartInfo
        { FileName = app.Target, Arguments = app.Arguments ?? "", UseShellExecute = true });
    }
}

/// <summary>
/// A saved deck button is launchable from the paired phone. Shells, script hosts,
/// installers and internal utilities stay out of the catalog.
/// </summary>
public static class InstalledAppLaunchPolicy
{
    private static readonly HashSet<string> HostFiles = new(StringComparer.OrdinalIgnoreCase)
    {
        "cmd.exe", "command.com", "git-cmd.exe", "git-bash.exe",
        "powershell.exe", "powershell_ise.exe", "pwsh.exe",
        "wscript.exe", "cscript.exe", "mshta.exe",
        "hh.exe", "control.exe", "rundll32.exe", "mmc.exe", "msiexec.exe",
        "reg.exe", "regedit.exe", "wmic.exe", "conhost.exe", "bash.exe", "wsl.exe",
        "iediagcmd.exe", "wt.exe", "windowsterminal.exe", "openconsole.exe",
        "python.exe", "pythonw.exe", "python3.exe", "py.exe", "pyw.exe", "node.exe",
        "sh.exe", "mintty.exe",
        "ubuntu.exe", "debian.exe", "kali.exe", "opensuse.exe",
    };

    private static readonly string[] BlockedAumidMarkers =
    {
        "Microsoft.WindowsTerminal_", "Microsoft.PowerShell_", "Microsoft.PowerShellPreview_",
        "CanonicalGroupLimited.Ubuntu_",
        "CanonicalGroupLimited.Ubuntu", "PythonSoftwareFoundation.Python.",
        "OpenJS.NodeJS_", "Node.js Foundation.Node.js_",
        "TheDebianProject.DebianGNULinux_", "KaliLinux.KaliLinux_",
        "46932SUSE.openSUSELeap15.1_", "SUSE.openSUSELeap_",
    };

    private static readonly string[] ScriptExtensions =
    {
        ".bat", ".cmd", ".vbs", ".vbe", ".js", ".jse", ".wsf", ".wsh",
        ".ps1", ".psm1", ".psd1", ".psc1", ".hta", ".chm", ".msi", ".msp",
        ".msc", ".cpl", ".scr", ".reg", ".inf", ".dll",
    };

    public static bool IsAllowed(string? target, string? arguments)
    {
        if (string.IsNullOrWhiteSpace(target)) return false;
        var path = Environment.ExpandEnvironmentVariables(target.Trim().Trim('"'));
        if (IsBlockedTarget(path)) return false;
        return string.IsNullOrWhiteSpace(arguments) || !HasBlockedArguments(arguments);
    }

    private static bool IsBlockedTarget(string path)
    {
        var leaf = Path.GetFileName(path.TrimEnd('\\', '/'));
        if (leaf.Contains("iediagcmd", StringComparison.OrdinalIgnoreCase)) return true;
        if (path.Contains("uninstall", StringComparison.OrdinalIgnoreCase)) return true;
        if (leaf.StartsWith("unins", StringComparison.OrdinalIgnoreCase)) return true;
        if (IsHostName(leaf) || ContainsBlockedAumid(path)) return true;
        return HasScriptExtension(leaf);
    }

    private static bool HasBlockedArguments(string arguments)
    {
        if (arguments.Contains("uninstall", StringComparison.OrdinalIgnoreCase)) return true;
        if (arguments.Contains("iediagcmd", StringComparison.OrdinalIgnoreCase)) return true;
        if (arguments.Contains("Microsoft.PowerShell_", StringComparison.OrdinalIgnoreCase)
            || arguments.Contains("Microsoft.PowerShellPreview_", StringComparison.OrdinalIgnoreCase)) return true;
        foreach (var token in Tokens(arguments))
        {
            var cleaned = token.Trim().Trim('"');
            if (cleaned.Length == 0) continue;
            if (ContainsBlockedAumid(cleaned)) return true;
            if (cleaned.Contains("://", StringComparison.Ordinal))
            {
                var pathOnly = cleaned.Split('?', '#')[0].TrimEnd('/');
                if (HasScriptExtension(Path.GetFileName(pathOnly))) return true;
                continue;
            }
            if (cleaned.Contains("iediagcmd", StringComparison.OrdinalIgnoreCase)) return true;
            var leaf = Path.GetFileName(cleaned.TrimEnd('\\', '/'));
            if (IsHostName(leaf)) return true;
            if (leaf.StartsWith("unins", StringComparison.OrdinalIgnoreCase)) return true;
            if (HasScriptExtension(leaf)) return true;
        }
        return false;
    }

    private static bool IsHostName(string leaf)
    {
        var normalized = leaf.Trim().Trim('"');
        if (HostFiles.Contains(normalized)) return true;
        var extension = Path.GetExtension(normalized);
        if (extension.Equals(".exe", StringComparison.OrdinalIgnoreCase))
            normalized = normalized[..^extension.Length];
        return HostFiles.Any(host => Path.GetFileNameWithoutExtension(host)
            .Equals(normalized, StringComparison.OrdinalIgnoreCase));
    }

    private static bool ContainsBlockedAumid(string value) =>
        BlockedAumidMarkers.Any(marker => value.Contains(marker, StringComparison.OrdinalIgnoreCase));

    private static bool HasScriptExtension(string leaf)
    {
        var ext = Path.GetExtension(leaf);
        foreach (var blocked in ScriptExtensions)
            if (ext.Equals(blocked, StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }

    private static IEnumerable<string> Tokens(string arguments)
    {
        var current = new StringBuilder();
        var quoted = false;
        foreach (var ch in arguments)
        {
            if (ch == '"') { quoted = !quoted; continue; }
            if (!quoted && char.IsWhiteSpace(ch))
            {
                if (current.Length > 0) { yield return current.ToString(); current.Clear(); }
                continue;
            }
            current.Append(ch);
        }
        if (current.Length > 0) yield return current.ToString();
    }
}

public sealed class InstalledAppCatalogBuilder
{
    private readonly Func<string, bool> _fileExists;
    private readonly Func<string, string?, string?>? _iconExtractor;
    public InstalledAppCatalogBuilder(Func<string, bool>? fileExists = null, Func<string, string?, string?>? iconExtractor = null)
    {
        _fileExists = fileExists ?? File.Exists;
        _iconExtractor = iconExtractor;
    }
    private readonly Dictionary<string, InstalledApp> _byId = new(StringComparer.Ordinal);
    private readonly HashSet<string> _destinations = new(StringComparer.OrdinalIgnoreCase);
    public void Add(string name, string? target, string? args, string kind, string sourceIdentity)
    {
        if (string.IsNullOrWhiteSpace(name) || string.IsNullOrWhiteSpace(target)) return;
        target = Environment.ExpandEnvironmentVariables(target.Trim().Trim('"'));
        if (!InstalledAppLaunchPolicy.IsAllowed(target, args)) return;
        if (Path.IsPathRooted(target) && !_fileExists(target)) return;
        var destination = target + "\0" + (args ?? "");
        if (!_destinations.Add(destination)) return;
        // Source identity survives versioned executable path changes. A Windows registration
        // rename changes this identity; that migration case is surfaced as unavailable.
        var id = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(sourceIdentity.ToUpperInvariant()))).ToLowerInvariant();
        var icon = _iconExtractor?.Invoke(target, args);
        _byId[id] = new InstalledApp(id, name, target, args, kind, icon);
    }
    public IReadOnlyList<InstalledApp> Build() => _byId.Values.OrderBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase).ToArray();
}

/// <summary>Local-only inventory. Reads registered application launch points; never starts them.</summary>
public sealed class InstalledAppDiscoveryService : IInstalledAppDiscoveryService
{
    private readonly object _gate = new();
    private readonly ConcurrentDictionary<string, string?> _iconCache = new(StringComparer.OrdinalIgnoreCase);
    private List<InstalledApp> _cache = new();
    private bool _initialized;

    public IReadOnlyList<InstalledApp> Refresh()
    {
        var found = new InstalledAppCatalogBuilder(iconExtractor: ExtractIconCached);

        // Start Menu shortcuts first so friendly localized names win over raw App Paths exe names.
        var folders = new[]
        {
            Environment.GetFolderPath(Environment.SpecialFolder.StartMenu),
            Environment.GetFolderPath(Environment.SpecialFolder.CommonStartMenu)
        }.Where(Directory.Exists).Distinct(StringComparer.OrdinalIgnoreCase);
        var shellTypeWsh = Type.GetTypeFromProgID("WScript.Shell");
        dynamic? wshInstance = shellTypeWsh != null ? Activator.CreateInstance(shellTypeWsh) : null;
        try
        {
            if (wshInstance != null)
            {
                foreach (var folder in folders)
                {
                    foreach (var link in EnumerateLinks(folder))
                    {
                        dynamic? shortcut = null;
                        try
                        {
                            shortcut = wshInstance.CreateShortcut(link);
                            string target = shortcut.TargetPath;
                            string args = shortcut.Arguments;
                            var isStore = args.Contains("AppsFolder", StringComparison.OrdinalIgnoreCase)
                                || target.Contains("AppsFolder", StringComparison.OrdinalIgnoreCase);
                            var source = isStore ? "aumid:" + args : "start-menu:" + Path.GetRelativePath(folder, link);
                            Add(found, Path.GetFileNameWithoutExtension(link), target, args, isStore ? "Microsoft Store" : "Win32", source);
                        }
#pragma warning disable CA1031 // Best-effort WSH shortcut probe across arbitrary .lnk files
                        catch (Exception ex)
                        {
                            Lib.Log.Debug(ex, "AppDiscovery: falha ao ler atalho {Link}", link);
                        }
#pragma warning restore CA1031
                        finally
                        {
                            if (shortcut != null) MarshalFinalRelease(shortcut);
                        }
                    }
                }
            }
        }
        finally
        {
            if (wshInstance != null) MarshalFinalRelease(wshInstance);
        }

        foreach (var root in new[] { Registry.CurrentUser, Registry.LocalMachine })
        foreach (var view in new[] { RegistryView.Registry64, RegistryView.Registry32 })
        {
            try
            {
                using var baseKey = RegistryKey.OpenBaseKey(root.Name == Registry.CurrentUser.Name ? RegistryHive.CurrentUser : RegistryHive.LocalMachine, view);
                using var key = baseKey.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths");
                if (key == null) continue;
                foreach (var name in key.GetSubKeyNames())
                {
                    try
                    {
                        using var app = key.OpenSubKey(name);
                        var path = app?.GetValue(null) as string;
                        Add(found, Path.GetFileNameWithoutExtension(name), path, null, "Win32", "app-paths:" + name);
                    }
#pragma warning disable CA1031 // Best-effort per-app registry App Paths read
                    catch (Exception ex)
                    {
                        Lib.Log.Debug(ex, "AppDiscovery: falha ao ler chave App Paths {Name}", name);
                    }
#pragma warning restore CA1031
                }
            }
#pragma warning disable CA1031 // Best-effort registry hive/view probe
            catch (Exception ex)
            {
                Lib.Log.Debug(ex, "AppDiscovery: falha ao abrir App Paths em {Root} ({View})", root.Name, view);
            }
#pragma warning restore CA1031
        }

        // AppsFolder is Windows' registered launch surface for packaged (Store/MSIX) apps.
        // Reading item metadata does not activate the item; activation is deferred to the
        // saved button's provider.
        try
        {
            var shellType = Type.GetTypeFromProgID("Shell.Application");
            if (shellType != null)
            {
                dynamic? shell = null;
                dynamic? folder = null;
                dynamic? items = null;
                try
                {
                    shell = Activator.CreateInstance(shellType);
                    folder = shell?.Namespace("shell:AppsFolder");
                    items = folder?.Items();
                    if (items != null)
                    {
                        foreach (dynamic item in items)
                        {
                            try
                            {
                                string aumid = item.Path;
                                string name = item.Name;
                                if (string.IsNullOrWhiteSpace(aumid) || string.IsNullOrWhiteSpace(name) || !aumid.Contains('!')) continue;
                                Add(found, name, "explorer.exe", "shell:AppsFolder\\" + aumid, "Microsoft Store", "aumid:" + aumid);
                            }
#pragma warning disable CA1031 // Best-effort COM Shell AppsFolder item read
                            catch (Exception ex)
                            {
                                Lib.Log.Debug(ex, "AppDiscovery: falha ao ler item de AppsFolder");
                            }
#pragma warning restore CA1031
                            finally
                            {
                                MarshalFinalRelease(item);
                            }
                        }
                    }
                }
                finally
                {
                    if (items != null) MarshalFinalRelease(items);
                    if (folder != null) MarshalFinalRelease(folder);
                    if (shell != null) MarshalFinalRelease(shell);
                }
            }
        }
#pragma warning disable CA1031 // Best-effort COM Shell AppsFolder enumeration
        catch (Exception ex)
        {
            Lib.Log.Debug(ex, "AppDiscovery: falha ao enumerar AppsFolder");
        }
#pragma warning restore CA1031
        lock (_gate) { _cache = found.Build().ToList(); _initialized = true; }
        return GetAll();
    }

    private string? ExtractIconCached(string target, string? args)
    {
        var key = target + "\0" + (args ?? "");
        return _iconCache.GetOrAdd(key, _ => TryExtractNativeIconDataUri(target, args));
    }

    internal static string? TryExtractNativeIconDataUri(string target, string? args)
    {
        try
        {
            if (!string.IsNullOrWhiteSpace(args))
            {
                var idx = args.IndexOf("shell:AppsFolder\\", StringComparison.OrdinalIgnoreCase);
                if (idx >= 0)
                {
                    var parsingPath = args[idx..].Trim().Trim('"');
                    return TryExtractShellImageDataUri(parsingPath);
                }
            }

            if (Path.IsPathRooted(target) && File.Exists(target))
            {
                using var icon = Icon.ExtractAssociatedIcon(target);
                if (icon != null)
                {
                    using var bmp = icon.ToBitmap();
                    return EncodePngDataUri(bmp);
                }
                return TryExtractShellImageDataUri(target);
            }
        }
#pragma warning disable CA1031 // Best-effort icon extraction falls back to default icon
        catch (Exception ex)
        {
            Lib.Log.Debug(ex, "AppDiscovery: falha ao extrair icone de {Target}", target);
        }
#pragma warning restore CA1031
        return null;
    }

    private static string? TryExtractShellImageDataUri(string parsingPath)
    {
        var iid = new Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b");
        IShellItemImageFactory? factory = null;
        var hBitmap = IntPtr.Zero;
        try
        {
            var hr = SHCreateItemFromParsingName(parsingPath, IntPtr.Zero, ref iid, out factory);
            if (hr != 0 || factory == null) return null;
            // SIIGBF_RESIZETOFIT (0x00) extracts packaged Store/MSIX and Win32 shell icons cleanly.
            hr = factory.GetImage(new NativeSize(32, 32), 0x00, out hBitmap);
            if (hr != 0 || hBitmap == IntPtr.Zero) return null;
            using var bmp = Image.FromHbitmap(hBitmap);
            return EncodePngDataUri(bmp);
        }
#pragma warning disable CA1031 // Best-effort COM IShellItemImageFactory extraction
        catch (Exception ex)
        {
            Lib.Log.Debug(ex, "AppDiscovery: falha ao extrair imagem shell de {Path}", parsingPath);
            return null;
        }
#pragma warning restore CA1031
        finally
        {
            if (hBitmap != IntPtr.Zero) DeleteObject(hBitmap);
            if (factory != null) MarshalFinalRelease(factory);
        }
    }

    private static string EncodePngDataUri(Image image)
    {
        using var ms = new MemoryStream();
        image.Save(ms, ImageFormat.Png);
        return "data:image/png;base64," + Convert.ToBase64String(ms.ToArray());
    }

    [ComImport]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    [Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b")]
    private interface IShellItemImageFactory
    {
        [PreserveSig]
        int GetImage(NativeSize size, int flags, out IntPtr phbm);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeSize
    {
        public int cx;
        public int cy;
        public NativeSize(int cx, int cy) { this.cx = cx; this.cy = cy; }
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = true)]
    private static extern int SHCreateItemFromParsingName(
        string pszPath,
        IntPtr pbc,
        ref Guid riid,
        out IShellItemImageFactory? ppv);

    [DllImport("gdi32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DeleteObject(IntPtr hObject);

    public IReadOnlyList<InstalledApp> GetAll()
    {
        lock (_gate) if (_initialized) return _cache.ToArray();
        return Refresh();
    }
    public InstalledApp? Find(string id)
    {
        var app = GetAll().FirstOrDefault(a => string.Equals(a.Id, id, StringComparison.Ordinal));
        return app != null && IsDestinationPresent(app) && InstalledAppLaunchPolicy.IsAllowed(app.Target, app.Arguments) ? app : null;
    }
    public bool IsLaunchable(string id) => Find(id) != null;
    private static bool IsDestinationPresent(InstalledApp app) =>
        !Path.IsPathRooted(app.Target) || File.Exists(app.Target);
    private static void MarshalFinalRelease(object? value)
    {
        if (value != null && Marshal.IsComObject(value)) Marshal.FinalReleaseComObject(value);
    }
    private static IEnumerable<string> EnumerateLinks(string folder)
    {
        string[] links;
        string[] dirs;
        try { links = Directory.GetFiles(folder, "*.lnk"); dirs = Directory.GetDirectories(folder); }
        catch (UnauthorizedAccessException) { yield break; }
        catch (IOException) { yield break; }
        foreach (var link in links) yield return link;
        foreach (var dir in dirs)
            foreach (var link in EnumerateLinks(dir)) yield return link;
    }
    private static void Add(InstalledAppCatalogBuilder found, string name, string? target, string? args, string kind, string sourceIdentity) =>
        found.Add(name, target, args, kind, sourceIdentity);
}

public sealed class InstalledAppInventoryRefreshWorker : Microsoft.Extensions.Hosting.BackgroundService
{
    private readonly IInstalledAppDiscoveryService _apps;
    private readonly Microsoft.Extensions.Logging.ILogger<InstalledAppInventoryRefreshWorker> _logger;
    public InstalledAppInventoryRefreshWorker(IInstalledAppDiscoveryService apps,
        Microsoft.Extensions.Logging.ILogger<InstalledAppInventoryRefreshWorker> logger)
    { _apps = apps; _logger = logger; }
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        // Keep COM/registry enumeration out of button presses and application startup.
        await Task.Delay(TimeSpan.FromSeconds(5), stoppingToken);
        while (!stoppingToken.IsCancellationRequested)
        {
            try { _apps.Refresh(); }
#pragma warning disable CA1031 // Background inventory refresh loop must stay alive
            catch (Exception ex) { _logger.LogWarning(ex, "Installed app inventory refresh failed"); }
#pragma warning restore CA1031
            await Task.Delay(TimeSpan.FromMinutes(1), stoppingToken);
        }
    }
}

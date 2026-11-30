using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32;
using Microsoft.Extensions.Logging;

namespace Command.Services;

public sealed record InstalledApp(string Id, string Name, string Target, string? Arguments, string Kind);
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
        "iediagcmd.exe", "wt.exe", "windowsterminal.exe",
        "python.exe", "pythonw.exe", "python3.exe", "node.exe",
        "ubuntu.exe", "debian.exe", "kali.exe", "opensuse.exe",
    };

    private static readonly string[] BlockedAumidMarkers =
    {
        "Microsoft.WindowsTerminal_", "CanonicalGroupLimited.Ubuntu_",
        "CanonicalGroupLimited.Ubuntu", "PythonSoftwareFoundation.Python.",
        "OpenJS.NodeJS_", "Node.js Foundation.Node.js_",
        "TheDebianProject.DebianGNULinux_", "KaliLinux.KaliLinux_",
        "46932SUSE.openSUSELeap15.1_", "SUSE.openSUSELeap_",
    };

    private static readonly string[] ScriptExtensions =
    {
        ".bat", ".cmd", ".vbs", ".vbe", ".js", ".jse", ".wsf", ".wsh",
        ".ps1", ".psm1", ".psd1", ".psc1", ".hta", ".chm", ".msi", ".msp",
        ".msc", ".cpl", ".scr", ".reg", ".inf",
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
    public InstalledAppCatalogBuilder(Func<string, bool>? fileExists = null) => _fileExists = fileExists ?? File.Exists;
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
        _byId[id] = new InstalledApp(id, name, target, args, kind);
    }
    public IReadOnlyList<InstalledApp> Build() => _byId.Values.OrderBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase).ToArray();
}

/// <summary>Local-only inventory. Reads registered application launch points; never starts them.</summary>
public sealed class InstalledAppDiscoveryService : IInstalledAppDiscoveryService
{
    private readonly object _gate = new();
    private List<InstalledApp> _cache = new();
    private bool _initialized;

    public IReadOnlyList<InstalledApp> Refresh()
    {
        var found = new InstalledAppCatalogBuilder();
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
                    catch { }
                }
            }
            catch { }
        }

        var folders = new[]
        {
            Environment.GetFolderPath(Environment.SpecialFolder.StartMenu),
            Environment.GetFolderPath(Environment.SpecialFolder.CommonStartMenu)
        }.Where(Directory.Exists).Distinct(StringComparer.OrdinalIgnoreCase);
        foreach (var folder in folders)
        {
            foreach (var link in EnumerateLinks(folder))
            {
                try
                {
                    var shell = Type.GetTypeFromProgID("WScript.Shell");
                    if (shell == null) continue;
                    dynamic instance = Activator.CreateInstance(shell)!;
                    dynamic shortcut = instance.CreateShortcut(link);
                    string target = shortcut.TargetPath;
                    string args = shortcut.Arguments;
                    MarshalFinalRelease(instance);
                    var isStore = args.Contains("AppsFolder", StringComparison.OrdinalIgnoreCase) || target.Contains("AppsFolder", StringComparison.OrdinalIgnoreCase);
                    var source = isStore ? "aumid:" + args : "start-menu:" + Path.GetRelativePath(folder, link);
                    Add(found, Path.GetFileNameWithoutExtension(link), target, args, isStore ? "Microsoft Store" : "Win32", source);
                }
                catch { }
            }
        }

        // AppsFolder is Windows' registered launch surface for packaged (Store/MSIX) apps.
        // Reading item metadata does not activate the item; activation is deferred to the
        // saved button's provider.
        try
        {
            var shellType = Type.GetTypeFromProgID("Shell.Application");
            if (shellType != null)
            {
                dynamic shell = Activator.CreateInstance(shellType)!;
                dynamic folder = shell.Namespace("shell:AppsFolder");
                dynamic items = folder.Items();
                foreach (dynamic item in items)
                {
                    try
                    {
                        string aumid = item.Path;
                        string name = item.Name;
                        if (string.IsNullOrWhiteSpace(aumid) || string.IsNullOrWhiteSpace(name) || !aumid.Contains('!')) continue;
                        Add(found, name, "explorer.exe", "shell:AppsFolder\\" + aumid, "Microsoft Store", "aumid:" + aumid);
                    }
                    catch { }
                }
                MarshalFinalRelease(items);
                MarshalFinalRelease(folder);
                MarshalFinalRelease(shell);
            }
        }
        catch { }
        lock (_gate) { _cache = found.Build().ToList(); _initialized = true; }
        return GetAll();
    }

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
    private static void MarshalFinalRelease(object value) { if (System.Runtime.InteropServices.Marshal.IsComObject(value)) System.Runtime.InteropServices.Marshal.FinalReleaseComObject(value); }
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
            catch (Exception ex) { _logger.LogWarning(ex, "Installed app inventory refresh failed"); }
            await Task.Delay(TimeSpan.FromMinutes(1), stoppingToken);
        }
    }
}

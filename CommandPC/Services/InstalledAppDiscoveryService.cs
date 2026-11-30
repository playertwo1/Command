using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32;

namespace Command.Services;

public sealed record InstalledApp(string Id, string Name, string Target, string? Arguments, string Kind);
public interface IInstalledAppDiscoveryService
{
    IReadOnlyList<InstalledApp> Refresh();
    IReadOnlyList<InstalledApp> GetAll();
    InstalledApp? Find(string id);
}

/// <summary>Local-only inventory. Reads registered application launch points; never starts them.</summary>
public sealed class InstalledAppDiscoveryService : IInstalledAppDiscoveryService
{
    private readonly object _gate = new();
    private List<InstalledApp> _cache = new();

    public IReadOnlyList<InstalledApp> Refresh()
    {
        var found = new Dictionary<string, InstalledApp>(StringComparer.OrdinalIgnoreCase);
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
                        Add(found, Path.GetFileNameWithoutExtension(name), path, null, "Win32");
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
                    Add(found, Path.GetFileNameWithoutExtension(link), target, args, isStore ? "Microsoft Store" : "Win32");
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
                        Add(found, name, "explorer.exe", "shell:AppsFolder\\" + aumid, "Microsoft Store");
                    }
                    catch { }
                }
                MarshalFinalRelease(items);
                MarshalFinalRelease(folder);
                MarshalFinalRelease(shell);
            }
        }
        catch { }
        lock (_gate) _cache = found.Values.OrderBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
        return GetAll();
    }

    public IReadOnlyList<InstalledApp> GetAll() { lock (_gate) return _cache.ToArray(); }
    public InstalledApp? Find(string id) { lock (_gate) return _cache.FirstOrDefault(a => a.Id == id); }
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
    private static void Add(Dictionary<string, InstalledApp> found, string name, string? target, string? args, string kind)
    {
        if (string.IsNullOrWhiteSpace(name) || string.IsNullOrWhiteSpace(target)) return;
        target = Environment.ExpandEnvironmentVariables(target.Trim().Trim('"'));
        if (target.EndsWith(".cmd", StringComparison.OrdinalIgnoreCase) || target.EndsWith(".bat", StringComparison.OrdinalIgnoreCase) || target.Contains("uninstall", StringComparison.OrdinalIgnoreCase)) return;
        if (Path.IsPathRooted(target) && !File.Exists(target)) return;
        var canonical = target + "\0" + (args ?? "");
        var id = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(canonical))).ToLowerInvariant();
        found.TryAdd(id, new InstalledApp(id, name, target, args, kind));
    }
}

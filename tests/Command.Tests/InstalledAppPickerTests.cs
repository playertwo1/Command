using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using Command.Actions;
using Command.Actions.Providers;
using Command.Controllers;
using Command.Hubs;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests;

public sealed class InstalledAppPickerTests
{
    private sealed class FakeInventory(params InstalledApp[] apps) : IInstalledAppDiscoveryService
    {
        private List<InstalledApp> _apps = apps.ToList();
        public int Refreshes { get; private set; }
        public int Reads { get; private set; }
        public IReadOnlyList<InstalledApp> Refresh() { Refreshes++; return _apps.ToArray(); }
        public IReadOnlyList<InstalledApp> GetAll() { Reads++; return _apps.ToArray(); }
        public InstalledApp? Find(string id) => _apps.FirstOrDefault(a => a.Id == id);
        public bool IsLaunchable(string id) => Find(id) != null;
        public void Remove(string id) => _apps.RemoveAll(a => a.Id == id);
    }

    private sealed class FakeLauncher : IInstalledAppLauncher
    {
        public List<InstalledApp> Launched { get; } = new();
        public void Launch(InstalledApp app) => Launched.Add(app);
    }

    private static CatalogAppProvider Provider(FakeInventory inventory, FakeLauncher launcher, IAppCatalogService? legacy = null) =>
        new(legacy ?? Mock.Of<IAppCatalogService>(), inventory, launcher);

    private static Command.Actions.ActionContext Context(string id) => new(new DeckAction
    {
        Type = "catalog_app",
        Parameters = new() { ["appId"] = id }
    }, "button-1", (_, _) => Task.CompletedTask);

    [Fact]
    public void CatalogSupportsWin32StoreHomonymsAndDeduplicatesDestination()
    {
        var builder = new InstalledAppCatalogBuilder();
        builder.Add("Editor", "editor.exe", null, "Win32", "app-paths:editor.exe");
        builder.Add("Editor", "explorer.exe", @"shell:AppsFolder\Editor_123!App", "Microsoft Store", "aumid:Editor_123!App");
        builder.Add("Editor duplicate", "editor.exe", null, "Win32", "start-menu:Editor.lnk");
        var items = builder.Build();
        Assert.Equal(2, items.Count);
        Assert.Contains(items, a => a.Kind == "Win32" && a.Name == "Editor");
        Assert.Contains(items, a => a.Kind == "Microsoft Store");
        Assert.NotEqual(items[0].Id, items[1].Id);
    }

    [Fact]
    public async Task DiscoveryAndSelectionNeverLaunch_UntilSavedActionIsExecuted()
    {
        var win32 = new InstalledApp("w1", "Editor", "editor.exe", null, "Win32");
        var store = new InstalledApp("s1", "Editor", "explorer.exe", @"shell:AppsFolder\Editor_123!App", "Microsoft Store");
        var inventory = new FakeInventory(win32, store);
        var launcher = new FakeLauncher();
        var options = inventory.GetAll();
        Assert.Equal(2, options.Count);
        Assert.Empty(launcher.Launched);
        await Provider(inventory, launcher).ExecuteAsync(Context(InstalledAppIds.Encode("s1")));
        Assert.Same(store, Assert.Single(launcher.Launched));
    }

    [Fact]
    public async Task RemovedAppIsNotLaunched_AndOldAllowlistedIdsStillUseLegacyCatalog()
    {
        var inventory = new FakeInventory(new InstalledApp("gone", "App", "app.exe", null, "Win32"));
        var launcher = new FakeLauncher();
        inventory.Remove("gone");
        await Provider(inventory, launcher).ExecuteAsync(Context(InstalledAppIds.Encode("gone")));
        Assert.Empty(launcher.Launched);

        var legacy = new Mock<IAppCatalogService>();
        legacy.Setup(s => s.LaunchAsync("obsidian")).ReturnsAsync(new AppOperationResult { Success = true });
        await Provider(inventory, launcher, legacy.Object).ExecuteAsync(Context("obsidian"));
        legacy.Verify(s => s.LaunchAsync("obsidian"), Times.Once);
        Assert.Empty(launcher.Launched);
    }

    [Fact]
    public async Task SavedProfileRoundTripsStableAppId_AndOnlyPressLaunchesIt()
    {
        var app = new InstalledApp("sha-id", "Editor", "editor.exe", null, "Win32");
        var inventory = new FakeInventory(app);
        var launcher = new FakeLauncher();
        var selected = InstalledAppIds.Encode(app.Id);
        var profile = new DeckProfile
        {
            Id = "p",
            Buttons = { new DeckButton
            { Id = "b", Action = new DeckAction { Type = "catalog_app", Parameters = new() { ["appId"] = selected } } } }
        };
        var persisted = System.Text.Json.JsonSerializer.Deserialize<DeckProfile>(System.Text.Json.JsonSerializer.Serialize(profile))!;
        Assert.Empty(launcher.Launched);
        await Provider(inventory, launcher).ExecuteAsync(Context(persisted.Buttons[0].Action!.Parameters["appId"]));
        Assert.Same(app, Assert.Single(launcher.Launched));
    }

    [Fact]
    public void VersionedPathDoesNotChangeId_WhenRegistrationIdentityIsStable()
    {
        var first = new InstalledAppCatalogBuilder(_ => true);
        var next = new InstalledAppCatalogBuilder(_ => true);
        first.Add("App", @"C:\Apps\1.0\app.exe", null, "Win32", "app-paths:app.exe");
        next.Add("App", @"C:\Apps\2.0\app.exe", null, "Win32", "app-paths:app.exe");
        Assert.Equal(Assert.Single(first.Build()).Id, Assert.Single(next.Build()).Id);
    }

    [Fact]
    public void DiscoveredIdsArePrivileged_ButLegacyAuthorizedIdsAndManualPathRemainCompatible()
    {
        Assert.True(ActionPolicy.IsPrivileged(new DeckAction { Type = "catalog_app", Parameters = new() { ["appId"] = InstalledAppIds.Encode("hash") } }));
        Assert.False(ActionPolicy.IsPrivileged(new DeckAction { Type = "catalog_app", Parameters = new() { ["appId"] = "obsidian" } }));
        Assert.True(ActionPolicy.IsPrivileged(new DeckAction { Type = "launch_app", Parameters = new() { ["path"] = "notepad.exe" } }));
        var incoming = new DeckProfile
        {
            Id = "p",
            Buttons = { new DeckButton { Id = "b", Action = new DeckAction
                { Type = "catalog_app", Parameters = new() { ["appId"] = InstalledAppIds.Encode("invented") } } } }
        };
        Assert.NotNull(ActionPolicy.FindRemoteViolation(incoming, null));
    }

    [Theory]
    [InlineData("192.168.1.42")]
    [InlineData("100.100.1.2")]
    [InlineData("127.0.0.1")]
    public void OnlyAuthenticatedCallersSeeInventory_FromAnyOrigin(string origin)
    {
        var inventory = new FakeInventory(
            new InstalledApp("same-win", "Same App", "same.exe", null, "Win32"),
            new InstalledApp("same-store", "Same App", "explorer.exe", @"shell:AppsFolder\same!App", "Microsoft Store"));
        var launcher = new FakeLauncher();
        var catalog = Mock.Of<IAppCatalogService>();
        var provider = Provider(inventory, launcher, catalog);
        var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, new IActionProvider[] { provider });
        var controller = new ActionsController(executor);
        controller.ControllerContext = ContextFor(IPAddress.Loopback, authenticated: false);

        Assert.IsType<ForbidResult>(controller.InstalledApps(inventory));
        Assert.IsType<ForbidResult>(controller.RefreshInstalledApps(inventory));
        Assert.Equal(0, inventory.Refreshes);
        Assert.Equal(0, inventory.Reads);
        var anonymous = Assert.IsType<OkObjectResult>(controller.Schema().Result).Value as List<ActionSchema>;
        var anonymousPicker = Assert.Single(anonymous!, s => s.Type == "catalog_app");
        Assert.Equal("/api/apps", Assert.Single(anonymousPicker.Fields).OptionsSource);

        // Celular pareado: a origem que o Kestrel vê é o IP de LAN ou Tailscale, nunca loopback.
        controller.ControllerContext = ContextFor(IPAddress.Parse(origin));
        var local = Assert.IsType<OkObjectResult>(controller.Schema().Result).Value as List<ActionSchema>;
        var localPicker = Assert.Single(local!, s => s.Type == "catalog_app");
        Assert.Equal("/api/installed-apps", Assert.Single(localPicker.Fields).OptionsSource);
        Assert.DoesNotContain(local!, s => s.Type == "installed_app");
        var options = Assert.IsType<List<FieldOption>>(Assert.IsType<OkObjectResult>(controller.InstalledApps(inventory)).Value);
        Assert.Equal(1, inventory.Reads);
        Assert.Equal(2, options.Count);
        Assert.Equal(2, options.Select(o => o.Label).Distinct().Count());
        Assert.DoesNotContain(options, o => o.Label.Contains(".exe") || o.Label.Contains("AppsFolder"));
        Assert.IsType<OkObjectResult>(controller.RefreshInstalledApps(inventory));
        Assert.Equal(1, inventory.Refreshes);
    }

    [Fact]
    public async Task PressingSavedButtonForRemovedAppReturnsNotFoundFeedback()
    {
        var inventory = new FakeInventory();
        var config = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance);
        var profile = new DeckProfile
        {
            Id = "installed-picker-regression",
            Buttons = { new DeckButton
        {
            Id = "missing-app-button", Action = new DeckAction { Type = "catalog_app",
                Parameters = new() { ["appId"] = InstalledAppIds.Encode("removed") } }
        } }
        };
        var cache = typeof(StreamDeckConfigService).GetField("_cache", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!;
        cache.SetValue(config, new List<DeckProfile> { profile });
        var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, Array.Empty<IActionProvider>());
        var controller = new StreamDeckController(config, executor,
            NullLogger<StreamDeckController>.Instance, Mock.Of<IHubContext<DeckHub>>(),
            new ButtonToggleService(NullLogger<ButtonToggleService>.Instance), inventory)
        {
            ControllerContext = ContextFor(IPAddress.Parse("192.168.1.42"))
        };

        var response = await controller.PressButton(new PressRequest { ProfileId = profile.Id, ButtonId = "missing-app-button" });
        Assert.IsType<ConflictObjectResult>(response);
    }

    [Theory]
    [InlineData(@"C:\Windows\System32\cmd.exe", null)]
    [InlineData("cmd.exe", "/c calc")]
    [InlineData(@"C:\Program Files\Git\git-cmd.exe", null)]
    [InlineData("cmd.exe", "/k \"C:\\tools\\run.bat\"")]
    [InlineData("command.com", null)]
    [InlineData(@"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe", "-c Get-Date")]
    [InlineData("powershell.exe", "-Command Get-Date")]
    [InlineData("powershell_ise.exe", null)]
    [InlineData(@"C:\Program Files\PowerShell\7\pwsh.exe", "-File script.ps1")]
    [InlineData("pwsh.exe", "-c Get-Date")]
    [InlineData("explorer.exe", @"shell:AppsFolder\Microsoft.PowerShell_8wekyb3d8bbwe!App")]
    [InlineData("explorer.exe", @"shell:AppsFolder\Microsoft.PowerShellPreview_8wekyb3d8bbwe!App")]
    [InlineData("wscript.exe", "script.vbs")]
    [InlineData("cscript.exe", "//nologo script.vbs")]
    [InlineData("mshta.exe", "page.hta")]
    [InlineData(@"C:\tools\run.bat", null)]
    [InlineData(@"C:\tools\run.cmd", null)]
    [InlineData(@"C:\tools\run.vbs", null)]
    [InlineData(@"C:\tools\run.ps1", null)]
    [InlineData(@"C:\tools\page.hta", null)]
    [InlineData(@"C:\tools\run.js", null)]
    [InlineData("control.exe", null)]
    [InlineData("rundll32.exe", "shell32.dll,Control_RunDLL")]
    [InlineData("hh.exe", @"C:\help\app.chm")]
    [InlineData(@"C:\help\app.chm", null)]
    [InlineData(@"C:\Windows\System32\iediagcmd.exe", null)]
    [InlineData("IEDIAGCMD", null)]
    [InlineData(@"C:\Apps\Foo\unins000.exe", null)]
    [InlineData(@"C:\Apps\Foo\Uninstall.exe", null)]
    [InlineData(@"C:\Apps\Foo\app.exe", "/uninstall")]
    [InlineData("msiexec.exe", "/x {GUID}")]
    [InlineData("mmc.exe", "services.msc")]
    [InlineData(@"C:\Windows\System32\services.msc", null)]
    [InlineData("regedit.exe", null)]
    [InlineData("wsl.exe", null)]
    [InlineData("bash.exe", null)]
    [InlineData("wt", null)]
    [InlineData(@"C:\Program Files\WindowsApps\Microsoft.WindowsTerminal_1.0\wt.exe", null)]
    [InlineData("Git-Bash.EXE", null)]
    [InlineData(@"C:\Program Files\Git\git-bash.exe", "--cd-to-home")]
    [InlineData("wsl", null)]
    [InlineData("python", "-i")]
    [InlineData(@"C:\Python\Python312\python.exe", "-c print(1)")]
    [InlineData("NODE.EXE", "--Interactive")]
    [InlineData("node", null)]
    [InlineData("editor.exe", "\"C:\\tools\\PYTHON.EXE\" -c print(1)")]
    [InlineData("editor.exe", "--launch \"node.exe\" --Interactive")]
    [InlineData("explorer.exe", @"shell:AppsFolder\Microsoft.WindowsTerminal_8wekyb3d8bbwe!App")]
    [InlineData("explorer.exe", @"shell:AppsFolder\mIcRoSoFt.WiNdOwStErMiNaL_8wekyb3d8bbwe!App")]
    [InlineData("explorer.exe", @"shell:AppsFolder\CanonicalGroupLimited.Ubuntu_79rhkp1fndgsc!ubuntu")]
    [InlineData("explorer.exe", @"shell:AppsFolder\TheDebianProject.DebianGNULinux_abc!Debian")]
    [InlineData("explorer.exe", @"shell:AppsFolder\PythonSoftwareFoundation.Python.3.12_qbz5n2kfra8p0!Python")]
    [InlineData("editor.exe", "--open \"C:\\TOOLS\\Git-Bash.EXE\" --cd-to-home")]
    [InlineData("editor.exe", "powershell -c Get-Date")]
    [InlineData("editor.exe", @"C:\tools\run.bat")]
    [InlineData("editor.exe", "wscript C:\\tools\\script.vbs")]
    [InlineData("editor.exe", "https://cdn.example.com/setup.bat")]
    [InlineData("dfshim.dll", null)]
    [InlineData(@"C:\Windows\System32\dfshim.dll", null)]
    [InlineData("py.exe", "-c print(1)")]
    [InlineData("pyw.exe", null)]
    [InlineData("sh.exe", null)]
    [InlineData("mintty.exe", null)]
    [InlineData("openconsole.exe", null)]
    public void UnsafeTargetsStayOutOfTheCatalog(string target, string? args)
    {
        var builder = new InstalledAppCatalogBuilder(_ => true);
        builder.Add("Dangerous", target, args, "Win32", "fixture:" + target + (args ?? ""));
        Assert.Empty(builder.Build());
    }

    [Theory]
    [InlineData("notepad.exe", null, "Win32")]
    [InlineData(@"C:\Program Files\VideoLAN\VLC\vlc.exe", null, "Win32")]
    [InlineData("editor.exe", "--new-window", "Win32")]
    [InlineData("editor.exe", "-c", "Win32")]
    [InlineData("editor.exe", "/k", "Win32")]
    [InlineData(@"C:\Apps\2.0\app.exe", null, "Win32")]
    [InlineData("explorer.exe", @"shell:AppsFolder\Editor_123!App", "Microsoft Store")]
    [InlineData("explorer.exe", @"shell:AppsFolder\windows.immersivecontrolpanel_cw5n1h2txyewy!microsoft.windows.immersivecontrolpanel", "Microsoft Store")]
    [InlineData("explorer.exe", @"shell:AppsFolder\SpotifyAB.SpotifyMusic_zpdnekdrzrea0!Spotify", "Microsoft Store")]
    [InlineData("explorer.exe", @"shell:AppsFolder\WhatsApp.WhatsApp_8wekyb3d8bbwe!App", "Microsoft Store")]
    [InlineData("Code.exe", "https://example.com", "Win32")]
    public void LegitimateAppsAndStoreTargetsStayInTheCatalog(string target, string? args, string kind)
    {
        var builder = new InstalledAppCatalogBuilder(_ => true);
        builder.Add("App", target, args, kind, "fixture:" + target);
        var item = Assert.Single(builder.Build());
        Assert.Equal(kind, item.Kind);
        Assert.Equal("App", item.Name);
    }

    [Fact]
    public async Task PairedPressLaunchesLegitimateApp_AndRefusesShellShortcut()
    {
        var good = new InstalledApp("good", "Editor", "editor.exe", null, "Win32");
        var evil = new InstalledApp("evil", "Prompt", @"C:\Windows\System32\cmd.exe", "/k C:\\tools\\run.bat", "Win32");
        var inventory = new FakeInventory(good, evil);
        var launcher = new FakeLauncher();
        var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, new IActionProvider[] { Provider(inventory, launcher) });
        var config = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance);
        var profile = new DeckProfile
        {
            Id = "paired-filter",
            Buttons =
        {
            new DeckButton { Id = "good", Action = new DeckAction { Type = "catalog_app", Parameters = new() { ["appId"] = InstalledAppIds.Encode("good") } } },
            new DeckButton { Id = "evil", Action = new DeckAction { Type = "catalog_app", Parameters = new() { ["appId"] = InstalledAppIds.Encode("evil") } } },
        }
        };
        typeof(StreamDeckConfigService).GetField("_cache", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!
            .SetValue(config, new List<DeckProfile> { profile });
        var controller = new StreamDeckController(config, executor,
            NullLogger<StreamDeckController>.Instance, Mock.Of<IHubContext<DeckHub>>(),
            new ButtonToggleService(NullLogger<ButtonToggleService>.Instance), inventory)
        { ControllerContext = ContextFor(IPAddress.Parse("192.168.1.42")) };

        Assert.IsType<OkResult>(await controller.PressButton(new PressRequest { ProfileId = profile.Id, ButtonId = "good" }));
        Assert.Same(good, Assert.Single(launcher.Launched));
        Assert.IsType<ConflictObjectResult>(await controller.PressButton(new PressRequest { ProfileId = profile.Id, ButtonId = "evil" }));
        Assert.Same(good, Assert.Single(launcher.Launched));
    }

    [Theory]
    [InlineData("wt.exe")]
    [InlineData("git-bash.exe")]
    [InlineData("wsl.exe")]
    [InlineData("python.exe")]
    [InlineData("node.exe")]
    public async Task PairedPressRejectsInjectedShellHostEvenIfInventoryContainsIt(string target)
    {
        var evil = new InstalledApp("evil", "Apparently harmless", target, null, "Win32");
        var inventory = new FakeInventory(evil);
        var launcher = new FakeLauncher();
        var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, new IActionProvider[] { Provider(inventory, launcher) });
        var config = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance);
        var profile = new DeckProfile
        {
            Id = "paired-host-filter",
            Buttons = { new DeckButton
        {
            Id = "evil", Action = new DeckAction { Type = "catalog_app", Parameters = new() { ["appId"] = InstalledAppIds.Encode("evil") } }
        } }
        };
        typeof(StreamDeckConfigService).GetField("_cache", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!
            .SetValue(config, new List<DeckProfile> { profile });
        var controller = new StreamDeckController(config, executor,
            NullLogger<StreamDeckController>.Instance, Mock.Of<IHubContext<DeckHub>>(),
            new ButtonToggleService(NullLogger<ButtonToggleService>.Instance), inventory)
        { ControllerContext = ContextFor(IPAddress.Parse("192.168.1.42")) };

        Assert.IsType<ConflictObjectResult>(await controller.PressButton(new PressRequest { ProfileId = profile.Id, ButtonId = "evil" }));
        Assert.Empty(launcher.Launched);
    }

    [Fact]
    public void CatalogBuilderIncludesNativeIconWhenAvailableAndFallsBackToNull()
    {
        var builder = new InstalledAppCatalogBuilder(
            _ => true,
            (target, _) => target.EndsWith("editor.exe", StringComparison.OrdinalIgnoreCase)
                ? "data:image/png;base64,iVBORw0KGgo="
                : null);
        builder.Add("Editor", @"C:\Apps\editor.exe", null, "Win32", "app-paths:editor.exe");
        builder.Add("Store App", "explorer.exe", @"shell:AppsFolder\Store_123!App", "Microsoft Store", "aumid:Store_123!App");
        var built = builder.Build();
        var inventory = new FakeInventory(built.ToArray());
        var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, Array.Empty<IActionProvider>());
        var controller = new ActionsController(executor)
        {
            ControllerContext = ContextFor(IPAddress.Loopback)
        };

        var options = Assert.IsType<List<FieldOption>>(Assert.IsType<OkObjectResult>(controller.InstalledApps(inventory)).Value);
        Assert.Equal("data:image/png;base64,iVBORw0KGgo=", Assert.Single(options, o => o.Label.StartsWith("Editor")).IconBase64);
        Assert.Null(Assert.Single(options, o => o.Label.StartsWith("Store App")).IconBase64);
    }

    [Fact]
    public void NativeIconExtractorReturnsNullForMissingFileAndExtractsExistingBinaryOnWindows()
    {
        Assert.Null(InstalledAppDiscoveryService.TryExtractNativeIconDataUri(@"C:\nonexistent\missing_app_12345.exe", null));
        if (OperatingSystem.IsWindows() && !string.IsNullOrEmpty(Environment.ProcessPath))
        {
            var uri = InstalledAppDiscoveryService.TryExtractNativeIconDataUri(Environment.ProcessPath, null);
            Assert.NotNull(uri);
            Assert.StartsWith("data:image/png;base64,", uri);
        }
    }

    [Fact]
    public async Task PairedPhoneSavesOnlyKnownInstalledAppIds_AndStillCannotExecuteThemDirectly()
    {
        var inventory = new FakeInventory(new InstalledApp("w1", "Editor", "editor.exe", null, "Win32"),
            new InstalledApp("sh", "Shell", "cmd.exe", null, "Win32"));
        var config = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance);
        var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, Array.Empty<IActionProvider>());
        var hub = new Mock<IHubContext<DeckHub>> { DefaultValue = DefaultValue.Mock };
        var controller = new StreamDeckController(config, executor, NullLogger<StreamDeckController>.Instance, hub.Object,
            new ButtonToggleService(NullLogger<ButtonToggleService>.Instance), inventory);

        async Task<ActionResult> Save(DeckAction action, bool authenticated = true)
        {
            controller.ControllerContext = ContextFor(IPAddress.Parse("192.168.1.42"), authenticated);
            var id = "pick-" + Guid.NewGuid().ToString("N");
            try
            {
                return await controller.SaveProfile(new DeckProfile
                { Id = id, Buttons = { new DeckButton { Id = "b", Action = action } } });
            }
            finally { config.DeleteProfile(id); }
        }
        static DeckAction Open(string appId) => new() { Type = "catalog_app", Parameters = new() { ["appId"] = appId } };

        Assert.IsType<OkObjectResult>(await Save(Open(InstalledAppIds.Encode("w1"))));

        var withArguments = Open(InstalledAppIds.Encode("w1"));
        withArguments.Parameters["arguments"] = "/c calc";
        foreach (var refused in new[]
        {
            Open(InstalledAppIds.Encode("invented")), Open(InstalledAppIds.Encode("sh")), withArguments,
            new DeckAction { Type = "launch_app", Parameters = new() { ["path"] = "editor.exe" } },
        })
            Assert.Equal(403, Assert.IsType<ObjectResult>(await Save(refused)).StatusCode);
        Assert.Equal(403, Assert.IsType<ObjectResult>(
            await Save(Open(InstalledAppIds.Encode("w1")), authenticated: false)).StatusCode);

        controller.ControllerContext = ContextFor(IPAddress.Parse("192.168.1.42"));
        Assert.Equal(403, Assert.IsType<ObjectResult>(
            await controller.ExecuteAction(Open(InstalledAppIds.Encode("w1")))).StatusCode);
    }

    [Fact]
    public void ActionsControllerAcceptsPairedDeviceAndApiKey_AndEnforcesDeviceRole()
    {
        var authorize = typeof(ActionsController)
            .GetCustomAttributes(typeof(Microsoft.AspNetCore.Authorization.AuthorizeAttribute), inherit: true)
            .Cast<Microsoft.AspNetCore.Authorization.AuthorizeAttribute>()
            .FirstOrDefault();
        Assert.NotNull(authorize);
        Assert.Contains("PairedDevice", authorize!.AuthenticationSchemes);
        Assert.Contains("ApiKey", authorize.AuthenticationSchemes);

        var inventory = new FakeInventory(new InstalledApp("w1", "Editor", "editor.exe", null, "Win32"));
        var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance,
            new IActionProvider[] { Provider(inventory, new FakeLauncher()) });
        var controller = new ActionsController(executor);

        controller.ControllerContext = ContextForPairedDevice(IPAddress.Parse("192.168.1.42"), "FullControl");
        var fullSchema = Assert.IsType<List<ActionSchema>>(Assert.IsType<OkObjectResult>(controller.Schema().Result).Value);
        Assert.Equal("/api/installed-apps", Assert.Single(fullSchema, s => s.Type == "catalog_app").Fields.Single().OptionsSource);
        Assert.IsType<OkObjectResult>(controller.InstalledApps(inventory));
        Assert.IsType<OkObjectResult>(controller.RefreshInstalledApps(inventory));

        controller.ControllerContext = ContextForPairedDevice(IPAddress.Parse("192.168.1.42"), "ViewerOnly");
        var viewerSchema = Assert.IsType<List<ActionSchema>>(Assert.IsType<OkObjectResult>(controller.Schema().Result).Value);
        Assert.Equal("/api/apps", Assert.Single(viewerSchema, s => s.Type == "catalog_app").Fields.Single().OptionsSource);
        Assert.IsType<ForbidResult>(controller.InstalledApps(inventory));
        Assert.IsType<ForbidResult>(controller.RefreshInstalledApps(inventory));
    }

    [Fact]
    public async Task PairedPhoneCanTransferAllowedInstalledApp_AndCannotTransferBlockedOne()
    {
        var inventory = new FakeInventory(
            new InstalledApp("w1", "Editor", "editor.exe", null, "Win32"),
            new InstalledApp("sh", "Shell", "cmd.exe", null, "Win32"));
        var config = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance);
        var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, Array.Empty<IActionProvider>());
        var hub = new Mock<IHubContext<DeckHub>> { DefaultValue = DefaultValue.Mock };
        var controller = new StreamDeckController(config, executor, NullLogger<StreamDeckController>.Instance, hub.Object,
            new ButtonToggleService(NullLogger<ButtonToggleService>.Instance), inventory)
        {
            ControllerContext = ContextForPairedDevice(IPAddress.Parse("192.168.1.42"), "FullControl")
        };

        var id = "transfer-pick-" + Guid.NewGuid().ToString("N");
        try
        {
            config.SaveProfile(new DeckProfile
            {
                Id = id,
                Rows = 4,
                Columns = 4,
                Buttons =
                {
                    new DeckButton { Id = "good", Row = 0, Column = 0, Action = new DeckAction { Type = "catalog_app", Parameters = new() { ["appId"] = InstalledAppIds.Encode("w1") } } },
                    new DeckButton { Id = "evil", Row = 0, Column = 1, Action = new DeckAction { Type = "catalog_app", Parameters = new() { ["appId"] = InstalledAppIds.Encode("sh") } } },
                }
            });
            var rev = config.GetProfile(id)!.Revision!;

            var ok = await controller.TransferButton(new DeckTransfer("move", id, "good", rev, id, rev, 1, 0));
            Assert.IsType<NoContentResult>(ok);

            var rev2 = config.GetProfile(id)!.Revision!;
            var forbidden = await controller.TransferButton(new DeckTransfer("move", id, "evil", rev2, id, rev2, 1, 1));
            Assert.Equal(403, Assert.IsType<ObjectResult>(forbidden).StatusCode);
        }
        finally
        {
            config.DeleteProfile(id);
        }
    }

    [Fact]
    public async Task InventoryRefreshWorker_RunsSingleStartupWarmup_AndZeroIdleRefreshesThereafter()
    {
        var inventory = new FakeInventory(new InstalledApp("w1", "Editor", "editor.exe", null, "Win32"));
        var worker = new InstalledAppInventoryRefreshWorker(
            inventory,
            NullLogger<InstalledAppInventoryRefreshWorker>.Instance,
            TimeSpan.FromMilliseconds(10));

        await worker.StartAsync(CancellationToken.None);
        Assert.NotNull(worker.ExecuteTask);
        await worker.ExecuteTask!.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(1, inventory.Refreshes);

        // Once startup warm-up finishes, the worker exits and performs zero periodic idle scans.
        await Task.Delay(50);
        Assert.Equal(1, inventory.Refreshes);
        Assert.True(worker.ExecuteTask.IsCompletedSuccessfully);
        await worker.StopAsync(CancellationToken.None);

        // Cancelling before the startup delay elapses performs zero scans.
        var canceledInventory = new FakeInventory();
        var delayedWorker = new InstalledAppInventoryRefreshWorker(
            canceledInventory,
            NullLogger<InstalledAppInventoryRefreshWorker>.Instance,
            TimeSpan.FromSeconds(30));
        await delayedWorker.StartAsync(CancellationToken.None);
        await delayedWorker.StopAsync(CancellationToken.None);
        Assert.Equal(0, canceledInventory.Refreshes);
    }

    [Fact]
    public async Task GetInstalledApps_ReturnsCachedSnapshotImmediately_AndSchedulesSingleBackgroundRefreshWhenStale()
    {
        var now = new DateTimeOffset(2026, 1, 1, 12, 0, 0, TimeSpan.Zero);
        var scanCount = 0;
        var includeNewApp = false;
        using var scanStarted = new ManualResetEventSlim(false);
        using var allowScanToFinish = new ManualResetEventSlim(true);

        var service = new InstalledAppDiscoveryService(
            stalenessTtl: TimeSpan.FromMinutes(15),
            maxIconCacheEntries: 64,
            clock: () => now,
            scanner: builder =>
            {
                var call = Interlocked.Increment(ref scanCount);
                if (call == 2)
                {
                    scanStarted.Set();
                    allowScanToFinish.Wait(TimeSpan.FromSeconds(5));
                }
                builder.Add("Editor", "editor.exe", null, "Win32", "app-paths:editor.exe");
                if (Volatile.Read(ref includeNewApp))
                    builder.Add("NewApp", "newapp.exe", null, "Win32", "app-paths:newapp.exe");
            },
            iconExtractor: (_, _) => null,
            fileExists: _ => true);

        // Initial warm-up
        var initial = service.Refresh();
        Assert.Single(initial);
        Assert.Equal(1, scanCount);
        Assert.Equal(now, service.LastRefreshedAtUtc);

        var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, Array.Empty<IActionProvider>());
        var controller = new ActionsController(executor) { ControllerContext = ContextFor(IPAddress.Loopback) };

        // Fresh read (14m < 15m TTL): returns cached snapshot, schedules no refresh
        now = now.AddMinutes(14);
        var freshOptions = Assert.IsType<List<FieldOption>>(Assert.IsType<OkObjectResult>(controller.InstalledApps(service)).Value);
        Assert.Single(freshOptions);
        Assert.Null(service.InFlightRefreshTask);
        Assert.Equal(1, scanCount);

        // Stale read (15m >= 15m TTL): blocks scanner so we prove HTTP read returns immediately
        now = now.AddMinutes(1);
        Volatile.Write(ref includeNewApp, true);
        allowScanToFinish.Reset();

        var staleOptions1 = Assert.IsType<List<FieldOption>>(Assert.IsType<OkObjectResult>(controller.InstalledApps(service)).Value);
        Assert.Single(staleOptions1);
        Assert.True(scanStarted.Wait(TimeSpan.FromSeconds(5)));

        // Second stale read while background refresh is in flight must not start a duplicate scan
        var staleOptions2 = Assert.IsType<List<FieldOption>>(Assert.IsType<OkObjectResult>(controller.InstalledApps(service)).Value);
        Assert.Single(staleOptions2);
        var inFlight = service.InFlightRefreshTask;
        Assert.NotNull(inFlight);

        allowScanToFinish.Set();
        await inFlight!.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(2, scanCount);
        Assert.Equal(now, service.LastRefreshedAtUtc);

        // Next read sees fresh catalog and schedules zero additional scans
        var updatedOptions = Assert.IsType<List<FieldOption>>(Assert.IsType<OkObjectResult>(controller.InstalledApps(service)).Value);
        Assert.Equal(2, updatedOptions.Count);
        Assert.Null(service.InFlightRefreshTask);
        Assert.Equal(2, scanCount);
    }

    [Fact]
    public void PostInstalledAppsRefresh_ForcesFreshScanAndUpdatesTimestamp()
    {
        var now = new DateTimeOffset(2026, 1, 1, 12, 0, 0, TimeSpan.Zero);
        var scanCount = 0;
        var includeSecond = false;

        var service = new InstalledAppDiscoveryService(
            stalenessTtl: TimeSpan.FromMinutes(15),
            clock: () => now,
            scanner: builder =>
            {
                Interlocked.Increment(ref scanCount);
                builder.Add("Editor", "editor.exe", null, "Win32", "app-paths:editor.exe");
                if (includeSecond)
                    builder.Add("Player", "player.exe", null, "Win32", "app-paths:player.exe");
            },
            iconExtractor: (_, _) => null,
            fileExists: _ => true);

        service.Refresh();
        Assert.Equal(1, scanCount);
        Assert.Equal(now, service.LastRefreshedAtUtc);

        // Still fresh (1m < 15m), but POST /api/installed-apps/refresh must force an immediate fresh scan
        now = now.AddMinutes(1);
        includeSecond = true;

        var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, Array.Empty<IActionProvider>());
        var controller = new ActionsController(executor) { ControllerContext = ContextFor(IPAddress.Loopback) };
        var refreshed = Assert.IsType<List<FieldOption>>(Assert.IsType<OkObjectResult>(controller.RefreshInstalledApps(service)).Value);

        Assert.Equal(2, refreshed.Count);
        Assert.Equal(2, scanCount);
        Assert.Equal(now, service.LastRefreshedAtUtc);
    }

    [Fact]
    public async Task ConcurrentRefreshCalls_CoalesceIntoSingleActiveScan()
    {
        var scanCount = 0;
        using var scanStarted = new ManualResetEventSlim(false);
        using var allowScanToFinish = new ManualResetEventSlim(false);

        var service = new InstalledAppDiscoveryService(
            stalenessTtl: TimeSpan.Zero,
            scanner: builder =>
            {
                var call = Interlocked.Increment(ref scanCount);
                if (call == 1)
                {
                    scanStarted.Set();
                    allowScanToFinish.Wait(TimeSpan.FromSeconds(5));
                }
                builder.Add("Editor", "editor.exe", null, "Win32", "app-paths:editor.exe");
            },
            iconExtractor: (_, _) => null,
            fileExists: _ => true);

        var first = Task.Run(() => service.Refresh());
        Assert.True(scanStarted.Wait(TimeSpan.FromSeconds(5)));

        // Overlapping Refresh() and TriggerRefreshIfStale() must coalesce into the single active scan
        using var waitersStarted = new CountdownEvent(2);
        var second = Task.Run(() => { waitersStarted.Signal(); return service.Refresh(); });
        var third = Task.Run(() => { waitersStarted.Signal(); return service.Refresh(); });
        Assert.True(waitersStarted.Wait(TimeSpan.FromSeconds(5)));
        await Task.Delay(30);
        Assert.False(service.TriggerRefreshIfStale());

        allowScanToFinish.Set();
        var results = await Task.WhenAll(first, second, third).WaitAsync(TimeSpan.FromSeconds(5));

        Assert.Equal(1, scanCount);
        Assert.All(results, r => Assert.Equal("Editor", Assert.Single(r).Name));
        Assert.Null(service.InFlightRefreshTask);

        // A subsequent sequential Refresh() starts a fresh scan
        service.Refresh();
        Assert.Equal(2, scanCount);
    }

    [Fact]
    public void IconCache_EvictsRemovedAppsOnNextRefresh_AndNeverExceedsConfiguredCap()
    {
        var currentApps = new List<(string Name, string Target)>
        {
            ("App1", "app1.exe"),
            ("App2", "app2.exe"),
            ("App3", "app3.exe"),
            ("App4", "app4.exe"),
            ("App5", "app5.exe"),
        };
        var extractions = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        var maxObservedCacheCount = 0;
        InstalledAppDiscoveryService? service = null;

        service = new InstalledAppDiscoveryService(
            stalenessTtl: TimeSpan.FromMinutes(15),
            maxIconCacheEntries: 3,
            scanner: builder =>
            {
                foreach (var (name, target) in currentApps)
                    builder.Add(name, target, null, "Win32", "app-paths:" + target);
            },
            iconExtractor: (target, _) =>
            {
                if (service != null)
                    maxObservedCacheCount = Math.Max(maxObservedCacheCount, service.IconCacheCount);
                extractions[target] = extractions.GetValueOrDefault(target) + 1;
                return "data:image/png;base64," + target;
            },
            fileExists: _ => true);

        // Refresh 1: 5 apps discovered, but cache cap is 3
        var first = service.Refresh();
        Assert.Equal(5, first.Count);
        Assert.Equal(3, service.IconCacheCount);
        Assert.True(maxObservedCacheCount <= 3);

        // Refresh 2: catalog shrinks to App1 and App2 -> App3..App5 evicted; App1 & App2 served from cache
        currentApps = new List<(string Name, string Target)>
        {
            ("App1", "app1.exe"),
            ("App2", "app2.exe"),
        };
        var second = service.Refresh();
        Assert.Equal(2, second.Count);
        Assert.Equal(2, service.IconCacheCount);
        Assert.True(service.ContainsIconCacheKey("app1.exe", null));
        Assert.True(service.ContainsIconCacheKey("app2.exe", null));
        Assert.False(service.ContainsIconCacheKey("app3.exe", null));
        Assert.False(service.ContainsIconCacheKey("app4.exe", null));
        Assert.False(service.ContainsIconCacheKey("app5.exe", null));
        Assert.Equal(1, extractions["app1.exe"]);
        Assert.Equal(1, extractions["app2.exe"]);

        // Refresh 3: App2 removed, App6 added -> App2 evicted, App6 cached
        currentApps = new List<(string Name, string Target)>
        {
            ("App1", "app1.exe"),
            ("App6", "app6.exe"),
        };
        service.Refresh();
        Assert.Equal(2, service.IconCacheCount);
        Assert.True(service.ContainsIconCacheKey("app1.exe", null));
        Assert.True(service.ContainsIconCacheKey("app6.exe", null));
        Assert.False(service.ContainsIconCacheKey("app2.exe", null));

        // Refresh 4: all apps removed -> cache completely empty
        currentApps.Clear();
        service.Refresh();
        Assert.Equal(0, service.IconCacheCount);
    }

    [Fact]
    public async Task PressButton_ResolvesFromWarmMemoryWithoutTriggeringRefreshEvenWhenStale()
    {
        var now = new DateTimeOffset(2026, 1, 1, 12, 0, 0, TimeSpan.Zero);
        var scanCount = 0;

        var service = new InstalledAppDiscoveryService(
            stalenessTtl: TimeSpan.FromMinutes(15),
            clock: () => now,
            scanner: builder =>
            {
                Interlocked.Increment(ref scanCount);
                builder.Add("Editor", "editor.exe", null, "Win32", "app-paths:editor.exe");
            },
            iconExtractor: (_, _) => null,
            fileExists: _ => true);

        var app = Assert.Single(service.Refresh());
        Assert.Equal(1, scanCount);

        // Advance well past staleness TTL; pressing a saved button must still resolve from memory with zero scans
        now = now.AddHours(3);

        var launcher = new FakeLauncher();
        var provider = new CatalogAppProvider(Mock.Of<IAppCatalogService>(), service, launcher);
        var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, new IActionProvider[] { provider });
        var config = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance);
        var profile = new DeckProfile
        {
            Id = "warm-press",
            Buttons =
            {
                new DeckButton
                {
                    Id = "open-editor",
                    Action = new DeckAction
                    {
                        Type = "catalog_app",
                        Parameters = new() { ["appId"] = InstalledAppIds.Encode(app.Id) }
                    }
                }
            }
        };
        typeof(StreamDeckConfigService).GetField("_cache", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!
            .SetValue(config, new List<DeckProfile> { profile });
        var controller = new StreamDeckController(
            config,
            executor,
            NullLogger<StreamDeckController>.Instance,
            Mock.Of<IHubContext<DeckHub>>(),
            new ButtonToggleService(NullLogger<ButtonToggleService>.Instance),
            service)
        {
            ControllerContext = ContextFor(IPAddress.Parse("192.168.1.42"))
        };

        Assert.IsType<OkResult>(await controller.PressButton(new PressRequest { ProfileId = profile.Id, ButtonId = "open-editor" }));
        Assert.Equal(app.Id, Assert.Single(launcher.Launched).Id);
        Assert.Equal(1, scanCount);
        Assert.Null(service.InFlightRefreshTask);
    }

    private static ControllerContext ContextFor(IPAddress address, bool authenticated = true) => new()
    {
        HttpContext = new DefaultHttpContext
        {
            Connection = { RemoteIpAddress = address },
            User = new ClaimsPrincipal(new ClaimsIdentity(authenticated ? "ApiKey" : null)),
        }
    };

    private static ControllerContext ContextForPairedDevice(IPAddress address, string role) => new()
    {
        HttpContext = new DefaultHttpContext
        {
            Connection = { RemoteIpAddress = address },
            User = new ClaimsPrincipal(new ClaimsIdentity(new[]
            {
                new Claim("device_id", "phone-1"),
                new Claim("device_role", role),
            }, "PairedDevice")),
        }
    };
}

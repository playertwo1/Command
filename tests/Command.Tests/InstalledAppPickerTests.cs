using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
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
        Type = "catalog_app", Parameters = new() { ["appId"] = id }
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
        var profile = new DeckProfile { Id = "p", Buttons = { new DeckButton
            { Id = "b", Action = new DeckAction { Type = "catalog_app", Parameters = new() { ["appId"] = selected } } } } };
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

    [Fact]
    public void RemoteCannotReadOrRefreshInventory_AndLocalSchemaHasOnePickerAction()
    {
        var inventory = new FakeInventory(
            new InstalledApp("same-win", "Same App", "same.exe", null, "Win32"),
            new InstalledApp("same-store", "Same App", "explorer.exe", @"shell:AppsFolder\same!App", "Microsoft Store"));
        var launcher = new FakeLauncher();
        var catalog = Mock.Of<IAppCatalogService>();
        var provider = Provider(inventory, launcher, catalog);
        var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, new IActionProvider[] { provider });
        var controller = new ActionsController(executor);
        controller.ControllerContext = ContextFor(IPAddress.Parse("192.168.1.42"));

        Assert.IsType<ForbidResult>(controller.InstalledApps(inventory));
        Assert.IsType<ForbidResult>(controller.RefreshInstalledApps(inventory));
        Assert.Equal(0, inventory.Refreshes);
        var remote = Assert.IsType<OkObjectResult>(controller.Schema().Result).Value as List<ActionSchema>;
        var remotePicker = Assert.Single(remote!, s => s.Type == "catalog_app");
        Assert.Equal("/api/apps", Assert.Single(remotePicker.Fields).OptionsSource);

        controller.ControllerContext = ContextFor(IPAddress.Loopback);
        var local = Assert.IsType<OkObjectResult>(controller.Schema().Result).Value as List<ActionSchema>;
        var localPicker = Assert.Single(local!, s => s.Type == "catalog_app");
        Assert.Equal("/api/installed-apps", Assert.Single(localPicker.Fields).OptionsSource);
        Assert.DoesNotContain(local!, s => s.Type == "installed_app");
        var options = Assert.IsType<List<FieldOption>>(Assert.IsType<OkObjectResult>(controller.InstalledApps(inventory)).Value);
        Assert.Equal(1, inventory.Reads);
        Assert.Equal(2, options.Count);
        Assert.Equal(2, options.Select(o => o.Label).Distinct().Count());
        Assert.IsType<OkObjectResult>(controller.RefreshInstalledApps(inventory));
        Assert.Equal(1, inventory.Refreshes);
    }

    [Fact]
    public async Task PressingSavedButtonForRemovedAppReturnsNotFoundFeedback()
    {
        var inventory = new FakeInventory();
        var config = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance);
        var profile = new DeckProfile { Id = "installed-picker-regression", Buttons = { new DeckButton
        {
            Id = "missing-app-button", Action = new DeckAction { Type = "catalog_app",
                Parameters = new() { ["appId"] = InstalledAppIds.Encode("removed") } }
        } } };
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

    private static ControllerContext ContextFor(IPAddress address) => new()
    {
        HttpContext = new DefaultHttpContext { Connection = { RemoteIpAddress = address } }
    };
}

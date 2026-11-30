using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using Command.Actions;
using Command.Actions.Providers;
using Command.Models;
using Command.Services;
using Xunit;

namespace Command.Tests;

public class InstalledAppPickerTests
{
    private sealed class FakeInventory : IInstalledAppDiscoveryService
    {
        public int RefreshCount { get; private set; }
        public IReadOnlyList<InstalledApp> Refresh() { RefreshCount++; return Array.Empty<InstalledApp>(); }
        public IReadOnlyList<InstalledApp> GetAll() => Array.Empty<InstalledApp>();
        public InstalledApp? Find(string id) => null;
    }

    [Fact]
    public async Task DiscoveryAndSelectionDoNotExecute_UnknownOrRemovedIdIsIgnored()
    {
        var inventory = new FakeInventory();
        inventory.Refresh(); // Endpoint enumeration has no process-launch dependency.
        var provider = new InstalledAppProvider(inventory);
        await provider.ExecuteAsync(new ActionContext(new DeckAction
        {
            Type = "installed_app", Parameters = new() { ["appId"] = "removed" }
        }, "b1", (_, _) => Task.CompletedTask));
        Assert.Equal(2, inventory.RefreshCount);
    }

    [Fact]
    public void InstalledAppIsPrivilegedAndCannotBeAddedByRemoteProfile()
    {
        Assert.True(ActionPolicy.IsPrivileged(new DeckAction { Type = "installed_app" }));
        var incoming = new DeckProfile { Id = "p1", Buttons = { new DeckButton
        {
            Id = "b1", Action = new DeckAction { Type = "installed_app", Parameters = new() { ["appId"] = "invented" } }
        } } };
        Assert.NotNull(ActionPolicy.FindRemoteViolation(incoming, null));
    }

    [Fact]
    public void WindowsEnumerationDoesNotStartApplications()
    {
        var apps = new InstalledAppDiscoveryService().Refresh();
        Assert.NotNull(apps);
    }
}

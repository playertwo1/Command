using System;
using System.Collections.Generic;
using System.IO;
using Command.Models;
using Command.Services;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public class DeckPagesTests : IDisposable
    {
        private readonly string _tempDir;
        private readonly StreamDeckConfigService _service;

        public DeckPagesTests()
        {
            _tempDir = Path.Combine(Path.GetTempPath(), $"command-pages-test-{Guid.NewGuid():N}");
            Directory.CreateDirectory(_tempDir);
            _service = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance, _tempDir);
        }

        public void Dispose()
        {
            try
            {
                if (Directory.Exists(_tempDir))
                    Directory.Delete(_tempDir, recursive: true);
            }
            catch (IOException) { }
        }

        [Fact]
        public void SaveProfile_MigratesFlatButtonsToPage1_AndSyncsButtons()
        {
            var profile = new DeckProfile
            {
                Id = "legacy-profile",
                Name = "Legacy",
                Buttons = new List<DeckButton>
                {
                    new() { Id = "b1", Row = 0, Column = 0, Label = "Play" },
                },
            };

            _service.SaveProfile(profile);

            Assert.True(_service.TryGetProfile("legacy-profile", out var loaded));
            Assert.NotNull(loaded.Pages);
            Assert.Single(loaded.Pages);
            Assert.Equal("page-1", loaded.Pages[0].Id);
            Assert.Single(loaded.Pages[0].Buttons);
            Assert.Equal("b1", loaded.Pages[0].Buttons[0].Id);
            Assert.Single(loaded.Buttons);
            Assert.True(_service.TryGetButton("legacy-profile", "b1", out _));
        }

        [Fact]
        public void ProfileSnapshot_IndexesButtonsAcrossAllPages()
        {
            var profile = new DeckProfile
            {
                Id = "multi-page",
                Name = "Studio",
                Pages = new List<DeckPage>
                {
                    new()
                    {
                        Id = "p1",
                        Name = "Main",
                        Buttons = new List<DeckButton> { new() { Id = "btn-p1", Row = 0, Column = 0, Label = "A" } },
                    },
                    new()
                    {
                        Id = "p2",
                        Name = "Audio",
                        Buttons = new List<DeckButton> { new() { Id = "btn-p2", Row = 0, Column = 1, Label = "B" } },
                    },
                },
            };

            _service.SaveProfile(profile);

            Assert.True(_service.TryGetButton("multi-page", "btn-p1", out var b1));
            Assert.Equal("A", b1.Label);
            Assert.True(_service.TryGetButton("multi-page", "btn-p2", out var b2));
            Assert.Equal("B", b2.Label);
        }

        [Fact]
        public void TransferButton_MovesButtonAcrossPagesWithinSameProfile()
        {
            var profile = new DeckProfile
            {
                Id = "p-transfer",
                Name = "Deck",
                Rows = 3,
                Columns = 4,
                UseCustomGrid = true,
                Pages = new List<DeckPage>
                {
                    new()
                    {
                        Id = "page-1",
                        Name = "Page 1",
                        Buttons = new List<DeckButton> { new() { Id = "btn-move", Row = 0, Column = 0, Label = "Move Me" } },
                    },
                    new()
                    {
                        Id = "page-2",
                        Name = "Page 2",
                        Buttons = new List<DeckButton>(),
                    },
                },
            };
            _service.SaveProfile(profile);
            var rev = _service.GetProfile("p-transfer")!.Revision!;

            _service.TransferButton(
                new DeckTransfer(
                    Operation: "move",
                    SourceProfileId: "p-transfer",
                    ButtonId: "btn-move",
                    SourceRevision: rev,
                    TargetProfileId: "p-transfer",
                    TargetRevision: rev,
                    Row: 1,
                    Column: 2,
                    SourcePageId: "page-1",
                    TargetPageId: "page-2"),
                remote: false);

            var updated = _service.GetProfile("p-transfer")!;
            Assert.Empty(updated.Pages![0].Buttons);
            Assert.Empty(updated.Buttons);
            Assert.Single(updated.Pages[1].Buttons);
            Assert.Equal("btn-move", updated.Pages[1].Buttons[0].Id);
            Assert.Equal(1, updated.Pages[1].Buttons[0].Row);
            Assert.Equal(2, updated.Pages[1].Buttons[0].Column);
        }

        [Fact]
        public void ActionPolicy_FindRemoteViolation_DetectsPrivilegedActionOnPage2()
        {
            var incoming = new DeckProfile
            {
                Id = "sec-pages",
                Name = "Sec",
                Pages = new List<DeckPage>
                {
                    new() { Id = "page-1", Name = "Page 1", Buttons = new List<DeckButton>() },
                    new()
                    {
                        Id = "page-2",
                        Name = "Page 2",
                        Buttons = new List<DeckButton>
                        {
                            new()
                            {
                                Id = "evil-p2",
                                Row = 0,
                                Column = 0,
                                Label = "Run",
                                Action = new DeckAction
                                {
                                    Type = "launch_app",
                                    Parameters = new Dictionary<string, string> { ["path"] = "cmd.exe" },
                                },
                            },
                        },
                    },
                },
            };

            var violation = ActionPolicy.FindRemoteViolation(incoming, saved: null);
            Assert.NotNull(violation);
            Assert.Equal("evil-p2", violation.Id);
        }

        [Fact]
        public void GetProfiles_MutatingFlatButtonsAndSaving_PreservesButtonsOnPage1()
        {
            var profile = _service.GetProfiles()[0];
            var added = new DeckButton
            {
                Id = "btn-flat-mutation",
                Row = 0,
                Column = 0,
                Label = "Added via Buttons",
            };
            profile.Buttons.Add(added);

            _service.SaveProfile(profile);

            Assert.True(_service.TryGetButton(profile.Id, "btn-flat-mutation", out var saved));
            Assert.Equal("Added via Buttons", saved.Label);
            var reloaded = _service.GetProfile(profile.Id)!;
            Assert.Contains(reloaded.Buttons, b => b.Id == "btn-flat-mutation");
            Assert.Contains(reloaded.Pages![0].Buttons, b => b.Id == "btn-flat-mutation");
        }
    }
}

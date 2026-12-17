using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using Command.Models;
using Command.Services;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public sealed class ProfileSnapshotTests : IDisposable
    {
        private readonly string _dir = Path.Combine(Path.GetTempPath(), "command-profile-snapshot-" + Guid.NewGuid().ToString("N"));

        public ProfileSnapshotTests() => Directory.CreateDirectory(_dir);

        public void Dispose()
        {
            try { Directory.Delete(_dir, recursive: true); }
            catch (IOException) { }
        }

        private StreamDeckConfigService Service() =>
            new(NullLogger<StreamDeckConfigService>.Instance, _dir);

        private static DeckProfile Profile(string id, params DeckButton[] buttons) =>
            new()
            {
                Id = id,
                Name = id,
                UseCustomGrid = true,
                Rows = 3,
                Columns = 4,
                Buttons = buttons.ToList(),
            };

        private static DeckButton Button(string id, int row = 0, int column = 0) =>
            new()
            {
                Id = id,
                Row = row,
                Column = column,
                Label = id,
                Action = new DeckAction { Type = "media", Parameters = { ["command"] = "next" } },
            };

        [Fact]
        public void GetProfilesSnapshot_ReturnsSameReferenceWithoutWrites_AndNewReferenceAfterMutations()
        {
            var svc = Service();
            svc.SaveProfile(Profile("a", Button("b1", 0, 0)));
            svc.SaveProfile(Profile("b"));

            var first = svc.GetProfilesSnapshot();
            var second = svc.GetProfilesSnapshot();
            Assert.Same(first, second);

            // SaveProfile swaps snapshot
            svc.SaveProfile(Profile("c"));
            var afterSave = svc.GetProfilesSnapshot();
            Assert.NotSame(first, afterSave);
            Assert.Same(afterSave, svc.GetProfilesSnapshot());
            Assert.Equal(new[] { "a", "b", "c" }, afterSave.Select(p => p.Id));

            // TransferButton swaps snapshot
            var a = afterSave.Single(p => p.Id == "a");
            var b = afterSave.Single(p => p.Id == "b");
            svc.TransferButton(new DeckTransfer("move", a.Id, "b1", a.Revision!, b.Id, b.Revision!, 1, 1), remote: false);
            var afterTransfer = svc.GetProfilesSnapshot();
            Assert.NotSame(afterSave, afterTransfer);
            Assert.Same(afterTransfer, svc.GetProfilesSnapshot());

            // DeleteProfile swaps snapshot
            svc.DeleteProfile("c");
            var afterDelete = svc.GetProfilesSnapshot();
            Assert.NotSame(afterTransfer, afterDelete);
            Assert.Same(afterDelete, svc.GetProfilesSnapshot());
            Assert.Equal(new[] { "a", "b" }, afterDelete.Select(p => p.Id));
        }

        [Fact]
        public void GetProfiles_AndGetProfile_IsolateCallerMutationsFromInternalState()
        {
            var svc = Service();
            svc.SaveProfile(Profile("a", Button("b1")));

            var snapshotBefore = svc.GetProfilesSnapshot();

            var mutableList = svc.GetProfiles();
            mutableList[0].Name = "mutated-name";
            mutableList[0].Buttons[0].Label = "mutated-label";
            mutableList[0].Buttons[0].Action!.Parameters["command"] = "mutated";
            mutableList.Add(Profile("extra"));

            var mutableSingle = svc.GetProfile("a")!;
            mutableSingle.Name = "mutated-single";
            mutableSingle.Buttons.Clear();

            var snapshotAfter = svc.GetProfilesSnapshot();
            Assert.Same(snapshotBefore, snapshotAfter);
            var stored = Assert.Single(snapshotAfter);
            Assert.Equal("a", stored.Name);
            var storedButton = Assert.Single(stored.Buttons);
            Assert.Equal("b1", storedButton.Label);
            Assert.Equal("next", storedButton.Action!.Parameters["command"]);
        }

        [Fact]
        public void TryGetProfile_AndTryGetButton_ResolveFromSnapshotAndHandleMissingIds()
        {
            var svc = Service();
            svc.SaveProfile(Profile("p1", Button("btn1", 0, 0), Button("btn2", 0, 1)));
            svc.SaveProfile(Profile("p2", Button("btn3", 1, 0)));

            Assert.True(svc.TryGetProfile("p1", out var p1));
            Assert.Equal("p1", p1!.Id);
            Assert.False(svc.TryGetProfile("missing", out var missingProfile));
            Assert.Null(missingProfile);
            Assert.False(svc.TryGetProfile("", out _));

            Assert.True(svc.TryGetButton("p1", "btn2", out var btn2));
            Assert.Equal("btn2", btn2!.Id);
            Assert.True(svc.TryGetButton("p2", "btn3", out var btn3));
            Assert.Equal("btn3", btn3!.Id);
            Assert.False(svc.TryGetButton("p1", "btn3", out var wrongProfileBtn));
            Assert.Null(wrongProfileBtn);
            Assert.False(svc.TryGetButton("missing", "btn1", out _));
            Assert.False(svc.TryGetButton("p1", "", out _));
        }

        [Fact]
        public void FailedCommit_DoesNotPublishUncommittedSnapshot()
        {
            var svc = Service();
            svc.SaveProfile(Profile("a", Button("b1")));
            var before = svc.GetProfilesSnapshot();

            var snapshotFile = Path.Combine(_dir, "deck-profiles.json");
            File.Delete(snapshotFile);
            Directory.CreateDirectory(snapshotFile);

            var ex = Assert.Throws<DeckEditException>(() => svc.SaveProfile(Profile("a", Button("b2"))));
            Assert.Equal(500, ex.Status);
            Assert.Same(before, svc.GetProfilesSnapshot());
            Assert.True(svc.TryGetButton("a", "b1", out _));
            Assert.False(svc.TryGetButton("a", "b2", out _));
        }

        [Fact]
        public void ReflectionCacheSeeding_StaysConsistentWithSnapshotReads()
        {
            var svc = Service();
            var seeded = Profile("seeded", Button("seeded-btn"));
            typeof(StreamDeckConfigService)
                .GetField("_cache", BindingFlags.Instance | BindingFlags.NonPublic)!
                .SetValue(svc, new List<DeckProfile> { seeded });

            var snapshot = svc.GetProfilesSnapshot();
            Assert.Same(seeded, Assert.Single(snapshot));
            Assert.True(svc.TryGetProfile("seeded", out var profile));
            Assert.Same(seeded, profile);
            Assert.True(svc.TryGetButton("seeded", "seeded-btn", out var button));
            Assert.Same(seeded.Buttons[0], button);
            Assert.Same(snapshot, svc.GetProfilesSnapshot());
        }

        [Fact]
        public void EmptyService_InitializesDefaultProfileAndCachesSnapshot()
        {
            var svc = Service();

            var first = svc.GetProfilesSnapshot();
            var second = svc.GetProfilesSnapshot();

            Assert.Same(first, second);
            var defaultProfile = Assert.Single(first);
            Assert.True(defaultProfile.IsDefault);
            Assert.Equal("Default", defaultProfile.Name);
        }
    }
}

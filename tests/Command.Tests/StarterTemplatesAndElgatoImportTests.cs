using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.Json;
using Command.Models;
using Command.Services;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public class StarterTemplatesAndElgatoImportTests
    {
        private static StreamDeckConfigService CreateTempConfig(out string dir)
        {
            dir = Path.Combine(Path.GetTempPath(), "command-test-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(dir);
            return new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance, dir);
        }

        [Fact]
        public void AllStarterTemplates_AreSafeForRemoteClients()
        {
            var config = CreateTempConfig(out var dir);
            try
            {
                var service = new StarterTemplateService(config);
                var templates = service.ListTemplates();
                Assert.True(templates.Count >= 8);

                foreach (var summary in templates)
                {
                    Assert.NotEmpty(summary.Name);
                    Assert.NotEmpty(summary.Description);
                    Assert.True(summary.ButtonCount > 0);
                    Assert.Equal(summary.ButtonCount, summary.PreviewButtons.Count);

                    var profile = service.BuildTemplateProfile(summary.Id);
                    Assert.NotNull(profile);
                    Assert.NotEmpty(profile!.Buttons);
                    Assert.Null(ActionPolicy.FindRemoteViolation(profile, null));
                }
            }
            finally
            {
                if (Directory.Exists(dir)) Directory.Delete(dir, true);
            }
        }

        [Fact]
        public void ListTemplates_OrdersZeroSetupTemplatesBeforeIntegrationDependentOnes()
        {
            var config = CreateTempConfig(out var dir);
            try
            {
                var service = new StarterTemplateService(config);
                var ids = service.ListTemplates().Select(t => t.Id).ToList();

                Assert.Equal(
                    new[]
                    {
                        "media-audio",
                        "productivity",
                        "system-monitor",
                        "vs-code",
                        "obs-studio",
                        "discord",
                        "spotify",
                        "streaming",
                    },
                    ids);
            }
            finally
            {
                if (Directory.Exists(dir)) Directory.Delete(dir, true);
            }
        }

        [Fact]
        public void AppSpecificTemplates_ExposeAutoSwitchAppsRequiredIntegrationAndNativeActions()
        {
            var config = CreateTempConfig(out var dir);
            try
            {
                var service = new StarterTemplateService(config);
                var templates = service.ListTemplates().ToDictionary(t => t.Id, StringComparer.OrdinalIgnoreCase);

                Assert.True(templates.ContainsKey("obs-studio"));
                Assert.True(templates.ContainsKey("discord"));
                Assert.True(templates.ContainsKey("spotify"));
                Assert.True(templates.ContainsKey("vs-code"));

                Assert.Equal(new[] { "obs64", "obs32" }, templates["obs-studio"].AutoSwitchApps);
                Assert.Equal("obs", templates["obs-studio"].RequiredIntegration);

                Assert.Equal(new[] { "Discord" }, templates["discord"].AutoSwitchApps);
                Assert.Equal("discord", templates["discord"].RequiredIntegration);

                Assert.Equal(new[] { "Spotify" }, templates["spotify"].AutoSwitchApps);
                Assert.Equal("spotify", templates["spotify"].RequiredIntegration);

                Assert.Equal(new[] { "Code" }, templates["vs-code"].AutoSwitchApps);
                Assert.Null(templates["vs-code"].RequiredIntegration);

                // Streaming template must use native OBS actions instead of raw F9/F10 hotkeys.
                var streaming = service.BuildTemplateProfile("streaming")!;
                Assert.Contains(streaming.Buttons, b => b.Action?.Type == "obs");
                Assert.DoesNotContain(streaming.Buttons, b =>
                    b.Action?.Type == "hotkey" &&
                    b.Action.Parameters.TryGetValue("keys", out var k) &&
                    (k == "F9" || k == "F10"));

                // App templates use their respective native action providers.
                var obsProfile = service.ApplyTemplate("obs-studio")!;
                var discordProfile = service.ApplyTemplate("discord")!;
                var spotifyProfile = service.ApplyTemplate("spotify")!;
                var vsCodeProfile = service.ApplyTemplate("vs-code")!;

                Assert.Contains(obsProfile.Buttons, b => b.Action?.Type == "obs");
                Assert.Contains(discordProfile.Buttons, b => b.Action?.Type == "discord");
                Assert.Contains(spotifyProfile.Buttons, b => b.Action?.Type == "spotify");
                Assert.Contains(vsCodeProfile.Buttons, b => b.Action?.Type == "hotkey");

                // Applied profiles must trigger ForegroundWatcher.Match for their target processes.
                var appliedProfiles = config.GetProfilesSnapshot();
                Assert.Equal(obsProfile.Id, ForegroundWatcher.Match(appliedProfiles, "obs64"));
                Assert.Equal(obsProfile.Id, ForegroundWatcher.Match(appliedProfiles, "obs32.exe"));
                Assert.Equal(discordProfile.Id, ForegroundWatcher.Match(appliedProfiles, "Discord"));
                Assert.Equal(spotifyProfile.Id, ForegroundWatcher.Match(appliedProfiles, "Spotify"));
                Assert.Equal(vsCodeProfile.Id, ForegroundWatcher.Match(appliedProfiles, "Code"));
                Assert.Null(ForegroundWatcher.Match(appliedProfiles, "unrelated_app"));
            }
            finally
            {
                if (Directory.Exists(dir)) Directory.Delete(dir, true);
            }
        }

        [Fact]
        public void ApplyTemplate_CreatesPopulatedProfileWithUniqueIds()
        {
            var config = CreateTempConfig(out var dir);
            try
            {
                var service = new StarterTemplateService(config);
                var first = service.ApplyTemplate("media-audio");
                var second = service.ApplyTemplate("media-audio");

                Assert.NotNull(first);
                Assert.NotNull(second);
                Assert.NotEqual(first!.Id, second!.Id);
                Assert.True(first.Buttons.Count >= 8);
                Assert.Contains(config.GetProfiles(), p => p.Id == first.Id);
                Assert.Contains(config.GetProfiles(), p => p.Id == second.Id);
                Assert.Null(service.ApplyTemplate("does-not-exist"));
            }
            finally
            {
                if (Directory.Exists(dir)) Directory.Delete(dir, true);
            }
        }

        [Fact]
        public void ElgatoProfileV2_ImportsButtonsFoldersIconsMultiActionAndSkipsUnsupported()
        {
            var pngBytes = new byte[] { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A };
            using var ms = new MemoryStream();
            using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
            {
                WriteText(zip, "ABC.sdProfile/manifest.json", """
                {
                  "Name": "Minha Live",
                  "Version": "2.0",
                  "Pages": {
                    "Default": "page-main",
                    "Pages": ["page-main"]
                  }
                }
                """);

                WriteText(zip, "ABC.sdProfile/Profiles/page-main/manifest.json", """
                {
                  "Controllers": [
                    {
                      "Type": "Keypad",
                      "Actions": {
                        "0,0": {
                          "UUID": "com.elgato.streamdeck.system.multimedia",
                          "Name": "Play/Pause",
                          "Settings": { "Action": 0 },
                          "States": [{ "Title": "Tocar", "Image": "Images/play.png", "ShowTitle": true }]
                        },
                        "1,0": {
                          "UUID": "com.elgato.streamdeck.system.website",
                          "Name": "Site",
                          "Settings": { "path": "https://example.com" },
                          "States": [{ "Title": "Docs" }]
                        },
                        "2,0": {
                          "UUID": "com.elgato.streamdeck.system.hotkey",
                          "Name": "Copy",
                          "Settings": { "Hotkeys": [{ "KeyModifiers": 2, "VKeyCode": 67 }] },
                          "States": [{ "Title": "Copiar" }]
                        },
                        "3,0": {
                          "UUID": "com.elgato.streamdeck.system.open",
                          "Name": "App",
                          "Settings": { "path": "\"C:\\Windows\\notepad.exe\"" },
                          "States": [{ "Title": "Notepad" }]
                        },
                        "0,1": {
                          "UUID": "com.elgato.streamdeck.profile.openchild",
                          "Name": "Pasta",
                          "Settings": { "ProfileUUID": "folder-1" },
                          "States": [{ "Title": "Subpasta" }]
                        },
                        "1,1": {
                          "UUID": "com.elgato.streamdeck.system.multiaction",
                          "Name": "Combo",
                          "States": [{ "Title": "Combo" }],
                          "Actions": [
                            {
                              "Actions": [
                                { "UUID": "com.elgato.streamdeck.system.multimedia", "Settings": { "Action": 4 } },
                                { "UUID": "com.elgato.streamdeck.system.delay", "Settings": { "duration": 250 } },
                                { "UUID": "com.elgato.streamdeck.system.hotkey", "Settings": { "Hotkeys": [{ "KeyModifiers": 0, "VKeyCode": 116 }] } },
                                { "UUID": "com.thirdparty.unknown.plugin", "Settings": {} }
                              ]
                            }
                          ]
                        },
                        "2,1": {
                          "UUID": "com.elgato.obs.custom.unsupported",
                          "Name": "Plugin",
                          "Settings": {},
                          "States": [{ "Title": "Plugin X" }]
                        }
                      }
                    }
                  ]
                }
                """);

                WriteText(zip, "ABC.sdProfile/Profiles/folder-1/manifest.json", """
                {
                  "Controllers": [
                    {
                      "Type": "Keypad",
                      "Actions": {
                        "0,0": {
                          "UUID": "com.elgato.streamdeck.profile.backtoparent",
                          "Name": "Back",
                          "States": [{ "Title": "Voltar" }]
                        }
                      }
                    }
                  ]
                }
                """);

                WriteBytes(zip, "ABC.sdProfile/Profiles/page-main/Images/play.png", pngBytes);
            }
            ms.Position = 0;

            var report = BackupService.ReadWithReport(ms);

            Assert.Equal("elgato", report.Format);
            Assert.Equal(2, report.Profiles.Count);
            Assert.Equal(7, report.ConvertedButtons); // 6 on main + 1 back on folder-1
            Assert.Equal(2, report.SkippedActions.Count); // 1 unsupported top-level + 1 unsupported multi step

            var main = report.Profiles[0];
            var folder = report.Profiles[1];
            Assert.Equal("Minha Live", main.Name);

            var play = Assert.Single(main.Buttons, b => b.Row == 0 && b.Column == 0);
            Assert.Equal("Tocar", play.Label);
            Assert.Equal("media", play.Action!.Type);
            Assert.Equal("playpause", play.Action.Parameters["command"]);
            Assert.Equal(Convert.ToBase64String(pngBytes), play.IconBase64);

            var web = Assert.Single(main.Buttons, b => b.Row == 0 && b.Column == 1);
            Assert.Equal("launch_app", web.Action!.Type);
            Assert.Equal("https://example.com", web.Action.Parameters["path"]);

            var hk = Assert.Single(main.Buttons, b => b.Row == 0 && b.Column == 2);
            Assert.Equal("hotkey", hk.Action!.Type);
            Assert.Equal("Ctrl+C", hk.Action.Parameters["keys"]);
            Assert.False(ActionPolicy.IsPrivileged(hk.Action));

            var app = Assert.Single(main.Buttons, b => b.Row == 0 && b.Column == 3);
            Assert.Equal("launch_app", app.Action!.Type);
            Assert.Equal(@"C:\Windows\notepad.exe", app.Action.Parameters["path"]);

            var openChild = Assert.Single(main.Buttons, b => b.Row == 1 && b.Column == 0);
            Assert.Equal("open_profile", openChild.Action!.Type);
            Assert.Equal(folder.Id, openChild.Action.Parameters["profileId"]);

            var multi = Assert.Single(main.Buttons, b => b.Row == 1 && b.Column == 1);
            Assert.Equal("multi", multi.Action!.Type);
            var steps = JsonSerializer.Deserialize<List<MultiStep>>(multi.Action.Parameters["steps"],
                new JsonSerializerOptions { PropertyNameCaseInsensitive = true })!;
            Assert.Equal(2, steps.Count);
            Assert.Equal("mixer", steps[0].Type);
            Assert.Equal(0, steps[0].DelayMs);
            Assert.Equal("hotkey", steps[1].Type);
            Assert.Equal("F5", steps[1].Parameters!["keys"]);
            Assert.Equal(250, steps[1].DelayMs);

            var back = Assert.Single(folder.Buttons);
            Assert.Equal("back", back.Action!.Type);
        }

        [Fact]
        public void ZipWithPathTraversal_IsRejected()
        {
            using var ms = new MemoryStream();
            using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
            {
                WriteText(zip, "../evil.json", "{}");
            }
            ms.Position = 0;

            Assert.Throws<InvalidDataException>(() => BackupService.ReadWithReport(ms));
        }

        [Fact]
        public void StripPrivilegedForRemote_RemovesPrivilegedButtonsAndPreservesSafeOnes()
        {
            var profiles = new List<DeckProfile>
            {
                new()
                {
                    Id = "p1",
                    Name = "Mixed",
                    Buttons = new List<DeckButton>
                    {
                        new() { Id = "safe1", Row = 0, Column = 0, Label = "Play", Action = new() { Type = "media", Parameters = new() { ["command"] = "playpause" } } },
                        new() { Id = "safe2", Row = 0, Column = 1, Label = "Copy", Action = new() { Type = "hotkey", Parameters = new() { ["keys"] = "Ctrl+C" } } },
                        new() { Id = "priv1", Row = 0, Column = 2, Label = "Notepad", Action = new() { Type = "launch_app", Parameters = new() { ["path"] = "notepad.exe" } } },
                        new() { Id = "priv2", Row = 0, Column = 3, Label = "CmdTile", DynamicType = "command", DynamicParameters = new() { ["command"] = "whoami" } },
                        new()
                        {
                            Id = "mixed1",
                            Row = 1,
                            Column = 0,
                            Label = "Mute+LongApp",
                            Action = new() { Type = "mixer", Parameters = new() { ["deviceId"] = "default", ["operation"] = "toggleMute" } },
                            LongPressAction = new() { Type = "http", Parameters = new() { ["url"] = "http://localhost:8080" } },
                        },
                    },
                },
            };

            var (privCount, safeCount, labels) = BackupService.InspectRemoteViolations(profiles, _ => null);
            Assert.Equal(3, privCount);
            Assert.Equal(2, safeCount);
            Assert.Contains("Notepad", labels);

            var skipped = new List<SkippedImportItem>();
            var stripped = BackupService.StripPrivilegedForRemote(profiles, _ => null, skipped);

            Assert.Equal(3, stripped);
            Assert.Equal(3, skipped.Count);
            Assert.Equal(3, profiles[0].Buttons.Count); // safe1, safe2, mixed1 (without LongPressAction)
            Assert.Null(profiles[0].Buttons.Single(b => b.Id == "mixed1").LongPressAction);
            Assert.NotNull(profiles[0].Buttons.Single(b => b.Id == "mixed1").Action);
            Assert.Null(ActionPolicy.FindRemoteViolation(profiles[0], null));
        }

        private static void WriteText(ZipArchive zip, string name, string content)
        {
            using var w = new StreamWriter(zip.CreateEntry(name).Open(), Encoding.UTF8);
            w.Write(content);
        }

        private static void WriteBytes(ZipArchive zip, string name, byte[] bytes)
        {
            using var s = zip.CreateEntry(name).Open();
            s.Write(bytes, 0, bytes.Length);
        }
    }
}

using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public class MacroDeckProfileImporterTests
    {
        [Fact]
        public void ReadWithReport_ImportsMacroDeckFoldersActionsAndSkipsUnsupportedPlugins()
        {
            const string json = """
            {
              "Profiles": [
                {
                  "DisplayName": "Main",
                  "Folders": [
                    {
                      "FolderId": "root_folder",
                      "DisplayName": "Streaming",
                      "Rows": 3,
                      "Columns": 4,
                      "ActionButtons": [
                        {
                          "Position_X": 0,
                          "Position_Y": 0,
                          "LabelOff": { "LabelText": "Mute Mic" },
                          "Actions": [
                            { "ActionType": "ObsToggleMuteAction", "Configuration": "{\"source\":\"Mic/Aux\"}" }
                          ]
                        },
                        {
                          "Position_X": 1,
                          "Position_Y": 0,
                          "Label": "Copy & Paste",
                          "Actions": [
                            { "ActionType": "HotkeyAction", "Configuration": "{\"keys\":\"Ctrl+C\"}" },
                            { "ActionType": "MediaPlayPauseAction", "Configuration": "{}" }
                          ]
                        },
                        {
                          "Position_X": 2,
                          "Position_Y": 0,
                          "Label": "Go Sub",
                          "Actions": [
                            { "ActionType": "ChangeFolderAction", "Configuration": "{\"folderId\":\"sub_1\"}" }
                          ]
                        },
                        {
                          "Position_X": 3,
                          "Position_Y": 0,
                          "Label": "Custom Plugin",
                          "Actions": [
                            { "ActionType": "ThirdParty.CryptoTickerAction", "Configuration": "{}" }
                          ]
                        }
                      ]
                    },
                    {
                      "FolderId": "sub_1",
                      "DisplayName": "Apps",
                      "Rows": 2,
                      "Columns": 2,
                      "ActionButtons": [
                        {
                          "Position_X": 0,
                          "Position_Y": 0,
                          "Label": "Notepad",
                          "Actions": [
                            { "ActionType": "OpenApplicationAction", "Configuration": "{\"path\":\"notepad.exe\"}" }
                          ]
                        }
                      ]
                    }
                  ]
                }
              ]
            }
            """;

            using var ms = CreateZip(("profiles.json", Encoding.UTF8.GetBytes(json)));
            var result = BackupService.ReadWithReport(ms);

            Assert.Equal("macrodeck", result.Format);
            Assert.Equal(2, result.Profiles.Count);
            Assert.Equal(5, result.ConvertedButtons);
            Assert.Single(result.SkippedActions);
            Assert.Equal("ThirdParty.CryptoTickerAction", result.SkippedActions[0].ActionType);

            var main = result.Profiles[0];
            Assert.Equal("Streaming", main.Name);
            Assert.Equal(3, main.Rows);
            Assert.Equal(4, main.Columns);
            Assert.Equal("obs", main.Buttons[0].Action?.Type);
            Assert.Equal("toggle_mute", main.Buttons[0].Action?.Parameters["command"]);
            Assert.Equal("multi", main.Buttons[1].Action?.Type);
            Assert.Equal("switch_profile", main.Buttons[2].Action?.Type);
            Assert.Equal(result.Profiles[1].Id, main.Buttons[2].Action?.Parameters["profileId"]);

            var sub = result.Profiles[1];
            Assert.Equal("launch_app", sub.Buttons[0].Action?.Type);
            Assert.Equal("notepad.exe", sub.Buttons[0].Action?.Parameters["path"]);
        }

        [Fact]
        public void ReadWithReport_RejectsZipSlipEntries()
        {
            using var ms = CreateZip(("../evil.json", Encoding.UTF8.GetBytes("{}")));
            Assert.Throws<InvalidDataException>(() => BackupService.ReadWithReport(ms));
        }

        private static MemoryStream CreateZip(params (string Name, byte[] Data)[] entries)
        {
            var ms = new MemoryStream();
            using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
            {
                foreach (var (name, data) in entries)
                {
                    var e = zip.CreateEntry(name);
                    using var s = e.Open();
                    s.Write(data, 0, data.Length);
                }
            }
            ms.Position = 0;
            return ms;
        }
    }
}

using System;
using System.IO;
using System.IO.Compression;
using System.Text;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public class CompanionProfileImporterTests
    {
        private static readonly string SamplePngBase64 =
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2dIAAAAASUVORK5CYII=";

        [Fact]
        public void ReadWithReport_ParsesFullCompanionJson_SkipsEmptyPages_AndMapsActions()
        {
            var json = $$"""
            {
              "version": 6,
              "type": "full",
              "pages": {
                "1": {
                  "name": "Live Show",
                  "gridSize": { "minColumn": 0, "maxColumn": 3, "minRow": 0, "maxRow": 1 },
                  "controls": {
                    "0": {
                      "0": {
                        "type": "button",
                        "style": {
                          "text": "Cam 1",
                          "bgcolor": 16711680,
                          "png64": "{{SamplePngBase64}}"
                        },
                        "steps": {
                          "0": {
                            "action_sets": {
                              "down": [
                                {
                                  "instance": "obs",
                                  "definitionId": "set_scene",
                                  "options": { "scene": "Camera 1" }
                                }
                              ]
                            }
                          }
                        }
                      },
                      "1": {
                        "type": "button",
                        "style": { "text": "Webhook + Next" },
                        "steps": {
                          "0": {
                            "action_sets": {
                              "down": [
                                {
                                  "instance": "generic-http",
                                  "definitionId": "post",
                                  "options": { "url": "http://localhost:8080/hook" }
                                },
                                {
                                  "instance": "internal",
                                  "definitionId": "set_page",
                                  "options": { "page": "3" }
                                },
                                {
                                  "instance": "atem",
                                  "definitionId": "cut_program",
                                  "options": {}
                                }
                              ]
                            }
                          }
                        }
                      }
                    }
                  }
                },
                "2": {
                  "name": "Empty Page",
                  "controls": {}
                },
                "3": {
                  "name": "Audio",
                  "controls": {
                    "0": {
                      "0": {
                        "type": "button",
                        "style": { "text": "Play/Pause" },
                        "steps": {
                          "0": {
                            "action_sets": {
                              "down": [
                                {
                                  "instance": "system",
                                  "definitionId": "media_play_pause",
                                  "options": {}
                                }
                              ]
                            }
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
            """;

            using var ms = new MemoryStream(Encoding.UTF8.GetBytes(json));
            var report = BackupService.ReadWithReport(ms);

            Assert.Equal("companion", report.Format);
            Assert.Equal(2, report.Profiles.Count);
            Assert.Equal(3, report.ConvertedButtons);

            var live = report.Profiles[0];
            Assert.Equal("Live Show", live.Name);
            Assert.Equal(2, live.Rows);
            Assert.Equal(4, live.Columns);
            Assert.Equal(2, live.Buttons.Count);

            var cam1 = live.Buttons[0];
            Assert.Equal("Cam 1", cam1.Label);
            Assert.Equal("#FF0000", cam1.BackgroundColor);
            Assert.StartsWith("data:image/png;base64,", cam1.IconBase64);
            Assert.Equal("obs", cam1.Action?.Type);
            Assert.Equal("set_scene", cam1.Action?.Parameters["command"]);
            Assert.Equal("Camera 1", cam1.Action?.Parameters["scene"]);

            var multi = live.Buttons[1];
            Assert.Equal("multi", multi.Action?.Type);
            Assert.Contains("http", multi.Action?.Parameters["steps"]);
            Assert.Contains("switch_profile", multi.Action?.Parameters["steps"]);

            Assert.Single(report.SkippedActions);
            Assert.Equal("atem:cut_program", report.SkippedActions[0].ActionType);
            Assert.Equal("unsupported_companion_action", report.SkippedActions[0].Reason);
        }

        [Fact]
        public void ReadWithReport_ParsesGzipCompanionSinglePageExport()
        {
            var json = """
            {
              "version": 6,
              "type": "page",
              "page": {
                "name": "Single Page",
                "controls": {
                  "0": {
                    "0": {
                      "type": "button",
                      "style": { "text": "Mute Mic", "bgcolor": "#00FF00" },
                      "steps": {
                        "0": {
                          "action_sets": {
                            "down": [
                              {
                                "instance": "obs",
                                "definitionId": "toggle_mute",
                                "options": { "source": "Mic/Aux" }
                              }
                            ]
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
            """;

            using var gzStream = new MemoryStream();
            using (var gzip = new GZipStream(gzStream, CompressionLevel.Optimal, leaveOpen: true))
            {
                var bytes = Encoding.UTF8.GetBytes(json);
                gzip.Write(bytes, 0, bytes.Length);
            }
            gzStream.Position = 0;

            var report = BackupService.ReadWithReport(gzStream);

            Assert.Equal("companion", report.Format);
            Assert.Single(report.Profiles);
            Assert.Equal("Single Page", report.Profiles[0].Name);
            Assert.Single(report.Profiles[0].Buttons);
            Assert.Equal("obs", report.Profiles[0].Buttons[0].Action?.Type);
            Assert.Equal("toggle_mute", report.Profiles[0].Buttons[0].Action?.Parameters["command"]);
            Assert.Equal("Mic/Aux", report.Profiles[0].Buttons[0].Action?.Parameters["source"]);
        }

        [Fact]
        public void ReadWithReport_RejectsCompanionYamlWithClearMessage()
        {
            var yaml = "version: 7\ntype: full\npages:\n  '1':\n    name: Main\n";
            using var ms = new MemoryStream(Encoding.UTF8.GetBytes(yaml));

            var ex = Assert.Throws<InvalidDataException>(() => BackupService.ReadWithReport(ms));
            Assert.Contains("YAML", ex.Message, StringComparison.OrdinalIgnoreCase);
        }

        [Fact]
        public void DecompressGzipBounded_ThrowsWhenDecompressedExceedsCap()
        {
            using var gzStream = new MemoryStream();
            using (var gzip = new GZipStream(gzStream, CompressionLevel.Fastest, leaveOpen: true))
            {
                var chunk = new byte[4096];
                gzip.Write(chunk, 0, chunk.Length);
            }
            gzStream.Position = 0;

            Assert.Throws<InvalidDataException>(() =>
                CompanionProfileImporter.DecompressGzipBounded(gzStream, maxBytes: 1024));
        }

        [Fact]
        public void ReadJson_DropsOversizedIconOver2Mb()
        {
            var hugeBase64 = Convert.ToBase64String(new byte[(2 * 1024 * 1024) + 128]);
            var json = $$"""
            {
              "version": 6,
              "type": "page",
              "page": {
                "name": "Big Icon",
                "controls": {
                  "0": {
                    "0": {
                      "type": "button",
                      "style": { "text": "Huge", "png64": "{{hugeBase64}}" }
                    }
                  }
                }
              }
            }
            """;

            var report = CompanionProfileImporter.ReadJson(Encoding.UTF8.GetBytes(json));
            Assert.Single(report.Profiles);
            Assert.Single(report.Profiles[0].Buttons);
            Assert.Null(report.Profiles[0].Buttons[0].IconBase64);
        }
    }
}

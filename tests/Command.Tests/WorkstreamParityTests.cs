using System;
using System.Buffers;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using Command.Actions;
using Command.Actions.Providers;
using Command.Controllers;
using Command.Hubs;
using Command.Lib;
using Command.Lib.Input;
using Command.Models;
using Command.Services;
using Command.Services.Transfers;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using NAudio.Wave;
using Xunit;

namespace Command.Tests
{
    public sealed class WorkstreamParityTests
    {
        // ============================================================
        // Workstream A: FileManagementHandler & TransferPathPolicy
        // ============================================================

        [Fact]
        public void FileManagement_CreateRenameDelete_RejectsOutboundAndTraversal()
        {
            var tempRoot = Path.Combine(Path.GetTempPath(), "cmd_ws_a_" + Guid.NewGuid().ToString("N"));
            var inbound = Path.Combine(tempRoot, "inbound");
            var outbound = Path.Combine(tempRoot, "outbound");
            Directory.CreateDirectory(inbound);
            Directory.CreateDirectory(outbound);

            try
            {
                var deletedPaths = new List<string>();
                var jobHistory = new NoOpJobHistoryService();
                var handler = new FileManagementHandler(
                    rootId => string.Equals(rootId, "inbound", StringComparison.OrdinalIgnoreCase) ? inbound : null,
                    jobHistory,
                    NullLogger.Instance,
                    deleteActionOverride: (path, isDir) =>
                    {
                        deletedPaths.Add(path);
                        if (isDir && Directory.Exists(path)) Directory.Delete(path, true);
                        else if (File.Exists(path)) File.Delete(path);
                    });

                // Outbound is read-only for mutations
                Assert.False(handler.CreateDirectory("outbound", null, "Docs", "dev-1").Success);

                // Traversal rejected
                Assert.False(handler.CreateDirectory("inbound", "..\\outside", "Docs", "dev-1").Success);
                Assert.False(handler.CreateDirectory("inbound", null, "../evil", "dev-1").Success);

                // Reserved Windows name rejected
                Assert.False(handler.CreateDirectory("inbound", null, "CON", "dev-1").Success);

                // Valid mkdir inside inbound
                var created = handler.CreateDirectory("inbound", null, "Projects", "dev-1");
                Assert.True(created.Success);
                Assert.NotNull(created.Item);
                Assert.True(created.Item!.IsDirectory);
                Assert.Equal("Projects", created.Item.Name);
                Assert.True(Directory.Exists(Path.Combine(inbound, "Projects")));

                // Blocked extension on rename rejected
                var txtPath = Path.Combine(inbound, "Projects", "notes.txt");
                File.WriteAllText(txtPath, "hello");
                Assert.False(handler.RenameItem("inbound", "Projects/notes.txt", "payload.exe", "dev-1").Success);

                // Valid rename
                var renamed = handler.RenameItem("inbound", "Projects/notes.txt", "readme.txt", "dev-1");
                Assert.True(renamed.Success);
                Assert.Equal("readme.txt", renamed.Item!.Name);
                Assert.True(File.Exists(Path.Combine(inbound, "Projects", "readme.txt")));

                // Valid delete goes through recycle delegate
                var deleted = handler.DeleteItem("inbound", "Projects/readme.txt", "dev-1");
                Assert.True(deleted.Success);
                Assert.Single(deletedPaths);
                Assert.False(File.Exists(Path.Combine(inbound, "Projects", "readme.txt")));
            }
            finally
            {
                if (Directory.Exists(tempRoot))
                    Directory.Delete(tempRoot, true);
            }
        }

        // ============================================================
        // Workstream B: PCM Audio Converter & Chunker
        // ============================================================

        [Fact]
        public void PcmStreamConverter_ConvertsFloat32StereoAndMonoTo48kStereoInt16()
        {
            var floatStereo = new float[] { 0.5f, -0.5f, 1.0f, -1.0f };
            var bytesIn = new byte[floatStereo.Length * 4];
            Buffer.BlockCopy(floatStereo, 0, bytesIn, 0, bytesIn.Length);

            var stereoFormat = WaveFormat.CreateIeeeFloatWaveFormat(48000, 2);
            var stereoConverter = new PcmStreamConverter(stereoFormat);
            var pcm = stereoConverter.Convert(bytesIn, bytesIn.Length).ToArray();

            Assert.Equal(8, pcm.Length); // 2 frames * 2 channels * 2 bytes
            var left0 = BitConverter.ToInt16(pcm, 0);
            var right0 = BitConverter.ToInt16(pcm, 2);
            var left1 = BitConverter.ToInt16(pcm, 4);
            var right1 = BitConverter.ToInt16(pcm, 6);
            Assert.InRange(left0, (short)16300, (short)16400);
            Assert.InRange(right0, (short)-16400, (short)-16300);
            Assert.Equal(short.MaxValue, left1);
            Assert.InRange(right1, short.MinValue, (short)(short.MinValue + 1));

            // 24kHz mono float32 -> resampled 2x to 48kHz stereo int16
            var mono = new float[240];
            Array.Fill(mono, 0.25f);
            var monoBytes = new byte[mono.Length * 4];
            Buffer.BlockCopy(mono, 0, monoBytes, 0, monoBytes.Length);
            var monoFormat = WaveFormat.CreateIeeeFloatWaveFormat(24000, 1);
            var monoConverter = new PcmStreamConverter(monoFormat);
            var resampled = monoConverter.Convert(monoBytes, monoBytes.Length).ToArray();
            Assert.True(resampled.Length > 0);
            Assert.Equal(0, resampled.Length % 4);
        }

        [Fact]
        public void PcmFrameChunker_EmitsExact20msChunks()
        {
            const int chunkSize = AudioStreamService.ChunkBytes; // 3840 bytes = 20ms at 48kHz 16-bit stereo
            var chunker = new PcmFrameChunker(chunkSize);

            var f1 = chunker.Push(new byte[2000]);
            Assert.Empty(f1);

            var f2 = chunker.Push(new byte[2000]);
            Assert.Single(f2);
            Assert.Equal(chunkSize, f2[0].Length);

            var f3 = chunker.Push(new byte[chunkSize]);
            Assert.Single(f3);
            Assert.Equal(chunkSize, f3[0].Length);
        }

        // ============================================================
        // Workstream C: Notification Mirror Toast XML & Activation Parsing
        // ============================================================

        [Fact]
        public void WindowsToastPresenter_BuildsReplyAndActionsXml_AndParsesActivation()
        {
            var notification = new MirroredNotificationDisplay(
                AppLabel: "WhatsApp",
                Title: "Alice",
                Text: "Hello <world> & friends",
                NotificationKey: "0|com.whatsapp|42|null|10001",
                SourceDeviceId: "phone-1",
                Actions: new List<MirroredNotificationActionDto>
                {
                    new() { Index = 0, Title = "Mark as read", HasRemoteInput = false },
                    new() { Index = 1, Title = "Archive", HasRemoteInput = false },
                    new() { Index = 2, Title = "Mute", HasRemoteInput = false },
                    new() { Index = 3, Title = "Fourth ignored", HasRemoteInput = false },
                },
                CanReply: true,
                ReplyPlaceholder: "Responder…");

            var xml = WindowsToastNotificationPresenter.BuildToastXml(notification);
            Assert.Contains("<input id=\"replyText\" type=\"text\"", xml, StringComparison.Ordinal);
            Assert.Contains("arguments=\"act=reply\"", xml, StringComparison.Ordinal);
            Assert.Contains("arguments=\"act=action&amp;idx=0\"", xml, StringComparison.Ordinal);
            Assert.Contains("arguments=\"act=action&amp;idx=1\"", xml, StringComparison.Ordinal);
            // Max 3 action buttons total (reply + 2 quick actions)
            Assert.DoesNotContain("idx=2", xml, StringComparison.Ordinal);
            Assert.Contains("&lt;world&gt; &amp; friends", xml, StringComparison.Ordinal);

            var parsedReply = WindowsToastNotificationPresenter.ParseActivation(
                "0|com.whatsapp|42",
                "act=reply",
                new Dictionary<string, object> { ["replyText"] = "On my way!" });
            Assert.NotNull(parsedReply);
            Assert.Equal("reply", parsedReply!.ActionType);
            Assert.Equal("0|com.whatsapp|42", parsedReply.NotificationKey);
            Assert.Equal("On my way!", parsedReply.ReplyText);

            var parsedAction = WindowsToastNotificationPresenter.ParseActivation(
                "0|com.whatsapp|42",
                "act=action&idx=1",
                null);
            Assert.NotNull(parsedAction);
            Assert.Equal("action", parsedAction!.ActionType);
            Assert.Equal(1, parsedAction.ActionIndex);

            var tag1 = WindowsToastNotificationPresenter.ComputeToastTag("0|com.whatsapp|42|null|10001");
            var tag2 = WindowsToastNotificationPresenter.ComputeToastTag("0|com.whatsapp|42|null|10001");
            Assert.Equal(tag1, tag2);
            Assert.Equal(32, tag1.Length);
        }

        // ============================================================
        // Workstream D1: Profile Share & Duplication
        // ============================================================

        [Fact]
        public void ProfileShareService_EncodesStripsSecretsAndRoundTrips()
        {
            var svc = new ProfileShareService();
            var profile = new DeckProfile
            {
                Id = "prof-1",
                Name = "Streaming",
                Rows = 3,
                Columns = 5,
                BackgroundImageBase64 = "huge_base64_image_data",
                Buttons = new List<DeckButton>
                {
                    new()
                    {
                        Id = "b1",
                        Row = 0,
                        Column = 0,
                        Label = "Webhook",
                        IconBase64 = new string('A', 5000),
                        Action = new DeckAction
                        {
                            Type = "http",
                            Parameters = new Dictionary<string, string>
                            {
                                ["url"] = "https://example.com/hook",
                                ["authorization"] = "Bearer super-secret-token",
                            },
                        },
                    },
                    new()
                    {
                        Id = "b2",
                        Row = 0,
                        Column = 1,
                        Label = "Play",
                        Action = new DeckAction
                        {
                            Type = "media",
                            Parameters = new Dictionary<string, string> { ["operation"] = "play_pause" },
                        },
                    },
                },
            };

            var encoded = svc.Encode(profile);
            Assert.StartsWith(ProfileShareService.Prefix, encoded.Code, StringComparison.Ordinal);
            Assert.True(encoded.StrippedSecrets);
            Assert.Equal(2, encoded.ButtonCount);

            var preview = svc.DecodeAndPreview(encoded.Code);
            Assert.Equal("Streaming", preview.Name);
            Assert.Equal(2, preview.ButtonCount);
            Assert.True(preview.ContainsPrivilegedActions);
            Assert.Null(preview.Profile.BackgroundImageBase64);

            var httpBtn = preview.Profile.Buttons.Single(b => b.Label == "Webhook");
            Assert.Null(httpBtn.IconBase64);
            Assert.False(httpBtn.Action!.Parameters.ContainsKey("authorization"));
            Assert.Equal("https://example.com/hook", httpBtn.Action.Parameters["url"]);

            // Invalid prefix rejected
            Assert.Throws<ArgumentException>(() => svc.DecodeAndPreview("INVALID:abc"));
        }

        [Fact]
        public void ProfileShareService_ErrorsUsePlainLanguageAndTranslateInPtEnEs()
        {
            var svc = new ProfileShareService();
            var invalidInputs = new[]
            {
                "",
                "INVALID:abc",
                "CMD1:a",
                "CMD1:!!!not-base64!!!",
                "CMD1:" + new string('A', ProfileShareService.MaxEncodedLength + 1),
            };

            var forbiddenJargon = new[] { "CMD1:", "Base64Url", "Base64", "Deflate", "JSON", "descomprimir" };

            var prevEnglish = L.English;
            var prevSpanish = L.Spanish;
            var prevUiCulture = System.Globalization.CultureInfo.CurrentUICulture;
            try
            {
                foreach (var input in invalidInputs)
                {
                    L.English = false;
                    L.Spanish = false;
                    var pt = Assert.Throws<ArgumentException>(() => svc.DecodeAndPreview(input)).Message;

                    L.English = true;
                    var en = Assert.Throws<ArgumentException>(() => svc.DecodeAndPreview(input)).Message;

                    L.Spanish = true;
                    var es = Assert.Throws<ArgumentException>(() => svc.DecodeAndPreview(input)).Message;

                    Assert.NotEqual(pt, en);
                    Assert.NotEqual(pt, es);
                    Assert.NotEqual(en, es);

                    foreach (var jargon in forbiddenJargon)
                    {
                        Assert.DoesNotContain(jargon, pt, StringComparison.OrdinalIgnoreCase);
                        Assert.DoesNotContain(jargon, en, StringComparison.OrdinalIgnoreCase);
                        Assert.DoesNotContain(jargon, es, StringComparison.OrdinalIgnoreCase);
                    }
                }

                // Spanish UI lookup also resolves plain-language share error messages
                System.Globalization.CultureInfo.CurrentUICulture = new System.Globalization.CultureInfo("es");
                Assert.Contains(
                    "incompleto",
                    L.Ui("Este código de compartilhamento está incompleto ou inválido. Peça a quem enviou para copiá-lo novamente."),
                    StringComparison.OrdinalIgnoreCase);
            }
            finally
            {
                L.English = false;
                L.Spanish = false;
                if (prevEnglish) L.English = true;
                else if (prevSpanish) L.Spanish = true;
                System.Globalization.CultureInfo.CurrentUICulture = prevUiCulture;
            }
        }

        // ============================================================
        // Workstream D2: ScriptProvider Guardrails & Arg Splitting
        // ============================================================

        [Fact]
        public async Task ScriptProvider_DisabledByDefault_AndSplitsQuotedArgs()
        {
            var args = ScriptProvider.SplitArguments("--flag \"hello world\" 'single quoted' plain");
            Assert.Equal(new[] { "--flag", "hello world", "single quoted", "plain" }, args);

            var security = new SecurityPolicyService(credentialStore: null);
            security.SetScriptsEnabled(false);
            var tempScripts = Path.Combine(Path.GetTempPath(), "cmd_scripts_" + Guid.NewGuid().ToString("N"));
            var provider = new ScriptProvider(security, NullLogger<ScriptProvider>.Instance, tempScripts);

            try
            {
                Assert.True(ActionPolicy.IsPrivileged(new DeckAction { Type = "script" }));
                Assert.False(security.ScriptsEnabled);

                var ctx = new ActionContext(
                    new DeckAction
                    {
                        Type = "script",
                        Parameters = new Dictionary<string, string>
                        {
                            ["mode"] = "inline",
                            ["language"] = "bat",
                            ["inline"] = "echo hi",
                        },
                    },
                    "btn-script",
                    (_, _) => Task.FromResult(ActionExecutionResult.Ok()));

                await provider.ExecuteAsync(ctx);
                Assert.NotNull(ctx.ReportedFailure);
                Assert.Equal("SCRIPTS_DISABLED", ctx.ReportedFailure!.ErrorCode);

                // Inline materialization is deterministic via SHA-256
                var p1 = ScriptProvider.MaterializeInlineScript("echo hello", ".bat", tempScripts);
                var p2 = ScriptProvider.MaterializeInlineScript("echo hello", ".bat", tempScripts);
                Assert.Equal(p1, p2);
                Assert.True(File.Exists(p1));
            }
            finally
            {
                if (Directory.Exists(tempScripts))
                    Directory.Delete(tempScripts, true);
            }
        }

        // ============================================================
        // Workstream D3: HeldKeyTracker Hold / Release / Disconnect
        // ============================================================

        [Fact]
        public async Task HeldKeyTracker_TracksAndReleasesPerOwnerAndAll()
        {
            var events = new List<(string Op, KeyStroke Stroke)>();
            var stroke = KeySequence.Parse("^a").Single();

            using var tracker = new HeldKeyTracker(
                keyDown: s => events.Add(("down", s)),
                keyUp: s => events.Add(("up", s)),
                repeatSettingsProvider: () => (5000, 5000));

            tracker.Hold("conn-1", "prof:btn1", stroke, repeat: false);
            Assert.Equal(1, tracker.ActiveCount);
            Assert.Single(events);
            Assert.Equal("down", events[0].Op);

            // Release owner releases the held key
            tracker.ReleaseOwner("conn-1");
            Assert.Equal(0, tracker.ActiveCount);
            Assert.Equal(2, events.Count);
            Assert.Equal("up", events[1].Op);

            // Repeat fires additional KeyDown while held
            events.Clear();
            using var repeating = new HeldKeyTracker(
                keyDown: s => events.Add(("down", s)),
                keyUp: s => events.Add(("up", s)),
                repeatSettingsProvider: () => (50, 25));

            repeating.Hold("conn-2", "prof:btn2", stroke, repeat: true);
            await Task.Delay(140);
            repeating.Release("conn-2", "prof:btn2");
            Assert.True(events.Count(e => e.Op == "down") >= 2);
            Assert.Contains(events, e => e.Op == "up");
        }

        // ============================================================
        // Workstream D4: StepConditionEvaluator Fail-Closed & Negation
        // ============================================================

        [Fact]
        public void StepConditionEvaluator_HandlesNullUnknownAndNegateFailClosed()
        {
            var evaluator = new StepConditionEvaluator(
                isProcessRunning: name => string.Equals(name, "notepad", StringComparison.OrdinalIgnoreCase));

            // Null condition always passes
            Assert.True(evaluator.Evaluate(null));

            // Unknown condition fails closed (false), even when Negate is true
            Assert.False(evaluator.Evaluate(new StepCondition { Type = "unknown_condition" }));
            Assert.False(evaluator.Evaluate(new StepCondition { Type = "unknown_condition", Negate = true }));

            // Unavailable integrations fail closed
            Assert.False(evaluator.Evaluate(new StepCondition { Type = "obs_streaming" }));
            Assert.False(evaluator.Evaluate(new StepCondition { Type = "discord_muted" }));
            Assert.False(evaluator.Evaluate(new StepCondition { Type = "app_running", Target = "" }));

            // Valid condition + Negate
            Assert.True(evaluator.Evaluate(new StepCondition { Type = "app_running", Target = "notepad.exe" }));
            Assert.False(evaluator.Evaluate(new StepCondition { Type = "app_running", Target = "notepad.exe", Negate = true }));
            Assert.True(evaluator.Evaluate(new StepCondition { Type = "app_running", Target = "spotify.exe", Negate = true }));

            // ActionExecutorService MaxCallDepth is 10
            Assert.Equal(10, ActionExecutorService.MaxCallDepth);
        }

        [Fact]
        public void ScriptProvider_SchemaTranslatesTitleCategoryAndDescriptionToEnglish()
        {
            var security = new SecurityPolicyService(credentialStore: null);
            var provider = new ScriptProvider(security, NullLogger<ScriptProvider>.Instance);
            var executor = new ActionExecutorService(
                NullLogger<ActionExecutorService>.Instance,
                new IActionProvider[] { provider });
            var controller = new ActionsController(executor);

            var prevEnglish = L.English;
            try
            {
                L.English = false;
                var ptOk = Assert.IsType<Microsoft.AspNetCore.Mvc.OkObjectResult>(controller.Schema().Result);
                var pt = Assert.IsType<List<ActionSchema>>(ptOk.Value).Single();

                L.English = true;
                var enOk = Assert.IsType<Microsoft.AspNetCore.Mvc.OkObjectResult>(controller.Schema().Result);
                var en = Assert.IsType<List<ActionSchema>>(enOk.Value).Single();

                Assert.NotEqual(pt.Title, en.Title);
                Assert.NotEqual(pt.Category, en.Category);
                Assert.NotNull(pt.Description);
                Assert.NotEqual(pt.Description, en.Description);
                Assert.Equal(pt.Fields.Select(f => f.Key), en.Fields.Select(f => f.Key));
                Assert.Equal(pt.Fields.Select(f => f.Default), en.Fields.Select(f => f.Default));
            }
            finally
            {
                L.English = prevEnglish;
            }
        }

        [Fact]
        public void NewParityServices_ResolveFromDiWithoutConstructorFailure()
        {
            var services = new ServiceCollection();
            services.AddLogging();
            services.AddSingleton<ISecurityPolicyService>(_ => new SecurityPolicyService(credentialStore: null));
            services.AddSingleton<ProfileShareService>();
            services.AddSingleton<HeldKeyTracker>();
            services.AddSingleton<StepConditionEvaluator>();
            services.AddSingleton<AudioStreamService>();
            services.AddSingleton<IActionProvider, ScriptProvider>();
            services.AddSingleton<IActionProvider, MultiProvider>();

            using var sp = services.BuildServiceProvider(new ServiceProviderOptions { ValidateOnBuild = true, ValidateScopes = true });
            Assert.NotNull(sp.GetRequiredService<ProfileShareService>());
            Assert.NotNull(sp.GetRequiredService<HeldKeyTracker>());
            Assert.NotNull(sp.GetRequiredService<StepConditionEvaluator>());
            Assert.NotNull(sp.GetRequiredService<AudioStreamService>());
            var providers = sp.GetServices<IActionProvider>().ToList();
            Assert.Contains(providers, p => p.Type == "script");
            Assert.Contains(providers, p => p.Type == "multi");
        }

        private sealed class NoOpJobHistoryService : IJobHistoryService
        {
            public CommandJob GetOrCreateJob(string requestId, string actionType, string targetId, string? deviceId, out bool isExisting)
            {
                isExisting = false;
                return new CommandJob { Id = requestId, ActionType = actionType, TargetId = targetId, DeviceId = deviceId ?? string.Empty };
            }

            public void UpdateJob(string id, string status, string? errorMessage = null) { }

            public IReadOnlyList<CommandJob> GetJobs(string? deviceId = null, int limit = 50) => Array.Empty<CommandJob>();

            public CommandJob? GetJob(string id) => null;

            public void ClearHistory(string? deviceId = null) { }
        }

        // ============================================================
        // Wave 1: Audio Stream PcmStreamConverter & Pooled Chunker
        // ============================================================

        [Fact]
        public void PcmStreamConverter_Float32Stereo48k_ConvertsAndClampsSamples()
        {
            var format = WaveFormat.CreateIeeeFloatWaveFormat(48000, 2);
            float[] samples = { 0f, 0.5f, -0.5f, 1.0f, -1.0f, 1.5f, -1.5f, 0.25f };
            short[] expected =
            {
                0,
                (short)Math.Round(0.5f * short.MaxValue),
                (short)Math.Round(-0.5f * short.MaxValue),
                short.MaxValue,
                (short)-short.MaxValue,
                short.MaxValue,
                (short)-short.MaxValue,
                (short)Math.Round(0.25f * short.MaxValue),
            };
            byte[] input = new byte[samples.Length * sizeof(float)];
            Buffer.BlockCopy(samples, 0, input, 0, input.Length);

            var converter = new PcmStreamConverter(format);
            byte[] converted = converter.Convert(input, input.Length).ToArray();

            Assert.Equal(samples.Length * sizeof(short), converted.Length);

            for (int i = 0; i < samples.Length; i++)
            {
                short actual = BitConverter.ToInt16(converted, i * 2);
                Assert.Equal(expected[i], actual);
            }
        }

        [Fact]
        public void PcmStreamConverter_Surround51_DownmixesToStereo48k()
        {
            var format = WaveFormat.CreateIeeeFloatWaveFormat(48000, 6);
            const int frames = 480; // 10 ms at 48 kHz
            float[] samples = new float[frames * 6];
            for (int f = 0; f < frames; f++)
            {
                samples[f * 6 + 0] = 0.5f; // FL
                samples[f * 6 + 1] = -0.5f; // FR
                samples[f * 6 + 2] = 0.2f; // C
            }
            byte[] input = new byte[samples.Length * sizeof(float)];
            Buffer.BlockCopy(samples, 0, input, 0, input.Length);

            var converter = new PcmStreamConverter(format);
            byte[] output = converter.Convert(input, input.Length).ToArray();

            Assert.Equal(frames * 2 * sizeof(short), output.Length);
            short left = BitConverter.ToInt16(output, 0);
            short right = BitConverter.ToInt16(output, 2);
            Assert.True(left > 0, $"Expected positive left sample, got {left}");
            Assert.True(right < 0, $"Expected negative right sample, got {right}");
        }

        [Fact]
        public void PcmStreamConverter_44100HzSine_ContinuousAcross10msChunksWithoutClicks()
        {
            const int sourceRate = 44100;
            var format = WaveFormat.CreateIeeeFloatWaveFormat(sourceRate, 2);
            var converter = new PcmStreamConverter(format);

            const double freq = 440.0;
            const int chunkFrames = 441; // 10 ms
            const int numChunks = 10;
            var allOut = new List<short>();

            int sampleIndex = 0;
            for (int c = 0; c < numChunks; c++)
            {
                float[] chunk = new float[chunkFrames * 2];
                for (int f = 0; f < chunkFrames; f++)
                {
                    float val = (float)(0.5 * Math.Sin(2.0 * Math.PI * freq * sampleIndex / sourceRate));
                    chunk[f * 2] = val;
                    chunk[f * 2 + 1] = val;
                    sampleIndex++;
                }

                byte[] bytes = new byte[chunk.Length * sizeof(float)];
                Buffer.BlockCopy(chunk, 0, bytes, 0, bytes.Length);

                var pcm = converter.Convert(bytes, bytes.Length);
                for (int i = 0; i + 3 < pcm.Length; i += 4)
                {
                    allOut.Add(BitConverter.ToInt16(pcm.Slice(i, 2)));
                }
            }

            // 100 ms at 48 kHz ~= 4800 stereo frames (allow slight filter latency)
            Assert.InRange(allOut.Count, 4600, 4900);

            // After initial filter warmup, adjacent left-channel samples should not have sharp click discontinuities.
            // Max delta for 440 Hz sine at 48 kHz with amplitude 0.5*32767 is ~944.
            int maxDelta = 0;
            for (int i = 200; i < allOut.Count - 1; i++)
            {
                int delta = Math.Abs(allOut[i] - allOut[i - 1]);
                if (delta > maxDelta) maxDelta = delta;
            }
            Assert.True(maxDelta < 2500, $"Expected smooth resampled sine without chunk-boundary clicks, got maxDelta={maxDelta}");
        }

        [Fact]
        public void PcmFrameChunker_PooledPush_EmitsExactFramesAndAllowsPoolReturn()
        {
            var chunker = new PcmFrameChunker(100);
            var emitted = new List<byte[]>();

            byte[] input = Enumerable.Range(0, 250).Select(i => (byte)(i % 251)).ToArray();
            chunker.Push(input.AsSpan(), ArrayPool<byte>.Shared, frame =>
            {
                var copy = new byte[100];
                Buffer.BlockCopy(frame, 0, copy, 0, 100);
                emitted.Add(copy);
                ArrayPool<byte>.Shared.Return(frame);
            });

            Assert.Equal(2, emitted.Count);
            Assert.Equal(input.Take(100).ToArray(), emitted[0]);
            Assert.Equal(input.Skip(100).Take(100).ToArray(), emitted[1]);
        }

        // ============================================================
        // Wave 1: HeldKeyTracker Lease, Renew, Cross-Transport & Hub
        // ============================================================

        [Fact]
        public async Task HeldKeyTracker_LeaseAutoExpires_EmitsKeyUpAndStopsRepeat()
        {
            int downs = 0;
            int ups = 0;
            using var tracker = new HeldKeyTracker(
                keyDown: _ => Interlocked.Increment(ref downs),
                keyUp: _ => Interlocked.Increment(ref ups),
                repeatSettingsProvider: () => (50, 25),
                leaseTimeout: TimeSpan.FromMilliseconds(140));

            Assert.True(tracker.Hold("dev-1", "btn-1", new KeyStroke(KeyModifiers.None, 0x41, '\0'), repeat: true));
            Assert.Equal(1, tracker.ActiveCount);

            await Task.Delay(320);

            Assert.Equal(0, tracker.ActiveCount);
            Assert.Equal(1, Volatile.Read(ref ups));

            int downsAfterExpire = Volatile.Read(ref downs);
            await Task.Delay(120);
            Assert.Equal(downsAfterExpire, Volatile.Read(ref downs));
        }

        [Fact]
        public async Task HeldKeyTracker_RenewAndRepeatedHold_ExtendLeaseWithoutDuplicateKeyDown()
        {
            int downs = 0;
            int ups = 0;
            using var tracker = new HeldKeyTracker(
                keyDown: _ => Interlocked.Increment(ref downs),
                keyUp: _ => Interlocked.Increment(ref ups),
                repeatSettingsProvider: () => (500, 50),
                leaseTimeout: TimeSpan.FromMilliseconds(180));

            var stroke = new KeyStroke(KeyModifiers.None, 0x42, '\0');
            Assert.True(tracker.Hold("dev-1", "btn-1", stroke, repeat: false));
            Assert.Equal(1, Volatile.Read(ref downs));

            await Task.Delay(90);
            Assert.True(tracker.Renew("dev-1", "btn-1"));

            await Task.Delay(90);
            // Repeated Hold with same stroke also renews without duplicate KeyDown
            Assert.True(tracker.Hold("dev-1", "btn-1", stroke, repeat: false));

            await Task.Delay(90);
            Assert.Equal(1, tracker.ActiveCount);
            Assert.Equal(1, Volatile.Read(ref downs));
            Assert.Equal(0, Volatile.Read(ref ups));

            Assert.True(tracker.Release("dev-1", "btn-1"));
            Assert.Equal(0, tracker.ActiveCount);
            Assert.Equal(1, Volatile.Read(ref ups));
        }

        [Fact]
        public async Task DeckHub_OnDisconnected_ReleasesDeviceHoldsOnlyWhenLastConnectionCloses()
        {
            int ups = 0;
            using var tracker = new HeldKeyTracker(
                keyDown: _ => { },
                keyUp: _ => Interlocked.Increment(ref ups),
                leaseTimeout: TimeSpan.FromSeconds(10));

            var registry = new ConnectedDeviceRegistry();
            registry.RegisterConnection("conn-1", "dev-pixel");
            registry.RegisterConnection("conn-2", "dev-pixel");

            Assert.True(tracker.Hold("dev-pixel", "btn-hold", new KeyStroke(KeyModifiers.None, 0x20, '\0'), repeat: false));
            Assert.Equal(1, tracker.ActiveCount);

            var servicesMock = new Mock<IServiceProvider>();
            servicesMock.Setup(sp => sp.GetService(typeof(ConnectedDeviceRegistry))).Returns(registry);
            servicesMock.Setup(sp => sp.GetService(typeof(HeldKeyTracker))).Returns(tracker);

            static HubCallerContext MakeContext(string connId, string deviceId)
            {
                var ctx = new Mock<HubCallerContext>();
                ctx.SetupGet(c => c.ConnectionId).Returns(connId);
                ctx.SetupGet(c => c.User).Returns(new ClaimsPrincipal(
                    new ClaimsIdentity(new[] { new Claim("device_id", deviceId) })));
                return ctx.Object;
            }

            var hub1 = new DeckHub(servicesMock.Object, NullLogger<DeckHub>.Instance)
            {
                Context = MakeContext("conn-1", "dev-pixel")
            };
            await hub1.OnDisconnectedAsync(null);

            // Second connection for dev-pixel is still connected, so device-owned hold stays active.
            Assert.True(registry.IsConnected("dev-pixel"));
            Assert.Equal(1, tracker.ActiveCount);
            Assert.Equal(0, Volatile.Read(ref ups));

            var hub2 = new DeckHub(servicesMock.Object, NullLogger<DeckHub>.Instance)
            {
                Context = MakeContext("conn-2", "dev-pixel")
            };
            await hub2.OnDisconnectedAsync(null);

            // Last connection closed -> device-owned holds are released.
            Assert.False(registry.IsConnected("dev-pixel"));
            Assert.Equal(0, tracker.ActiveCount);
            Assert.Equal(1, Volatile.Read(ref ups));
        }

        [Fact]
        public void SecurityPolicyService_PersistsScriptsEnabledAcrossInstances()
        {
            var tempDir = Path.Combine(Path.GetTempPath(), $"command-sec-policy-{Guid.NewGuid():N}");
            var policyPath = Path.Combine(tempDir, "security-policy.json");
            try
            {
                var observed = new List<bool>();
                var first = new SecurityPolicyService(credentialStore: null, policyFilePath: policyPath);
                first.ScriptsPolicyChanged += observed.Add;

                Assert.False(first.ScriptsEnabled);

                first.SetScriptsEnabled(true, actor: "tray");
                Assert.True(first.ScriptsEnabled);
                Assert.Equal(new[] { true }, observed);
                Assert.True(File.Exists(policyPath));

                var reloaded = new SecurityPolicyService(credentialStore: null, policyFilePath: policyPath);
                Assert.True(reloaded.ScriptsEnabled);

                reloaded.SetScriptsEnabled(false, actor: "tray");
                var reloadedDisabled = new SecurityPolicyService(credentialStore: null, policyFilePath: policyPath);
                Assert.False(reloadedDisabled.ScriptsEnabled);
            }
            finally
            {
                if (Directory.Exists(tempDir))
                {
                    Directory.Delete(tempDir, recursive: true);
                }
            }
        }
    }
}

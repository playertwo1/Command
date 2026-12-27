using System;
using System.Collections.Generic;
using System.IO;
using System.Threading.Tasks;
using Command.Actions;
using Command.Models;
using Command.Services;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Command.Tests
{
    public class HotkeyTriggerTests : IDisposable
    {
        private readonly string _tempDir;

        public HotkeyTriggerTests()
        {
            _tempDir = Path.Combine(Path.GetTempPath(), $"cmd_hotkey_test_{Guid.NewGuid():N}");
            Directory.CreateDirectory(_tempDir);
        }

        public void Dispose()
        {
            try
            {
                if (Directory.Exists(_tempDir))
                    Directory.Delete(_tempDir, recursive: true);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        [Theory]
        [InlineData("Ctrl+Alt+F8", HotkeyChordParser.ModControl | HotkeyChordParser.ModAlt, 0x77u, "Ctrl+Alt+F8")]
        [InlineData("ctrl+shift+k", HotkeyChordParser.ModControl | HotkeyChordParser.ModShift, 0x4Bu, "Ctrl+Shift+K")]
        [InlineData("F9", 0u, 0x78u, "F9")]
        public void HotkeyChordParser_AcceptsValidChords(string input, uint expectedMods, uint expectedVk, string expectedCanonical)
        {
            var ok = HotkeyChordParser.TryParse(input, out var chord, out var err);
            Assert.True(ok, err);
            Assert.Equal(expectedMods, chord.Modifiers);
            Assert.Equal(expectedVk, chord.VirtualKey);
            Assert.Equal(expectedCanonical, chord.CanonicalString);
        }

        [Theory]
        [InlineData("a")]
        [InlineData("Space")]
        [InlineData("Enter")]
        [InlineData("Ctrl+;")]
        [InlineData("")]
        public void HotkeyChordParser_RejectsBareOrUnsafeKeys(string input)
        {
            var ok = HotkeyChordParser.TryParse(input, out _, out _);
            Assert.False(ok);
        }

        [Fact]
        public async Task TriggerService_RegistersFiresAndUnregistersHotkeyTrigger()
        {
            var config = new StreamDeckConfigService(
                NullLogger<StreamDeckConfigService>.Instance,
                _tempDir);
            var profile = config.GetProfilesSnapshot()[0];
            var button = new DeckButton
            {
                Id = "btn-safe",
                Label = "Safe",
                Action = new DeckAction { Type = "hotkey", Parameters = new() { ["keys"] = "Ctrl+C" } }
            };
            profile.Buttons.Add(button);
            config.SaveProfile(profile);

            var fakeProvider = new FakeActionProvider();
            var executor = new ActionExecutorService(
                NullLogger<ActionExecutorService>.Instance,
                new IActionProvider[] { fakeProvider });
            var fakeRegistrar = new FakeGlobalHotkeyRegistrar();
            var now = new DateTimeOffset(2026, 6, 1, 12, 0, 0, TimeSpan.Zero);

            var service = new TriggerService(
                config,
                executor,
                new StepConditionEvaluator(),
                new ProtectedScheduleService(),
                hotkeyRegistrar: fakeRegistrar,
                storagePath: Path.Combine(_tempDir, "triggers.json"),
                utcNow: () => now);

            var created = service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "Quick Copy",
                Enabled: true,
                EventType: "hotkey",
                ButtonId: "btn-safe",
                ProfileId: profile.Id,
                CooldownSeconds: 10,
                Hotkey: "ctrl+alt+f8"));

            Assert.Equal("Ctrl+Alt+F8", created.Hotkey);
            Assert.True(fakeRegistrar.Registered.ContainsKey(created.Id));

            // Duplicate enabled hotkey rejected
            Assert.Throws<ArgumentException>(() => service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "Duplicate",
                Enabled: true,
                EventType: "hotkey",
                ButtonId: "btn-safe",
                ProfileId: profile.Id,
                Hotkey: "Ctrl+Alt+F8")));

            // OS conflict rejected
            fakeRegistrar.NextRegisterFailure = "HOTKEY_ALREADY_IN_USE";
            Assert.Throws<ArgumentException>(() => service.Upsert(new DeckTrigger(
                Id: string.Empty,
                Name: "OS Conflict",
                Enabled: true,
                EventType: "hotkey",
                ButtonId: "btn-safe",
                ProfileId: profile.Id,
                Hotkey: "Ctrl+Alt+F9")));
            fakeRegistrar.NextRegisterFailure = null;

            // Fire hotkey -> executes action
            var first = await service.NotifyHotkeyAsync(created.Id);
            Assert.True(first.Success);
            Assert.Equal(1, fakeProvider.CallCount);

            // Second fire within cooldown -> blocked
            now = now.AddSeconds(2);
            var second = await service.NotifyHotkeyAsync(created.Id);
            Assert.False(second.Success);
            Assert.Equal("COOLDOWN_ACTIVE", second.Code);
            Assert.Equal(1, fakeProvider.CallCount);

            // Disable unregisters hotkey
            service.SetEnabled(created.Id, false);
            Assert.False(fakeRegistrar.Registered.ContainsKey(created.Id));

            // Re-enable registers again; delete unregisters
            service.SetEnabled(created.Id, true);
            Assert.True(fakeRegistrar.Registered.ContainsKey(created.Id));
            Assert.True(service.Delete(created.Id));
            Assert.False(fakeRegistrar.Registered.ContainsKey(created.Id));
        }

        private sealed class FakeGlobalHotkeyRegistrar : IGlobalHotkeyRegistrar
        {
            public event Action<string>? HotkeyPressed;
            public Dictionary<string, HotkeyChord> Registered { get; } = new(StringComparer.OrdinalIgnoreCase);
            public string? NextRegisterFailure { get; set; }

            public bool TryRegister(string triggerId, HotkeyChord chord, out string? errorReason)
            {
                if (NextRegisterFailure is not null)
                {
                    errorReason = NextRegisterFailure;
                    return false;
                }
                Registered[triggerId] = chord;
                errorReason = null;
                return true;
            }

            public void Unregister(string triggerId) => Registered.Remove(triggerId);
            public void UnregisterAll() => Registered.Clear();
            public void Dispose() => Registered.Clear();
            public void SimulatePress(string triggerId) => HotkeyPressed?.Invoke(triggerId);
        }

        private sealed class FakeActionProvider : IActionProvider
        {
            public string Type => "hotkey";
            public int CallCount { get; private set; }

            public ActionSchema Describe() => new ActionSchema
            {
                Type = Type,
            };

            public Task ExecuteAsync(ActionContext context)
            {
                CallCount++;
                return Task.CompletedTask;
            }
        }
    }
}

using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Text.Json;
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
using ActionContext = Command.Actions.ActionContext;

namespace Command.Tests
{
    public class ActionExecutorTests
    {
        private class FakeProvider : IActionProvider
        {
            private readonly Func<ActionContext, Task>? _onExecute;

            public FakeProvider(string type, params string[] aliases)
            {
                Type = type;
                Aliases = aliases;
            }

            public FakeProvider(string type, Func<ActionContext, Task> onExecute)
            {
                Type = type;
                Aliases = Array.Empty<string>();
                _onExecute = onExecute;
            }

            public string Type { get; }
            public IReadOnlyCollection<string> Aliases { get; }
            public List<(DeckAction action, string? buttonId)> Calls { get; } = new();

            public ActionSchema Describe() => new() { Title = Type };

            public async Task ExecuteAsync(ActionContext context)
            {
                Calls.Add((context.Action, context.ButtonId));
                if (_onExecute != null)
                {
                    await _onExecute(context);
                    return;
                }
                // Uma acao que dispara outra (como a multi) leva junto o botao de origem.
                if (context.Get("chain") is { Length: > 0 } next)
                    await context.ExecuteAsync(new DeckAction { Type = next });
            }
        }

        private static ActionExecutorService Executor(params IActionProvider[] providers) =>
            new(NullLogger<ActionExecutorService>.Instance, providers);

        private static StreamDeckController ControllerWith(
            DeckProfile profile,
            params IActionProvider[] providers)
        {
            var config = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance);
            var cache = typeof(StreamDeckConfigService).GetField(
                "_cache",
                System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!;
            cache.SetValue(config, new List<DeckProfile> { profile });
            var executor = Executor(providers);
            var controller = new StreamDeckController(
                config,
                executor,
                NullLogger<StreamDeckController>.Instance,
                Mock.Of<IHubContext<DeckHub>>(),
                new ButtonToggleService(NullLogger<ButtonToggleService>.Instance),
                Mock.Of<IInstalledAppDiscoveryService>());
            var httpContext = new DefaultHttpContext();
            httpContext.Connection.RemoteIpAddress = IPAddress.Loopback;
            controller.ControllerContext = new ControllerContext { HttpContext = httpContext };
            return controller;
        }

        private static (string? errorCode, string? error) ReadErrorPayload(ObjectResult result)
        {
            var json = JsonSerializer.Serialize(result.Value);
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            var code = root.TryGetProperty("errorCode", out var codeEl) ? codeEl.GetString() : null;
            var err = root.TryGetProperty("error", out var errEl) ? errEl.GetString() : null;
            return (code, err);
        }

        [Fact]
        public async Task Despacha_PeloTipo_SemDiferenciarMaiusculas_ePorAlias()
        {
            var launch = new FakeProvider("launch_app", "launchapp");
            var executor = Executor(launch);

            var r1 = await executor.ExecuteActionAsync(new DeckAction { Type = "LAUNCH_APP" });
            var r2 = await executor.ExecuteActionAsync(new DeckAction { Type = "launchApp" }, "b1");

            Assert.True(r1.Success);
            Assert.True(r2.Success);
            Assert.Equal(2, launch.Calls.Count);
            Assert.Equal("b1", launch.Calls[1].buttonId);
        }

        [Fact]
        public async Task TipoDesconhecido_NaoLanca_eRetornaUnknownAction()
        {
            var result = await Executor(new FakeProvider("obs"))
                .ExecuteActionAsync(new DeckAction { Type = "nada" });

            Assert.False(result.Success);
            Assert.Equal(ActionExecutionResult.UnknownActionCode, result.ErrorCode);
            Assert.False(string.IsNullOrWhiteSpace(result.ErrorMessage));
        }

        [Fact]
        public async Task TipoNone_RetornaSucesso()
        {
            var result = await Executor(new FakeProvider("obs"))
                .ExecuteActionAsync(new DeckAction { Type = "none" });

            Assert.True(result.Success);
            Assert.Null(result.ErrorCode);
        }

        [Fact]
        public async Task ExcecaoDoProvedor_NaoLanca_eRetornaActionExecutionFailed()
        {
            var failing = new FakeProvider("obs", _ => throw new InvalidOperationException("OBS offline"));
            var result = await Executor(failing).ExecuteActionAsync(new DeckAction { Type = "obs" });

            Assert.False(result.Success);
            Assert.Equal(ActionExecutionResult.ExecutionFailedCode, result.ErrorCode);
            Assert.False(string.IsNullOrWhiteSpace(result.ErrorMessage));
        }

        [Fact]
        public async Task AcaoEncadeada_PreservaOBotaoDeOrigem()
        {
            var a = new FakeProvider("a");
            var b = new FakeProvider("b");
            var executor = Executor(a, b);

            var result = await executor.ExecuteActionAsync(
                new DeckAction { Type = "a", Parameters = new() { ["chain"] = "b" } }, "botao");

            Assert.True(result.Success);
            Assert.Equal("botao", Assert.Single(b.Calls).buttonId);
        }

        [Fact]
        public async Task MultiAcao_InterrompeAoFalhar_eRetornaActionExecutionFailed()
        {
            var first = new FakeProvider("step1");
            var failing = new FakeProvider("step2", _ => throw new InvalidOperationException("boom"));
            var third = new FakeProvider("step3");
            var multi = new MultiProvider(NullLogger<MultiProvider>.Instance);
            var executor = Executor(multi, first, failing, third);

            var stepsJson = JsonSerializer.Serialize(new[]
            {
                new { type = "step1", delayMs = 0 },
                new { type = "step2", delayMs = 0 },
                new { type = "step3", delayMs = 0 },
            });

            var result = await executor.ExecuteActionAsync(new DeckAction
            {
                Type = "multi",
                Parameters = new() { ["steps"] = stepsJson }
            }, "multi-btn");

            Assert.False(result.Success);
            Assert.Equal(ActionExecutionResult.ExecutionFailedCode, result.ErrorCode);
            Assert.Contains("2", result.ErrorMessage);
            Assert.Contains("step2", result.ErrorMessage);
            Assert.Single(first.Calls);
            Assert.Single(failing.Calls);
            Assert.Empty(third.Calls);
        }

        [Fact]
        public async Task MultiAcao_ContinuaQuandoContinueOnErrorTrue_eRetornaSucessoSeProximoPassoPassar()
        {
            var failing = new FakeProvider("step1", _ => throw new InvalidOperationException("Discord offline"));
            var second = new FakeProvider("step2");
            var multi = new MultiProvider(NullLogger<MultiProvider>.Instance);
            var executor = Executor(multi, failing, second);

            var stepsJson = JsonSerializer.Serialize(new object[]
            {
                new { type = "step1", delayMs = 0, continueOnError = true },
                new { type = "step2", delayMs = 0, continueOnError = false },
            });

            var result = await executor.ExecuteActionAsync(new DeckAction
            {
                Type = "multi",
                Parameters = new() { ["steps"] = stepsJson }
            }, "multi-btn");

            Assert.True(result.Success);
            Assert.Single(failing.Calls);
            Assert.Single(second.Calls);
        }

        [Fact]
        public async Task MultiAcao_ComContinueOnErrorFalseExplicito_InterrompeImediatamente()
        {
            var failing = new FakeProvider("step1", _ => throw new InvalidOperationException("boom"));
            var second = new FakeProvider("step2");
            var multi = new MultiProvider(NullLogger<MultiProvider>.Instance);
            var executor = Executor(multi, failing, second);

            var stepsJson = JsonSerializer.Serialize(new object[]
            {
                new { type = "step1", delayMs = -50, continueOnError = false },
                new { type = "step2", delayMs = 0 },
            });

            var result = await executor.ExecuteActionAsync(new DeckAction
            {
                Type = "multi",
                Parameters = new() { ["steps"] = stepsJson }
            }, "multi-btn");

            Assert.False(result.Success);
            Assert.Equal(ActionExecutionResult.ExecutionFailedCode, result.ErrorCode);
            Assert.Contains("1", result.ErrorMessage);
            Assert.Contains("step1", result.ErrorMessage);
            Assert.Single(failing.Calls);
            Assert.Empty(second.Calls);
        }

        [Fact]
        public async Task MultiAcao_IgnoraMultiAninhado()
        {
            var step = new FakeProvider("step1");
            var multi = new MultiProvider(NullLogger<MultiProvider>.Instance);
            var executor = Executor(multi, step);

            var stepsJson = JsonSerializer.Serialize(new object[]
            {
                new { type = "multi", parameters = new Dictionary<string, string> { ["steps"] = "[]" }, delayMs = 0 },
                new { type = "step1", delayMs = 0 },
            });

            var result = await executor.ExecuteActionAsync(new DeckAction
            {
                Type = "multi",
                Parameters = new() { ["steps"] = stepsJson }
            }, "multi-btn");

            Assert.True(result.Success);
            Assert.Single(step.Calls);
        }

        [Fact]
        public async Task PressButton_Retorna400ParaAcaoDesconhecida_e500ParaFalhaDeProvedor()
        {
            var profile = new DeckProfile
            {
                Id = "p1",
                Buttons =
                {
                    new DeckButton { Id = "unknown-btn", Action = new DeckAction { Type = "inexistente" } },
                    new DeckButton { Id = "fail-btn", Action = new DeckAction { Type = "obs" } },
                    new DeckButton { Id = "ok-btn", Action = new DeckAction { Type = "ok" } },
                }
            };
            var controller = ControllerWith(
                profile,
                new FakeProvider("obs", _ => throw new InvalidOperationException("OBS disconnected")),
                new FakeProvider("ok"));

            var unknownResp = Assert.IsType<ObjectResult>(
                await controller.PressButton(new PressRequest { ProfileId = "p1", ButtonId = "unknown-btn" }));
            Assert.Equal(400, unknownResp.StatusCode);
            var (unknownCode, unknownErr) = ReadErrorPayload(unknownResp);
            Assert.Equal("UNKNOWN_ACTION", unknownCode);
            Assert.False(string.IsNullOrWhiteSpace(unknownErr));

            var failResp = Assert.IsType<ObjectResult>(
                await controller.PressButton(new PressRequest { ProfileId = "p1", ButtonId = "fail-btn" }));
            Assert.Equal(500, failResp.StatusCode);
            var (failCode, failErr) = ReadErrorPayload(failResp);
            Assert.Equal("ACTION_EXECUTION_FAILED", failCode);
            Assert.False(string.IsNullOrWhiteSpace(failErr));

            Assert.IsType<OkResult>(
                await controller.PressButton(new PressRequest { ProfileId = "p1", ButtonId = "ok-btn" }));
        }

        [Fact]
        public async Task ExecuteAction_Retorna400ParaAcaoDesconhecida_e500ParaFalhaDeProvedor()
        {
            var controller = ControllerWith(
                new DeckProfile { Id = "p1" },
                new FakeProvider("obs", _ => throw new InvalidOperationException("OBS disconnected")),
                new FakeProvider("ok"));

            var unknownResp = Assert.IsType<ObjectResult>(
                await controller.ExecuteAction(new DeckAction { Type = "desconhecida" }));
            Assert.Equal(400, unknownResp.StatusCode);
            Assert.Equal("UNKNOWN_ACTION", ReadErrorPayload(unknownResp).errorCode);

            var failResp = Assert.IsType<ObjectResult>(
                await controller.ExecuteAction(new DeckAction { Type = "obs" }));
            Assert.Equal(500, failResp.StatusCode);
            Assert.Equal("ACTION_EXECUTION_FAILED", ReadErrorPayload(failResp).errorCode);

            Assert.IsType<OkResult>(
                await controller.ExecuteAction(new DeckAction { Type = "ok" }));
        }

        [Fact]
        public void Schema_MarcaTiposPrivilegiados_eUsaOTipoDoProvedor()
        {
            var schema = Executor(new FakeProvider("hotkey"), new FakeProvider("obs")).DescribeAll();

            Assert.True(schema.Single(s => s.Type == "hotkey").Privileged);
            Assert.False(schema.Single(s => s.Type == "obs").Privileged);
        }

        [Fact]
        public void HotkeyProvider_Describe_UsesCustomHotkeyEditorAndKeepsKeysField()
        {
            var provider = new HotkeyProvider(new Mock<IAppActivator>().Object);
            var schema = provider.Describe();

            Assert.Equal("hotkey", schema.Type);
            Assert.Equal("hotkey", schema.Editor);
            Assert.Contains(schema.Fields, f => f.Key == "keys" && f.Required);
        }
    }
}

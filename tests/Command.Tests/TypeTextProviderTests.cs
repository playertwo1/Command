using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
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
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;
using ActionContext = Command.Actions.ActionContext;

namespace Command.Tests
{
    public class TypeTextProviderTests
    {
        private static ActionContext ContextFor(string? text, string? pressEnter = null)
        {
            var parameters = new Dictionary<string, string>();
            if (text != null) parameters["text"] = text;
            if (pressEnter != null) parameters["pressEnter"] = pressEnter;
            var action = new DeckAction { Type = "type_text", Parameters = parameters };
            return new ActionContext(action, "btn-1", (_, _) => Task.FromResult(ActionExecutionResult.Ok()));
        }

        [Fact]
        public void Describe_ExposesExpectedSchemaAndPrivilegedFlag()
        {
            var injector = new Mock<IRemoteInputInjector>();
            var provider = new TypeTextProvider(injector.Object);
            var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, new IActionProvider[] { provider });

            var schema = Assert.Single(executor.DescribeAll());

            Assert.Equal("type_text", schema.Type);
            Assert.Equal("Sistema", schema.Category);
            Assert.Equal("keyboard", schema.Icon);
            Assert.True(schema.Privileged);
            Assert.Null(schema.Editor);

            var textField = Assert.Single(schema.Fields, f => f.Key == "text");
            Assert.Equal(FieldKind.Multiline, textField.Kind);
            Assert.True(textField.Required);
            Assert.Equal(TypeTextProvider.MaxTextLength, textField.Max);

            var enterField = Assert.Single(schema.Fields, f => f.Key == "pressEnter");
            Assert.Equal(FieldKind.Toggle, enterField.Kind);
            Assert.Equal("false", enterField.Default);
        }

        [Fact]
        public void Schema_InEnglish_TranslatesTitleCategoryDescriptionAndFields()
        {
            var injector = new Mock<IRemoteInputInjector>();
            var provider = new TypeTextProvider(injector.Object);
            var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, new IActionProvider[] { provider });
            var controller = new ActionsController(executor);

            L.English = false;
            var pt = Assert.Single(Assert.IsType<List<ActionSchema>>(Assert.IsType<OkObjectResult>(controller.Schema().Result).Value));

            L.English = true;
            ActionSchema en;
            try
            {
                en = Assert.Single(Assert.IsType<List<ActionSchema>>(Assert.IsType<OkObjectResult>(controller.Schema().Result).Value));
            }
            finally
            {
                L.English = false;
            }

            Assert.NotEqual(pt.Title, en.Title);
            Assert.NotEqual(pt.Category, en.Category);
            Assert.NotNull(pt.Description);
            Assert.NotEqual(pt.Description, en.Description);
            Assert.Equal(pt.Fields.Select(f => f.Key), en.Fields.Select(f => f.Key));
            Assert.Equal(pt.Fields.Select(f => f.Default), en.Fields.Select(f => f.Default));
            foreach (var pair in pt.Fields.Zip(en.Fields))
            {
                Assert.NotEqual(pair.First.Label, pair.Second.Label);
                if (pair.First.Hint != null) Assert.NotEqual(pair.First.Hint, pair.Second.Hint);
                if (pair.First.Help != null) Assert.NotEqual(pair.First.Help, pair.Second.Help);
            }
        }

        [Fact]
        public async Task ExecuteAsync_SendsTextWithoutTrailingEnterByDefault()
        {
            var injector = new Mock<IRemoteInputInjector>();
            var provider = new TypeTextProvider(injector.Object);

            await provider.ExecuteAsync(ContextFor("Olá, mundo! ☃\nLinha 2"));

            injector.Verify(i => i.SendText("Olá, mundo! ☃\nLinha 2"), Times.Once);
            injector.Verify(i => i.SendKey(It.IsAny<string>()), Times.Never);
        }

        [Fact]
        public async Task ExecuteAsync_AppendsTrailingEnterOnlyWhenPressEnterIsTrue()
        {
            var calls = new List<string>();
            var injector = new Mock<IRemoteInputInjector>();
            injector.Setup(i => i.SendText(It.IsAny<string>())).Callback<string>(t => calls.Add("text:" + t));
            injector.Setup(i => i.SendKey(It.IsAny<string>())).Callback<string>(k => calls.Add("key:" + k));
            var provider = new TypeTextProvider(injector.Object);

            await provider.ExecuteAsync(ContextFor("git status", "true"));

            Assert.Equal(new[] { "text:git status", "key:{ENTER}" }, calls);

            calls.Clear();
            await provider.ExecuteAsync(ContextFor("git diff", "false"));

            Assert.Equal(new[] { "text:git diff" }, calls);
        }

        [Fact]
        public async Task ExecuteAsync_RunsInjectionOnBackgroundThread()
        {
            int callerThreadId = 0;
            int? injectorThreadId = null;
            var injector = new Mock<IRemoteInputInjector>();
            injector.Setup(i => i.SendText(It.IsAny<string>()))
                .Callback<string>(_ => injectorThreadId = Environment.CurrentManagedThreadId);
            var provider = new TypeTextProvider(injector.Object);

            // Executa em uma thread dedicada para garantir que Task.Run despacha para o ThreadPool.
            var started = new TaskCompletionSource<Task>(TaskCreationOptions.RunContinuationsAsynchronously);
            var thread = new Thread(() =>
            {
                callerThreadId = Environment.CurrentManagedThreadId;
                started.SetResult(provider.ExecuteAsync(ContextFor("abc")));
            });
            thread.Start();
            var executionTask = await started.Task;
            await executionTask;
            thread.Join();

            Assert.NotNull(injectorThreadId);
            Assert.NotEqual(callerThreadId, injectorThreadId);
        }

        [Fact]
        public async Task ExecuteAsync_AcceptsExactMaxLength()
        {
            var injector = new Mock<IRemoteInputInjector>();
            var provider = new TypeTextProvider(injector.Object);
            var exact = new string('a', TypeTextProvider.MaxTextLength);

            await provider.ExecuteAsync(ContextFor(exact));

            injector.Verify(i => i.SendText(exact), Times.Once);
        }

        [Theory]
        [InlineData(null)]
        [InlineData("")]
        public async Task ExecuteAsync_EmptyText_FailsValidationCleanlyViaExecutor(string? emptyText)
        {
            var injector = new Mock<IRemoteInputInjector>();
            var provider = new TypeTextProvider(injector.Object);
            var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, new IActionProvider[] { provider });

            var parameters = new Dictionary<string, string>();
            if (emptyText != null) parameters["text"] = emptyText;

            var result = await executor.ExecuteActionAsync(new DeckAction { Type = "type_text", Parameters = parameters });

            Assert.False(result.Success);
            Assert.Equal(ActionExecutionResult.InvalidParametersCode, result.ErrorCode);
            Assert.False(string.IsNullOrWhiteSpace(result.ErrorMessage));
            injector.Verify(i => i.SendText(It.IsAny<string>()), Times.Never);
            injector.Verify(i => i.SendKey(It.IsAny<string>()), Times.Never);
        }

        [Fact]
        public async Task ExecuteAsync_Exceeding500Chars_FailsValidationCleanlyWith400()
        {
            var injector = new Mock<IRemoteInputInjector>();
            var provider = new TypeTextProvider(injector.Object);
            var executor = new ActionExecutorService(NullLogger<ActionExecutorService>.Instance, new IActionProvider[] { provider });
            var config = new StreamDeckConfigService(NullLogger<StreamDeckConfigService>.Instance);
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

            var tooLong = new string('x', TypeTextProvider.MaxTextLength + 1);
            var response = Assert.IsType<ObjectResult>(await controller.ExecuteAction(new DeckAction
            {
                Type = "type_text",
                Parameters = new Dictionary<string, string> { ["text"] = tooLong },
            }));

            Assert.Equal(400, response.StatusCode);
            injector.Verify(i => i.SendText(It.IsAny<string>()), Times.Never);
        }

        [Fact]
        public void BuildTextStrokes_NormalizesCrLfAndLfToVkReturnAndPreservesUnicode()
        {
            var crlf = WindowsRemoteInputInjector.BuildTextStrokes("a\r\nb");
            Assert.Equal(
                new[]
                {
                    KeyStroke.ForChar(KeyModifiers.None, 'a'),
                    KeyStroke.ForKey(KeyModifiers.None, 0x0D),
                    KeyStroke.ForChar(KeyModifiers.None, 'b'),
                },
                crlf);

            var lfAndUnicode = WindowsRemoteInputInjector.BuildTextStrokes("olá\n☃\r\nfim");
            Assert.Equal(
                new[]
                {
                    KeyStroke.ForChar(KeyModifiers.None, 'o'),
                    KeyStroke.ForChar(KeyModifiers.None, 'l'),
                    KeyStroke.ForChar(KeyModifiers.None, 'á'),
                    KeyStroke.ForKey(KeyModifiers.None, 0x0D),
                    KeyStroke.ForChar(KeyModifiers.None, '☃'),
                    KeyStroke.ForKey(KeyModifiers.None, 0x0D),
                    KeyStroke.ForChar(KeyModifiers.None, 'f'),
                    KeyStroke.ForChar(KeyModifiers.None, 'i'),
                    KeyStroke.ForChar(KeyModifiers.None, 'm'),
                },
                lfAndUnicode);

            var standaloneCr = WindowsRemoteInputInjector.BuildTextStrokes("x\ry");
            Assert.Equal(
                new[]
                {
                    KeyStroke.ForChar(KeyModifiers.None, 'x'),
                    KeyStroke.ForKey(KeyModifiers.None, 0x0D),
                    KeyStroke.ForChar(KeyModifiers.None, 'y'),
                },
                standaloneCr);

            Assert.Empty(WindowsRemoteInputInjector.BuildTextStrokes(""));
            Assert.Empty(WindowsRemoteInputInjector.BuildTextStrokes(null));
        }
    }
}

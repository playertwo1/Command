using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Actions;
using Command.Actions.Providers;
using Command.Controllers;
using Command.Hubs;
using Command.Lib;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class VariableStoreTests
    {
        private static string CreateTempDir()
        {
            var dir = Path.Combine(Path.GetTempPath(), "command-vars-test-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(dir);
            return dir;
        }

        private static void CleanupDir(string dir)
        {
            if (Directory.Exists(dir)) Directory.Delete(dir, recursive: true);
        }

        [Fact]
        public void VariableService_PersistsAcrossRestartsAndBroadcastsSignalR()
        {
            var dir = CreateTempDir();
            try
            {
                var clientProxy = new Mock<IClientProxy>();
                var hubClients = new Mock<IHubClients>();
                hubClients.Setup(c => c.All).Returns(clientProxy.Object);
                var hubContext = new Mock<IHubContext<DeckHub>>();
                hubContext.Setup(h => h.Clients).Returns(hubClients.Object);

                var svc = new VariableService(NullLogger<VariableService>.Instance, hubContext.Object, dir);
                var created = svc.Upsert("deaths", VariableTypes.Number, "0", "0");
                Assert.Equal("deaths", created.Name);
                Assert.Equal(VariableTypes.Number, created.Type);
                Assert.Equal("0", created.Value);

                svc.Upsert("stream_mode", VariableTypes.String, "chatting", "starting");
                svc.Upsert("obs.live", VariableTypes.Bool, "true", "false");

                // Broadcast called at least once for ReceiveVariablesUpdate
                var broadcastDone = false;
                for (var attempt = 0; attempt < 20 && !broadcastDone; attempt++)
                {
                    if (clientProxy.Invocations.Count >= 3)
                    {
                        broadcastDone = true;
                        break;
                    }
                    Thread.Sleep(25);
                }

                clientProxy.Verify(
                    p => p.SendCoreAsync(
                        VariableService.Event,
                        It.Is<object?[]>(args => args.Length == 1 && args[0] is Dictionary<string, object?>),
                        It.IsAny<CancellationToken>()),
                    Times.AtLeast(3));

                // Reload in a fresh service instance (simulating restart)
                var reloaded = new VariableService(NullLogger<VariableService>.Instance, null, dir);
                Assert.Equal(3, reloaded.GetAll().Count);
                Assert.True(reloaded.TryGet("deaths", out var d));
                Assert.Equal("0", d.Value);
                Assert.True(reloaded.TryGet("stream_mode", out var m));
                Assert.Equal("chatting", m.Value);
                Assert.Equal("starting", m.InitialValue);
                Assert.True(reloaded.TryGet("obs.live", out var l));
                Assert.Equal("true", l.Value);

                Assert.True(reloaded.Delete("obs.live"));
                Assert.False(reloaded.Delete("obs.live"));

                var afterDelete = new VariableService(NullLogger<VariableService>.Instance, null, dir);
                Assert.Equal(2, afterDelete.GetAll().Count);
                Assert.False(afterDelete.TryGet("obs.live", out _));
            }
            finally
            {
                CleanupDir(dir);
            }
        }

        [Fact]
        public void VariableService_ValidatesNamesTypesAndBounds()
        {
            var dir = CreateTempDir();
            try
            {
                var svc = new VariableService(NullLogger<VariableService>.Instance, null, dir);

                Assert.Throws<ArgumentException>(() => svc.Upsert("", VariableTypes.String, "a"));
                Assert.Throws<ArgumentException>(() => svc.Upsert("bad name", VariableTypes.String, "a"));
                Assert.Throws<ArgumentException>(() => svc.Upsert("bad$name", VariableTypes.String, "a"));
                Assert.Throws<ArgumentException>(() => svc.Upsert("bad/name", VariableTypes.String, "a"));
                Assert.Throws<ArgumentException>(() => svc.Upsert("_receivedAt", VariableTypes.String, "a"));
                Assert.Throws<ArgumentException>(() => svc.Upsert(new string('a', VariableLimits.MaxNameLength + 1), VariableTypes.String, "a"));
                Assert.Throws<ArgumentException>(() => svc.Upsert("ok", "object", "a"));
                Assert.Throws<ArgumentException>(() => svc.Upsert("ok", VariableTypes.Number, "not-a-number"));
                Assert.Throws<ArgumentException>(() => svc.Upsert("ok", VariableTypes.Bool, "maybe"));
                Assert.Throws<ArgumentException>(() => svc.Upsert("ok", VariableTypes.String, new string('x', VariableLimits.MaxValueLength + 1)));

                // Valid boundary name with letters, numbers, underscore, and dot
                var valid = svc.Upsert("counter_1.total", VariableTypes.Number, "42");
                Assert.Equal("42", valid.Value);
            }
            finally
            {
                CleanupDir(dir);
            }
        }

        [Fact]
        public void VariableService_AppliesAllOperationsCorrectly()
        {
            var dir = CreateTempDir();
            try
            {
                var svc = new VariableService(NullLogger<VariableService>.Instance, null, dir);
                svc.Upsert("deaths", VariableTypes.Number, "0", "0");
                svc.Upsert("mode", VariableTypes.String, "idle", "idle");
                svc.Upsert("live", VariableTypes.Bool, "false", "false");

                Assert.Equal("3", svc.ApplyOperation("deaths", "increment", step: 3).Value);
                Assert.Equal("1", svc.ApplyOperation("deaths", "decrement", step: 2).Value);
                Assert.Equal("10", svc.ApplyOperation("deaths", "set", value: "10").Value);
                Assert.Equal("0", svc.ApplyOperation("deaths", "reset").Value);

                Assert.Equal("gaming", svc.ApplyOperation("mode", "set", value: "gaming").Value);
                Assert.Equal("idle", svc.ApplyOperation("mode", "reset").Value);

                Assert.Equal("true", svc.ApplyOperation("live", "toggle").Value);
                Assert.Equal("false", svc.ApplyOperation("live", "toggle").Value);
                Assert.Equal("true", svc.ApplyOperation("live", "set", value: "true").Value);
                Assert.Equal("false", svc.ApplyOperation("live", "reset").Value);

                // Type mismatch errors
                Assert.Throws<InvalidOperationException>(() => svc.ApplyOperation("mode", "increment", step: 1));
                Assert.Throws<InvalidOperationException>(() => svc.ApplyOperation("deaths", "toggle"));
                Assert.Throws<InvalidOperationException>(() => svc.ApplyOperation("missing", "reset"));
            }
            finally
            {
                CleanupDir(dir);
            }
        }

        [Fact]
        public async Task VariableProvider_ExecutesInsideMultiProviderAndAppearsInSchema()
        {
            var dir = CreateTempDir();
            try
            {
                var svc = new VariableService(NullLogger<VariableService>.Instance, null, dir);
                svc.Upsert("stream_mode", VariableTypes.String, "brb", "brb");
                svc.Upsert("deaths", VariableTypes.Number, "0", "0");

                var evaluator = new StepConditionEvaluator(variables: svc);
                var varProvider = new VariableProvider(svc);
                var multiProvider = new MultiProvider(NullLogger<MultiProvider>.Instance, evaluator);

                var executor = new ActionExecutorService(
                    NullLogger<ActionExecutorService>.Instance,
                    new IActionProvider[] { varProvider, multiProvider });

                // Schema exposes variable provider and translates to English
                var actionsController = new ActionsController(executor);
                var prevEnglish = L.English;
                try
                {
                    L.English = false;
                    var ptSchema = Assert.IsType<List<ActionSchema>>(
                        Assert.IsType<OkObjectResult>(actionsController.Schema().Result).Value)
                        .Single(s => s.Type == "variable");
                    Assert.Equal(VariableService.Event, ptSchema.StateEvent);
                    Assert.False(ptSchema.Privileged);

                    L.English = true;
                    var enSchema = Assert.IsType<List<ActionSchema>>(
                        Assert.IsType<OkObjectResult>(actionsController.Schema().Result).Value)
                        .Single(s => s.Type == "variable");
                    Assert.NotEqual(ptSchema.Title, enSchema.Title);
                    Assert.NotEqual(ptSchema.Description, enSchema.Description);
                }
                finally
                {
                    L.English = prevEnglish;
                }

                // Multi-action branches on var_equals and updates variables
                var steps = new List<MultiStep>
                {
                    new()
                    {
                        Type = "variable",
                        Parameters = new Dictionary<string, string>
                        {
                            ["name"] = "deaths",
                            ["operation"] = "increment",
                            ["step"] = "1",
                        },
                        If = new StepCondition { Type = "var_equals", Target = "stream_mode", Value = "brb" },
                    },
                    new()
                    {
                        Type = "variable",
                        Parameters = new Dictionary<string, string>
                        {
                            ["name"] = "deaths",
                            ["operation"] = "increment",
                            ["step"] = "99",
                        },
                        If = new StepCondition { Type = "var_equals", Target = "stream_mode", Value = "live" },
                    },
                    new()
                    {
                        Type = "variable",
                        Parameters = new Dictionary<string, string>
                        {
                            ["name"] = "stream_mode",
                            ["operation"] = "set",
                            ["value"] = "live",
                        },
                    },
                };

                var result = await executor.ExecuteActionAsync(new DeckAction
                {
                    Type = "multi",
                    Parameters = new Dictionary<string, string>
                    {
                        ["steps"] = JsonSerializer.Serialize(steps),
                    },
                });

                Assert.True(result.Success);
                Assert.True(svc.TryGet("deaths", out var deaths));
                Assert.Equal("1", deaths.Value);
                Assert.True(svc.TryGet("stream_mode", out var mode));
                Assert.Equal("live", mode.Value);
            }
            finally
            {
                CleanupDir(dir);
            }
        }

        [Fact]
        public void VariablesController_CrudEndpointsWork()
        {
            var dir = CreateTempDir();
            try
            {
                var svc = new VariableService(NullLogger<VariableService>.Instance, null, dir);
                var controller = new VariablesController(svc);

                var created = Assert.IsType<DeckVariable>(
                    Assert.IsType<OkObjectResult>(controller.Create(new UpsertVariableRequest
                    {
                        Name = "score",
                        Type = VariableTypes.Number,
                        Value = "5",
                        InitialValue = "0",
                    })).Value);
                Assert.Equal("score", created.Name);
                Assert.Equal("5", created.Value);

                var listOk = Assert.IsType<OkObjectResult>(controller.List());
                Assert.NotNull(listOk.Value);

                var optionsOk = Assert.IsType<OkObjectResult>(controller.Options());
                Assert.NotNull(optionsOk.Value);

                var updated = Assert.IsType<DeckVariable>(
                    Assert.IsType<OkObjectResult>(controller.Set("score", new SetVariableRequest
                    {
                        Type = VariableTypes.Number,
                        Value = "12",
                        InitialValue = "0",
                    })).Value);
                Assert.Equal("12", updated.Value);

                Assert.IsType<BadRequestObjectResult>(controller.Set("bad name!", new SetVariableRequest
                {
                    Type = VariableTypes.String,
                    Value = "x",
                }));

                Assert.IsType<NoContentResult>(controller.Delete("score"));
                Assert.IsType<NotFoundObjectResult>(controller.GetByName("score"));
                Assert.IsType<NotFoundObjectResult>(controller.Delete("score"));
            }
            finally
            {
                CleanupDir(dir);
            }
        }

        [Fact]
        public void StepConditionEvaluator_VariableOperatorsTypeMismatchesMissingAndNegate()
        {
            var dir = CreateTempDir();
            try
            {
                var svc = new VariableService(NullLogger<VariableService>.Instance, null, dir);
                svc.Upsert("deaths", VariableTypes.Number, "5", "0");
                svc.Upsert("zero", VariableTypes.Number, "0", "0");
                svc.Upsert("mode", VariableTypes.String, "gaming", "idle");
                svc.Upsert("empty_str", VariableTypes.String, "", "");
                svc.Upsert("live", VariableTypes.Bool, "true", "false");
                svc.Upsert("muted", VariableTypes.Bool, "false", "false");

                var evaluator = new StepConditionEvaluator(variables: svc);

                // var_equals & var_not_equals
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_equals", Target = "mode", Value = "gaming" }));
                Assert.False(evaluator.Evaluate(new StepCondition { Type = "var_equals", Target = "mode", Value = "idle" }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_not_equals", Target = "mode", Value = "idle" }));
                Assert.False(evaluator.Evaluate(new StepCondition { Type = "var_not_equals", Target = "mode", Value = "gaming" }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_equals", Target = "deaths", Value = "5.0" }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_equals", Target = "live", Value = "true" }));

                // Numeric comparisons: var_gt, var_gte, var_lt, var_lte
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_gt", Target = "deaths", Value = "4" }));
                Assert.False(evaluator.Evaluate(new StepCondition { Type = "var_gt", Target = "deaths", Value = "5" }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_gte", Target = "deaths", Value = "5" }));
                Assert.False(evaluator.Evaluate(new StepCondition { Type = "var_gte", Target = "deaths", Value = "6" }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_lt", Target = "deaths", Value = "6" }));
                Assert.False(evaluator.Evaluate(new StepCondition { Type = "var_lt", Target = "deaths", Value = "5" }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_lte", Target = "deaths", Value = "5" }));
                Assert.False(evaluator.Evaluate(new StepCondition { Type = "var_lte", Target = "deaths", Value = "4" }));

                // var_truthy
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_truthy", Target = "live" }));
                Assert.False(evaluator.Evaluate(new StepCondition { Type = "var_truthy", Target = "muted" }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_truthy", Target = "deaths" }));
                Assert.False(evaluator.Evaluate(new StepCondition { Type = "var_truthy", Target = "zero" }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_truthy", Target = "mode" }));
                Assert.False(evaluator.Evaluate(new StepCondition { Type = "var_truthy", Target = "empty_str" }));

                // Negate on valid comparisons
                Assert.False(evaluator.Evaluate(new StepCondition { Type = "var_equals", Target = "mode", Value = "gaming", Negate = true }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_equals", Target = "mode", Value = "idle", Negate = true }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_gt", Target = "deaths", Value = "10", Negate = true }));
                Assert.True(evaluator.Evaluate(new StepCondition { Type = "var_truthy", Target = "muted", Negate = true }));

                // Fail-closed: missing variable always returns false even with Negate = true
                foreach (var op in new[] { "var_equals", "var_not_equals", "var_gt", "var_gte", "var_lt", "var_lte", "var_truthy" })
                {
                    Assert.False(evaluator.Evaluate(new StepCondition { Type = op, Target = "does_not_exist", Value = "1", Negate = false }));
                    Assert.False(evaluator.Evaluate(new StepCondition { Type = op, Target = "does_not_exist", Value = "1", Negate = true }));
                }

                // Fail-closed: type mismatches (numeric ops on string/bool, non-numeric RHS) return false even with Negate = true
                foreach (var op in new[] { "var_gt", "var_gte", "var_lt", "var_lte" })
                {
                    Assert.False(evaluator.Evaluate(new StepCondition { Type = op, Target = "mode", Value = "5", Negate = false }));
                    Assert.False(evaluator.Evaluate(new StepCondition { Type = op, Target = "mode", Value = "5", Negate = true }));
                    Assert.False(evaluator.Evaluate(new StepCondition { Type = op, Target = "live", Value = "0", Negate = true }));
                    Assert.False(evaluator.Evaluate(new StepCondition { Type = op, Target = "deaths", Value = "not-a-number", Negate = false }));
                    Assert.False(evaluator.Evaluate(new StepCondition { Type = op, Target = "deaths", Value = "not-a-number", Negate = true }));
                }

                // Fail-closed: var_equals / var_not_equals comparing number variable with non-numeric RHS
                Assert.False(evaluator.Evaluate(new StepCondition { Type = "var_equals", Target = "deaths", Value = "abc", Negate = true }));
                Assert.False(evaluator.Evaluate(new StepCondition { Type = "var_not_equals", Target = "deaths", Value = "abc", Negate = true }));

                // Fail-closed: null VariableService
                var noStoreEvaluator = new StepConditionEvaluator();
                Assert.False(noStoreEvaluator.Evaluate(new StepCondition { Type = "var_equals", Target = "mode", Value = "gaming", Negate = true }));
                Assert.False(noStoreEvaluator.Evaluate(new StepCondition { Type = "var_truthy", Target = "live", Negate = true }));
            }
            finally
            {
                CleanupDir(dir);
            }
        }
    }
}

using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using Command.Auth;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Xunit;

namespace Command.Tests
{
    public sealed class WindowsControllerTests
    {
        private sealed class FakeWin32WindowBackend : IWin32WindowBackend
        {
            public sealed class FakeWindow
            {
                public IntPtr Handle { get; init; }
                public string Title { get; set; } = string.Empty;
                public uint ProcessId { get; init; }
                public string? ProcessName { get; init; }
                public bool Visible { get; set; } = true;
                public bool Minimized { get; set; }
            }

            public uint CurrentProcessId { get; set; } = 9999;
            public IntPtr ForegroundWindow { get; set; } = IntPtr.Zero;
            public Dictionary<IntPtr, FakeWindow> Windows { get; } = new();
            public bool SetForegroundSucceeds { get; set; } = true;
            public bool ShowWindowSucceeds { get; set; } = true;
            public bool PostCloseSucceeds { get; set; } = true;

            public List<(IntPtr Handle, int CmdShow)> ShowWindowCalls { get; } = new();
            public List<IntPtr> SetForegroundCalls { get; } = new();
            public List<IntPtr> PostCloseCalls { get; } = new();

            public void Add(FakeWindow window) => Windows[window.Handle] = window;

            public IReadOnlyList<IntPtr> EnumerateTopLevelWindows() => Windows.Keys.ToList();

            public bool IsWindow(IntPtr hWnd) => Windows.ContainsKey(hWnd);

            public bool IsWindowVisible(IntPtr hWnd) => Windows.TryGetValue(hWnd, out var w) && w.Visible;

            public bool IsIconic(IntPtr hWnd) => Windows.TryGetValue(hWnd, out var w) && w.Minimized;

            public IntPtr GetForegroundWindow() => ForegroundWindow;

            public string GetWindowText(IntPtr hWnd) => Windows.TryGetValue(hWnd, out var w) ? w.Title : string.Empty;

            public uint GetWindowProcessId(IntPtr hWnd) => Windows.TryGetValue(hWnd, out var w) ? w.ProcessId : 0;

            public string? GetProcessName(uint processId) =>
                Windows.Values.FirstOrDefault(w => w.ProcessId == processId)?.ProcessName;

            public bool ShowWindow(IntPtr hWnd, int cmdShow)
            {
                ShowWindowCalls.Add((hWnd, cmdShow));
                return ShowWindowSucceeds;
            }

            public bool SetForegroundWindow(IntPtr hWnd)
            {
                SetForegroundCalls.Add(hWnd);
                return SetForegroundSucceeds;
            }

            public bool PostCloseMessage(IntPtr hWnd)
            {
                PostCloseCalls.Add(hWnd);
                return PostCloseSucceeds;
            }

            public uint GetCurrentProcessId() => CurrentProcessId;
        }

        [Fact]
        public void Controller_ExigePoliticaFullControl()
        {
            var authorize = typeof(WindowsController).GetCustomAttribute<AuthorizeAttribute>();
            Assert.NotNull(authorize);
            Assert.Equal(AuthPolicies.FullControl, authorize.Policy);
        }

        [Fact]
        public void ListWindows_FiltraInvisiveisSemTituloProprioProcessoESistema()
        {
            var backend = new FakeWin32WindowBackend
            {
                CurrentProcessId = 1000,
                ForegroundWindow = new IntPtr(200)
            };
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(100), Title = "Command", ProcessId = 1000, ProcessName = "CommandPC", Visible = true });
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(101), Title = "Hidden", ProcessId = 1001, ProcessName = "notepad", Visible = false });
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(102), Title = "   ", ProcessId = 1002, ProcessName = "notepad", Visible = true });
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(103), Title = "Program Manager", ProcessId = 1003, ProcessName = "explorer", Visible = true });
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(104), Title = "Input", ProcessId = 1004, ProcessName = "TextInputHost", Visible = true });
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(200), Title = "Visual Studio Code", ProcessId = 2000, ProcessName = "Code", Visible = true, Minimized = false });
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(201), Title = "Spotify", ProcessId = 2001, ProcessName = "Spotify", Visible = true, Minimized = true });
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(202), Title = "Browser", ProcessId = 2002, ProcessName = "chrome", Visible = true, Minimized = false });

            var controller = new WindowsController(new WindowManagementService(backend));

            var ok = Assert.IsType<OkObjectResult>(controller.ListWindows().Result);
            var windows = Assert.IsAssignableFrom<IReadOnlyList<DesktopWindowDto>>(ok.Value);

            Assert.Equal(3, windows.Count);
            Assert.Equal(200L, windows[0].Handle);
            Assert.True(windows[0].IsFocused);
            Assert.False(windows[0].IsMinimized);
            Assert.Equal("Code", windows[0].ProcessName);

            Assert.Equal(202L, windows[1].Handle);
            Assert.False(windows[1].IsFocused);
            Assert.False(windows[1].IsMinimized);

            Assert.Equal(201L, windows[2].Handle);
            Assert.True(windows[2].IsMinimized);
        }

        [Theory]
        [InlineData("")]
        [InlineData("   ")]
        [InlineData("kill")]
        [InlineData("cmd.exe")]
        [InlineData("focus; calc")]
        public void PerformAction_RejeitaAcaoForaDaAllowlistCom400(string invalidAction)
        {
            var backend = new FakeWin32WindowBackend();
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(200), Title = "Notepad", ProcessId = 2000, ProcessName = "notepad" });
            var controller = new WindowsController(new WindowManagementService(backend));

            var result = controller.PerformAction(200, new WindowActionRequest { Action = invalidAction, Confirmed = true }).Result;

            var badRequest = Assert.IsType<BadRequestObjectResult>(result);
            var dto = Assert.IsType<WindowActionResultDto>(badRequest.Value);
            Assert.False(dto.Success);
            Assert.Equal(WindowManagementService.ErrorInvalidAction, dto.ErrorCode);
        }

        [Fact]
        public void PerformAction_CloseSemConfirmacaoRetorna400ENaoEnviaWmClose()
        {
            var backend = new FakeWin32WindowBackend();
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(200), Title = "Notepad", ProcessId = 2000, ProcessName = "notepad" });
            var controller = new WindowsController(new WindowManagementService(backend));

            var result = controller.PerformAction(200, new WindowActionRequest { Action = "close", Confirmed = false }).Result;

            var badRequest = Assert.IsType<BadRequestObjectResult>(result);
            var dto = Assert.IsType<WindowActionResultDto>(badRequest.Value);
            Assert.False(dto.Success);
            Assert.Equal(WindowManagementService.ErrorConfirmationRequired, dto.ErrorCode);
            Assert.Empty(backend.PostCloseCalls);
        }

        [Fact]
        public void PerformAction_CloseComConfirmacaoEnviaWmCloseERetorna200()
        {
            var backend = new FakeWin32WindowBackend();
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(200), Title = "Notepad", ProcessId = 2000, ProcessName = "notepad" });
            var controller = new WindowsController(new WindowManagementService(backend));

            var result = controller.PerformAction(200, new WindowActionRequest { Action = "close", Confirmed = true }).Result;

            var ok = Assert.IsType<OkObjectResult>(result);
            var dto = Assert.IsType<WindowActionResultDto>(ok.Value);
            Assert.True(dto.Success);
            Assert.Equal("close", dto.Action);
            Assert.Single(backend.PostCloseCalls, new IntPtr(200));
        }

        [Fact]
        public void PerformAction_FocusRestauraJanelaMinimizadaEFoca()
        {
            var backend = new FakeWin32WindowBackend();
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(300), Title = "Terminal", ProcessId = 3000, ProcessName = "wt", Minimized = true });
            var controller = new WindowsController(new WindowManagementService(backend));

            var result = controller.PerformAction(300, new WindowActionRequest { Action = "focus" }).Result;

            var ok = Assert.IsType<OkObjectResult>(result);
            var dto = Assert.IsType<WindowActionResultDto>(ok.Value);
            Assert.True(dto.Success);
            Assert.Contains((new IntPtr(300), 9), backend.ShowWindowCalls);
            Assert.Single(backend.SetForegroundCalls, new IntPtr(300));
        }

        [Fact]
        public void PerformAction_MinimizeEMaximizeChamamShowWindow()
        {
            var backend = new FakeWin32WindowBackend();
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(301), Title = "Docs", ProcessId = 3001, ProcessName = "chrome" });
            var controller = new WindowsController(new WindowManagementService(backend));

            var minResult = controller.PerformAction(301, new WindowActionRequest { Action = "minimize" }).Result;
            var maxResult = controller.PerformAction(301, new WindowActionRequest { Action = "maximize" }).Result;

            Assert.IsType<OkObjectResult>(minResult);
            Assert.IsType<OkObjectResult>(maxResult);
            Assert.Contains((new IntPtr(301), 6), backend.ShowWindowCalls);
            Assert.Contains((new IntPtr(301), 3), backend.ShowWindowCalls);
        }

        [Fact]
        public void PerformAction_HandleDesconhecidoOuProprioProcessoRetorna404()
        {
            var backend = new FakeWin32WindowBackend { CurrentProcessId = 1000 };
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(100), Title = "Command", ProcessId = 1000, ProcessName = "CommandPC" });
            var controller = new WindowsController(new WindowManagementService(backend));

            var unknownResult = controller.PerformAction(99999, new WindowActionRequest { Action = "focus" }).Result;
            var ownResult = controller.PerformAction(100, new WindowActionRequest { Action = "focus" }).Result;

            var unknownNotFound = Assert.IsType<NotFoundObjectResult>(unknownResult);
            var unknownDto = Assert.IsType<WindowActionResultDto>(unknownNotFound.Value);
            Assert.Equal(WindowManagementService.ErrorWindowNotFound, unknownDto.ErrorCode);

            var ownNotFound = Assert.IsType<NotFoundObjectResult>(ownResult);
            var ownDto = Assert.IsType<WindowActionResultDto>(ownNotFound.Value);
            Assert.Equal(WindowManagementService.ErrorWindowNotFound, ownDto.ErrorCode);
        }

        [Fact]
        public void PerformAction_QuandoWin32RecusaRetorna422Tipado()
        {
            var backend = new FakeWin32WindowBackend { SetForegroundSucceeds = false };
            backend.Add(new FakeWin32WindowBackend.FakeWindow { Handle = new IntPtr(400), Title = "Elevated App", ProcessId = 4000, ProcessName = "regedit" });
            var controller = new WindowsController(new WindowManagementService(backend));

            var result = controller.PerformAction(400, new WindowActionRequest { Action = "focus" }).Result;

            var objectResult = Assert.IsType<ObjectResult>(result);
            Assert.Equal(StatusCodes.Status422UnprocessableEntity, objectResult.StatusCode);
            var dto = Assert.IsType<WindowActionResultDto>(objectResult.Value);
            Assert.False(dto.Success);
            Assert.Equal(WindowManagementService.ErrorWindowActionFailed, dto.ErrorCode);
        }
    }
}

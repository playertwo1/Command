using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Command.Controllers;
using Command.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;

namespace Command.Tests
{
    public class ScreenStreamTests
    {
        private static byte[] CreateTestJpeg(int width = 100, int height = 100)
        {
            using var bmp = new Bitmap(width, height);
            using var g = Graphics.FromImage(bmp);
            g.Clear(Color.Purple);
            using var ms = new MemoryStream();
            bmp.Save(ms, ImageFormat.Jpeg);
            return ms.ToArray();
        }

        [Fact]
        public async Task WriteStreamAsync_OutputsValidMjpegFrames_WhenSessionReady()
        {
            var mockCapture = new Mock<IDesktopCaptureProvider>();
            mockCapture.Setup(c => c.CheckSessionStateAsync(It.IsAny<CancellationToken>())).ReturnsAsync(DesktopSessionState.Ready);
            mockCapture.Setup(c => c.CapturePreviewAsync(It.IsAny<double>(), It.IsAny<int>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(CreateTestJpeg(100, 100));

            var service = new ScreenStreamService(mockCapture.Object, NullLogger<ScreenStreamService>.Instance);

            using var ms = new MemoryStream();
            using var cts = new CancellationTokenSource();

            // Cancel after 800ms so it writes at least one frame even under high CPU load
            cts.CancelAfter(800);

            await service.WriteStreamAsync(ms, fps: 20, quality: 50, scale: 0.5, cts.Token);

            string output = Encoding.ASCII.GetString(ms.ToArray());
            Assert.Contains("--frame", output);
            Assert.Contains("Content-Type: image/jpeg", output);
            Assert.Contains("Content-Length: ", output);
            Assert.False(service.IsStreamingActive);
        }

        [Fact]
        public async Task WriteStreamAsync_OutputsInfoFrame_WhenSessionLocked()
        {
            var mockCapture = new Mock<IDesktopCaptureProvider>();
            mockCapture.Setup(c => c.CheckSessionStateAsync(It.IsAny<CancellationToken>())).ReturnsAsync(DesktopSessionState.SessionLocked);

            var service = new ScreenStreamService(mockCapture.Object, NullLogger<ScreenStreamService>.Instance);

            using var ms = new MemoryStream();
            using var cts = new CancellationTokenSource();

            // Cancel after 800ms
            cts.CancelAfter(800);

            await service.WriteStreamAsync(ms, fps: 10, quality: 70, scale: 0.5, cts.Token);

            string output = Encoding.ASCII.GetString(ms.ToArray());
            Assert.Contains("--frame", output);
            Assert.Contains("Content-Type: image/jpeg", output);
            Assert.False(service.IsStreamingActive);
        }

        [Fact]
        public async Task WriteStreamAsync_RejectsConcurrentClientWithConflictException()
        {
            var mockCapture = new Mock<IDesktopCaptureProvider>();
            mockCapture.Setup(c => c.CheckSessionStateAsync(It.IsAny<CancellationToken>())).ReturnsAsync(DesktopSessionState.Ready);
            mockCapture.Setup(c => c.CapturePreviewAsync(It.IsAny<double>(), It.IsAny<int>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(CreateTestJpeg(80, 60));

            var service = new ScreenStreamService(mockCapture.Object, NullLogger<ScreenStreamService>.Instance);

            using var ms1 = new MemoryStream();
            using var ms2 = new MemoryStream();
            using var cts1 = new CancellationTokenSource();

            // First stream runs in background
            var task1 = Task.Run(() => service.WriteStreamAsync(ms1, fps: 10, quality: 50, scale: 0.5, cts1.Token));

            // Small wait to ensure stream 1 acquires lock
            await Task.Delay(40);
            Assert.True(service.IsStreamingActive);

            // Second concurrent stream should throw ScreenStreamBusyException
            await Assert.ThrowsAsync<ScreenStreamBusyException>(() =>
                service.WriteStreamAsync(ms2, fps: 10, quality: 50, scale: 0.5, CancellationToken.None));

            // Terminate first stream
            cts1.Cancel();
            await task1;

            Assert.False(service.IsStreamingActive);

            // After first stream finishes, another stream should acquire lock without issue
            using var cts3 = new CancellationTokenSource();
            cts3.CancelAfter(80);
            using var ms3 = new MemoryStream();
            await service.WriteStreamAsync(ms3, fps: 10, quality: 50, scale: 0.5, cts3.Token);

            Assert.False(service.IsStreamingActive);
        }

        [Theory]
        [InlineData(3840, 2160, 1280, 720)]
        [InlineData(2160, 3840, 720, 1280)]
        [InlineData(800, 450, 800, 450)]
        public void FluidPreviewCapsShortSideWithoutUpscaling(int width, int height, int previewWidth, int previewHeight)
        {
            Assert.Equal(new Size(previewWidth, previewHeight),
                WindowsDesktopCaptureProvider.PreviewSize(width, height, 1, 720));
        }

        [Fact]
        public async Task SlowOutputDoesNotQueueCapturesAndCancellationReleasesSlot()
        {
            using var cancellation = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            using var output = new BlockedOutput();
            var capture = new Mock<IDesktopCaptureProvider>(MockBehavior.Strict);
            capture.Setup(c => c.CheckSessionStateAsync(It.IsAny<CancellationToken>())).ReturnsAsync(DesktopSessionState.Ready);
            capture.Setup(c => c.CapturePreviewAsync(1, 70, 720, It.IsAny<CancellationToken>())).ReturnsAsync(new byte[] { 0xFF, 0xD8, 0xFF, 0xD9 });
            var service = new ScreenStreamService(capture.Object, NullLogger<ScreenStreamService>.Instance);

            var run = service.WriteStreamAsync(output, 20, 70, 1, cancellation.Token, 720);
            await output.Flushing.Task.WaitAsync(cancellation.Token);
            await Task.Delay(120, cancellation.Token);
            capture.Verify(c => c.CapturePreviewAsync(1, 70, 720, It.IsAny<CancellationToken>()), Times.Once);
            cancellation.Cancel();
            await run;
            Assert.False(service.IsStreamingActive);
        }

        [Fact]
        public async Task CaptureCadenceDoesNotExceedServerCeiling()
        {
            var clock = System.Diagnostics.Stopwatch.StartNew();
            var timestamps = new System.Collections.Generic.List<TimeSpan>();
            using var cancellation = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            var capture = new Mock<IDesktopCaptureProvider>(MockBehavior.Strict);
            capture.Setup(c => c.CheckSessionStateAsync(It.IsAny<CancellationToken>())).ReturnsAsync(DesktopSessionState.Ready);
            capture.Setup(c => c.CapturePreviewAsync(1, 70, 720, It.IsAny<CancellationToken>())).ReturnsAsync(() =>
            {
                timestamps.Add(clock.Elapsed);
                if (timestamps.Count == 4)
                    cancellation.Cancel();
                return new byte[] { 0xFF, 0xD8, 0xFF, 0xD9 };
            });
            var service = new ScreenStreamService(capture.Object, NullLogger<ScreenStreamService>.Instance);
            using var output = new MemoryStream();
            await service.WriteStreamAsync(output, 60, 70, 1, cancellation.Token, 720);

            Assert.Equal(4, timestamps.Count);
            for (int i = 1; i < timestamps.Count; i++)
                Assert.True(timestamps[i] - timestamps[i - 1] >= TimeSpan.FromMilliseconds(48));
        }

        [Fact]
        public async Task CancellationDuringInFlightAsyncCaptureReleasesStreamSlotPromptly()
        {
            var captureStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            var capture = new Mock<IDesktopCaptureProvider>(MockBehavior.Strict);
            capture.Setup(c => c.CheckSessionStateAsync(It.IsAny<CancellationToken>())).ReturnsAsync(DesktopSessionState.Ready);
            capture.Setup(c => c.CapturePreviewAsync(1, 70, 720, It.IsAny<CancellationToken>()))
                .Returns(async (double _, int _, int _, CancellationToken ct) =>
                {
                    captureStarted.TrySetResult();
                    await Task.Delay(Timeout.Infinite, ct);
                    return new byte[] { 0xFF, 0xD8, 0xFF, 0xD9 };
                });

            var service = new ScreenStreamService(capture.Object, NullLogger<ScreenStreamService>.Instance);
            using var output = new MemoryStream();

            var run = service.WriteStreamAsync(output, 20, 70, 1, cts.Token, 720);
            await captureStarted.Task.WaitAsync(TimeSpan.FromSeconds(2));
            Assert.True(service.IsStreamingActive);

            cts.Cancel();
            await run.WaitAsync(TimeSpan.FromSeconds(2));
            Assert.False(service.IsStreamingActive);
        }

        private sealed class BlockedOutput : MemoryStream
        {
            public TaskCompletionSource Flushing { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

            public override Task FlushAsync(CancellationToken cancellationToken)
            {
                Flushing.TrySetResult();
                return Task.Delay(Timeout.Infinite, cancellationToken);
            }
        }

        [Fact]
        public async Task ScreenStreamController_ReturnsConflict_WhenBusyExceptionOccurs()
        {
            var mockService = new Mock<IScreenStreamService>();
            mockService.Setup(s => s.WriteStreamAsync(
                It.IsAny<Stream>(), It.IsAny<int>(), It.IsAny<int>(), It.IsAny<double>(), It.IsAny<CancellationToken>(), It.IsAny<int>()))
                .ThrowsAsync(new ScreenStreamBusyException("STREAM_BUSY: Outro cliente ativo."));

            var controller = new ScreenStreamController(mockService.Object);
            var httpContext = new DefaultHttpContext();
            controller.ControllerContext = new ControllerContext { HttpContext = httpContext };

            var result = await controller.StreamDesktop(10, 70, 0.67);

            var conflictResult = Assert.IsType<ConflictObjectResult>(result);
            Assert.Equal(409, conflictResult.StatusCode);
            Assert.Equal("multipart/x-mixed-replace; boundary=frame", httpContext.Response.ContentType);
            Assert.Equal("no-cache, no-store, must-revalidate", httpContext.Response.Headers["Cache-Control"]);
        }

        [Fact]
        public void ScreenStreamController_GetDisplays_ReturnsEnumeratedDisplays()
        {
            var mockService = new Mock<IScreenStreamService>();
            var mockCapture = new Mock<IDesktopCaptureProvider>();
            var expected = new[]
            {
                new Command.Models.DisplayInfo { Id = "DISPLAY1", Index = 1, Name = "Monitor 1", IsPrimary = true, X = 0, Y = 0, Width = 1920, Height = 1080 },
                new Command.Models.DisplayInfo { Id = "DISPLAY2", Index = 2, Name = "Monitor 2", IsPrimary = false, X = 1920, Y = 0, Width = 2560, Height = 1440 }
            };
            mockCapture.Setup(c => c.GetDisplays()).Returns(expected);

            var controller = new ScreenStreamController(mockService.Object, mockCapture.Object);
            var actionResult = controller.GetDisplays();

            var ok = Assert.IsType<OkObjectResult>(actionResult.Result);
            var displays = Assert.IsAssignableFrom<System.Collections.Generic.IReadOnlyList<Command.Models.DisplayInfo>>(ok.Value);
            Assert.Equal(2, displays.Count);
            Assert.Equal("DISPLAY2", displays[1].Id);
        }

        [Fact]
        public async Task ScreenStreamController_StreamDesktop_ForwardsDisplayId()
        {
            var mockService = new Mock<IScreenStreamService>();
            mockService.Setup(s => s.WriteStreamAsync(
                It.IsAny<Stream>(), 10, 70, 0.67, It.IsAny<CancellationToken>(), 0, "DISPLAY2"))
                .Returns(Task.CompletedTask);

            var controller = new ScreenStreamController(mockService.Object);
            controller.ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() };

            var result = await controller.StreamDesktop(10, 70, 0.67, 0, "DISPLAY2");
            Assert.IsType<EmptyResult>(result);
            mockService.Verify(s => s.WriteStreamAsync(
                It.IsAny<Stream>(), 10, 70, 0.67, It.IsAny<CancellationToken>(), 0, "DISPLAY2"), Times.Once);
        }

        [Fact]
        public async Task ScreenStreamController_StreamDesktop_ForwardsShowCursorFalse()
        {
            var mockService = new Mock<IScreenStreamService>();
            mockService.Setup(s => s.WriteStreamAsync(
                It.IsAny<Stream>(), 10, 70, 0.67, It.IsAny<CancellationToken>(), 0, "DISPLAY1", false))
                .Returns(Task.CompletedTask);

            var controller = new ScreenStreamController(mockService.Object);
            controller.ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() };

            var result = await controller.StreamDesktop(10, 70, 0.67, 0, "DISPLAY1", showCursor: false);
            Assert.IsType<EmptyResult>(result);
            mockService.Verify(s => s.WriteStreamAsync(
                It.IsAny<Stream>(), 10, 70, 0.67, It.IsAny<CancellationToken>(), 0, "DISPLAY1", false), Times.Once);
        }

        [Fact]
        public async Task ScreenStreamService_WriteStreamAsync_ForwardsShowCursorFalseToProvider()
        {
            using var cts = new CancellationTokenSource();
            var capture = new Mock<IDesktopCaptureProvider>(MockBehavior.Strict);
            capture.Setup(c => c.CheckSessionStateAsync(It.IsAny<CancellationToken>()))
                .ReturnsAsync(DesktopSessionState.Ready);
            capture.Setup(c => c.CapturePreviewAsync(0.67, 70, 0, "DISPLAY1", false, It.IsAny<CancellationToken>()))
                .ReturnsAsync(() =>
                {
                    cts.Cancel();
                    return new byte[] { 0xFF, 0xD8, 0xFF, 0xD9 };
                });

            var service = new ScreenStreamService(capture.Object, NullLogger<ScreenStreamService>.Instance);
            using var output = new MemoryStream();
            await service.WriteStreamAsync(output, 10, 70, 0.67, cts.Token, 0, "DISPLAY1", showCursor: false);

            capture.Verify(c => c.CapturePreviewAsync(0.67, 70, 0, "DISPLAY1", false, It.IsAny<CancellationToken>()), Times.Once);
        }
    }
}

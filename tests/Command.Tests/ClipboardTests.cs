using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Text;
using Command.Controllers;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Command.Tests
{
    public class ClipboardTests
    {
        [Fact]
        public void Controller_RequiresPairedDeviceOrApiKeyAuthentication()
        {
            var authorize = typeof(ClipboardController).GetCustomAttribute<AuthorizeAttribute>();
            Assert.NotNull(authorize);
            Assert.Equal("PairedDevice,ApiKey", authorize!.AuthenticationSchemes);
        }

        [Fact]
        public void ServiceRegistration_RegistersClipboardServiceSingleton()
        {
            var services = new ServiceCollection();
            services.AddDeckCore();

            var descriptor = services.FirstOrDefault(s => s.ServiceType == typeof(IClipboardService));
            Assert.NotNull(descriptor);
            Assert.Equal(ServiceLifetime.Singleton, descriptor!.Lifetime);
            Assert.Equal(typeof(WindowsClipboardService), descriptor.ImplementationType);
        }

        [Fact]
        public void Get_ReturnsPlainTextAndUtf8ByteLength()
        {
            var service = new WindowsClipboardService(readClipboardText: () => "Olá Command 🚀");
            var controller = new ClipboardController(service);

            var result = Assert.IsType<OkObjectResult>(controller.Get());
            var payload = Assert.IsType<ClipboardReadResponse>(result.Value);

            Assert.True(payload.HasText);
            Assert.Equal("Olá Command 🚀", payload.Text);
            Assert.Equal(Encoding.UTF8.GetByteCount("Olá Command 🚀"), payload.ByteLength);
        }

        [Fact]
        public void Get_WhenClipboardHasNoText_ReturnsNonErrorEmptyState()
        {
            var service = new WindowsClipboardService(readClipboardText: () => null);
            var controller = new ClipboardController(service);

            var result = Assert.IsType<OkObjectResult>(controller.Get());
            var payload = Assert.IsType<ClipboardReadResponse>(result.Value);

            Assert.False(payload.HasText);
            Assert.Null(payload.Text);
            Assert.Equal(0, payload.ByteLength);
        }

        [Fact]
        public void Get_WhenClipboardExceeds64KiB_Returns413()
        {
            var oversized = new string('a', ClipboardLimits.MaxUtf8Bytes + 1);
            var service = new WindowsClipboardService(readClipboardText: () => oversized);
            var controller = new ClipboardController(service);

            var result = Assert.IsType<ObjectResult>(controller.Get());
            Assert.Equal(413, result.StatusCode);
        }

        [Fact]
        public void Post_WritesLongUtf8TextUpTo64KiB()
        {
            string? captured = null;
            var service = new WindowsClipboardService(writeClipboardText: text => captured = text);
            var controller = new ClipboardController(service);

            var longText = new string('x', 2000) + " — café 🚀";
            var result = Assert.IsType<OkObjectResult>(controller.Post(new ClipboardWriteRequest(longText)));
            var payload = Assert.IsType<ClipboardWriteResponse>(result.Value);

            Assert.True(payload.Success);
            Assert.False(payload.OpenedUrl);
            Assert.Equal(Encoding.UTF8.GetByteCount(longText), payload.ByteLength);
            Assert.Equal(longText, captured);
        }

        [Fact]
        public void Post_WhenTextExceeds64KiB_Returns413WithoutWriting()
        {
            var written = false;
            var service = new WindowsClipboardService(writeClipboardText: _ => written = true);
            var controller = new ClipboardController(service);

            // 16385 * 4-byte emoji = 65540 UTF-8 bytes (> 65536)
            var oversizedUtf8 = string.Concat(Enumerable.Repeat("🚀", 16385));
            var result = Assert.IsType<ObjectResult>(controller.Post(new ClipboardWriteRequest(oversizedUtf8)));

            Assert.Equal(413, result.StatusCode);
            Assert.False(written);
        }

        [Fact]
        public void Post_WhenTextIsNullOrEmpty_Returns400()
        {
            var service = new WindowsClipboardService(writeClipboardText: _ => { });
            var controller = new ClipboardController(service);

            Assert.IsType<BadRequestObjectResult>(controller.Post(null));
            Assert.IsType<BadRequestObjectResult>(controller.Post(new ClipboardWriteRequest(null)));
            Assert.IsType<BadRequestObjectResult>(controller.Post(new ClipboardWriteRequest(string.Empty)));
        }

        [Theory]
        [InlineData("https://example.com/path?q=1")]
        [InlineData("http://localhost:8080/status")]
        [InlineData("  https://github.com/playertwo1/Command  ")]
        public void Post_WithOpenUrl_LaunchesValidatedHttpAndHttpsUrls(string url)
        {
            string? written = null;
            var launched = new List<Uri>();
            var service = new WindowsClipboardService(
                writeClipboardText: text => written = text,
                launchUrl: uri => launched.Add(uri));
            var controller = new ClipboardController(service);

            var result = Assert.IsType<OkObjectResult>(controller.Post(new ClipboardWriteRequest(url, OpenUrl: true)));
            var payload = Assert.IsType<ClipboardWriteResponse>(result.Value);

            Assert.True(payload.Success);
            Assert.True(payload.OpenedUrl);
            Assert.Equal(url, written);
            Assert.Single(launched);
            Assert.Equal(new Uri(url.Trim()).AbsoluteUri, launched[0].AbsoluteUri);
        }

        [Theory]
        [InlineData("file:///C:/Windows/System32/cmd.exe")]
        [InlineData("ms-msdt:/id PCWDiagnostic")]
        [InlineData("javascript:alert(1)")]
        [InlineData("cmd.exe /c calc")]
        [InlineData("ftp://example.com/file.txt")]
        [InlineData("https://example.com && calc.exe")]
        [InlineData("not a url")]
        public void Post_WithOpenUrl_RejectsDisallowedSchemesWith400(string disallowed)
        {
            var written = false;
            var launched = false;
            var service = new WindowsClipboardService(
                writeClipboardText: _ => written = true,
                launchUrl: _ => launched = true);
            var controller = new ClipboardController(service);

            var result = Assert.IsType<BadRequestObjectResult>(
                controller.Post(new ClipboardWriteRequest(disallowed, OpenUrl: true)));

            Assert.Equal(400, result.StatusCode);
            Assert.False(written);
            Assert.False(launched);
        }
    }
}

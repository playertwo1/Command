using System;
using System.Collections.Generic;
using System.Diagnostics;
using Command.Audio;
using Command.Services;
using Microsoft.Extensions.Logging;
using Moq;
using NAudio.CoreAudioApi;
using Xunit;

namespace Command.Tests
{
    public class AudioControlServiceTests
    {
        private sealed class RecordingLogger<T> : ILogger<T>
        {
            public List<(LogLevel Level, string Message, Exception? Exception)> Entries { get; } = new();

            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(LogLevel logLevel) => true;

            public void Log<TState>(
                LogLevel logLevel,
                EventId eventId,
                TState state,
                Exception? exception,
                Func<TState, Exception?, string> formatter)
            {
                Entries.Add((logLevel, formatter(state, exception), exception));
            }
        }

        [Fact]
        public void MuteByProcessName_LogsWarningAndPreservesCount_WhenSessionEnumerationFails()
        {
            var failingDevice = new Mock<IAudioDevice>();
            failingDevice.SetupGet(d => d.Sessions).Throws(new InvalidOperationException("COM session enumeration failed"));

            var enumerator = new Mock<IAudioDeviceEnumerator>();
            enumerator
                .Setup(e => e.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active))
                .Returns(new[] { failingDevice.Object });

            var logger = new RecordingLogger<AudioControlService>();
            var service = new AudioControlService(enumerator.Object, logger);

            var affected = service.MuteByProcessName("Discord", true);

            Assert.Equal(0, affected);
            Assert.Contains(logger.Entries, e => e.Level == LogLevel.Warning && e.Exception is InvalidOperationException);
        }

        [Fact]
        public void MuteByProcessName_LogsDebugForExitedProcess_AndStillMutesMatchingSession()
        {
            var currentProc = Process.GetCurrentProcess();

            var exitedSession = new Mock<IAudioSession>();
            exitedSession.Setup(s => s.GetProcessID()).Returns(2147483647u);

            var activeSession = new Mock<IAudioSession>();
            activeSession.Setup(s => s.GetProcessID()).Returns((uint)currentProc.Id);
            activeSession.SetupProperty(s => s.Mute, false);

            var device = new Mock<IAudioDevice>();
            device.SetupGet(d => d.Sessions).Returns(new[] { exitedSession.Object, activeSession.Object });

            var enumerator = new Mock<IAudioDeviceEnumerator>();
            enumerator
                .Setup(e => e.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active))
                .Returns(new[] { device.Object });

            var logger = new RecordingLogger<AudioControlService>();
            var service = new AudioControlService(enumerator.Object, logger);

            var affected = service.MuteByProcessName(currentProc.ProcessName, true);

            Assert.Equal(1, affected);
            Assert.True(activeSession.Object.Mute);
            Assert.Contains(logger.Entries, e => e.Level == LogLevel.Debug && e.Exception is ArgumentException);
        }

        [Fact]
        public void GetMuteStateByProcessName_LogsWarningAndReturnsNull_WhenDeviceSessionsThrow()
        {
            var failingDevice = new Mock<IAudioDevice>();
            failingDevice.SetupGet(d => d.Sessions).Throws(new InvalidOperationException("Endpoint disconnected"));

            var enumerator = new Mock<IAudioDeviceEnumerator>();
            enumerator
                .Setup(e => e.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active))
                .Returns(new[] { failingDevice.Object });

            var logger = new RecordingLogger<AudioControlService>();
            var service = new AudioControlService(enumerator.Object, logger);

            var muted = service.GetMuteStateByProcessName("Discord");

            Assert.Null(muted);
            Assert.Contains(logger.Entries, e => e.Level == LogLevel.Warning && e.Exception is InvalidOperationException);
        }

        [Fact]
        public void GetMuteStateByProcessName_LogsWarningAndReturnsNull_WhenSessionThrowsUnexpectedException()
        {
            var brokenSession = new Mock<IAudioSession>();
            brokenSession.Setup(s => s.GetProcessID()).Throws(new NotSupportedException("Unexpected COM failure"));

            var device = new Mock<IAudioDevice>();
            device.SetupGet(d => d.Sessions).Returns(new[] { brokenSession.Object });

            var enumerator = new Mock<IAudioDeviceEnumerator>();
            enumerator
                .Setup(e => e.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active))
                .Returns(new[] { device.Object });

            var logger = new RecordingLogger<AudioControlService>();
            var service = new AudioControlService(enumerator.Object, logger);

            var muted = service.GetMuteStateByProcessName("Discord");

            Assert.Null(muted);
            Assert.Contains(logger.Entries, e => e.Level == LogLevel.Warning && e.Exception is NotSupportedException);
        }
    }
}

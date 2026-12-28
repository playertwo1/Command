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

        [Fact]
        public void SetVolumeByProcessName_ClampsToZeroAndOneHundred_UnmutesAndDisposesComProxies()
        {
            var currentProc = Process.GetCurrentProcess();

            var session = new Mock<IAudioSession>();
            session.Setup(s => s.GetProcessID()).Returns((uint)currentProc.Id);
            session.SetupProperty(s => s.Volume, 0.25f);
            session.SetupProperty(s => s.Mute, true);

            var device = new Mock<IAudioDevice>();
            device.SetupGet(d => d.Sessions).Returns(new[] { session.Object });

            var enumerator = new Mock<IAudioDeviceEnumerator>();
            enumerator
                .Setup(e => e.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active))
                .Returns(() => new[] { device.Object });

            var logger = new RecordingLogger<AudioControlService>();
            var service = new AudioControlService(enumerator.Object, logger);

            var affectedHigh = service.SetVolumeByProcessName(currentProc.ProcessName, 145.0);
            Assert.Equal(1, affectedHigh);
            Assert.Equal(1.0f, session.Object.Volume, 3);
            Assert.False(session.Object.Mute);

            var affectedLow = service.SetVolumeByProcessName(currentProc.ProcessName, -25.0);
            Assert.Equal(1, affectedLow);
            Assert.Equal(0.0f, session.Object.Volume, 3);

            var readBack = service.GetVolumeByProcessName(currentProc.ProcessName);
            Assert.Equal(0.0, readBack);

            session.Verify(s => s.Dispose(), Times.Exactly(3));
            device.Verify(d => d.Dispose(), Times.Exactly(3));
        }

        [Fact]
        public void GetActiveAudioProcessNames_ExcludesSystemSoundsAndDisposesComProxies()
        {
            var currentProc = Process.GetCurrentProcess();

            var sysSession = new Mock<IAudioSession>();
            sysSession.SetupGet(s => s.IsSystemSoundsSession).Returns(true);

            var appSession = new Mock<IAudioSession>();
            appSession.SetupGet(s => s.IsSystemSoundsSession).Returns(false);
            appSession.Setup(s => s.GetProcessID()).Returns((uint)currentProc.Id);

            var device = new Mock<IAudioDevice>();
            device.SetupGet(d => d.Sessions).Returns(new[] { sysSession.Object, appSession.Object });

            var enumerator = new Mock<IAudioDeviceEnumerator>();
            enumerator
                .Setup(e => e.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active))
                .Returns(new[] { device.Object });

            var service = new AudioControlService(enumerator.Object, new RecordingLogger<AudioControlService>());
            var names = service.GetActiveAudioProcessNames();

            Assert.Contains(currentProc.ProcessName, names, StringComparer.OrdinalIgnoreCase);
            sysSession.Verify(s => s.Dispose(), Times.Once);
            appSession.Verify(s => s.Dispose(), Times.Once);
            device.Verify(d => d.Dispose(), Times.Once);
        }

        [Fact]
        public void GetMuteStateAndVolume_StopOnFirstMatchAndDisposeVisitedComProxies()
        {
            var currentProc = Process.GetCurrentProcess();

            var firstSession = new Mock<IAudioSession>();
            firstSession.Setup(s => s.GetProcessID()).Returns((uint)currentProc.Id);
            firstSession.SetupGet(s => s.Mute).Returns(true);
            firstSession.SetupGet(s => s.Volume).Returns(0.42f);

            var secondSession = new Mock<IAudioSession>();
            secondSession.Setup(s => s.GetProcessID()).Returns((uint)currentProc.Id);
            secondSession.SetupGet(s => s.Mute).Returns(false);
            secondSession.SetupGet(s => s.Volume).Returns(0.99f);

            var device = new Mock<IAudioDevice>();
            device.SetupGet(d => d.Sessions).Returns(new[] { firstSession.Object, secondSession.Object });

            var enumerator = new Mock<IAudioDeviceEnumerator>();
            enumerator
                .Setup(e => e.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active))
                .Returns(() => new[] { device.Object });

            var service = new AudioControlService(enumerator.Object, new RecordingLogger<AudioControlService>());

            Assert.True(service.GetMuteStateByProcessName(currentProc.ProcessName));
            Assert.Equal(42.0, service.GetVolumeByProcessName(currentProc.ProcessName));

            firstSession.Verify(s => s.Dispose(), Times.Exactly(2));
            secondSession.Verify(s => s.GetProcessID(), Times.Never);
            secondSession.Verify(s => s.Dispose(), Times.Never);
            device.Verify(d => d.Dispose(), Times.Exactly(2));
        }
    }
}

using System;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Hosted background worker that executes scheduled local backups on the
    /// configured cadence (disabled, daily, weekly) and optional startup backup.
    /// Failures are logged as structured warnings and never crash the host.
    /// </summary>
    public class BackupScheduleBackgroundService : BackgroundService
    {
        private static readonly TimeSpan DefaultPollInterval = TimeSpan.FromMinutes(5);

        private readonly LocalBackupCatalogService _catalog;
        private readonly ILogger<BackupScheduleBackgroundService> _logger;
        private readonly Func<DateTime> _utcNow;
        private readonly TimeSpan _pollInterval;

        [ActivatorUtilitiesConstructor]
        public BackupScheduleBackgroundService(
            LocalBackupCatalogService catalog,
            ILogger<BackupScheduleBackgroundService> logger)
            : this(catalog, logger, null, null)
        {
        }

        internal BackupScheduleBackgroundService(
            LocalBackupCatalogService catalog,
            ILogger<BackupScheduleBackgroundService> logger,
            Func<DateTime>? utcNow,
            TimeSpan? pollInterval)
        {
            _catalog = catalog ?? throw new ArgumentNullException(nameof(catalog));
            _logger = logger ?? throw new ArgumentNullException(nameof(logger));
            _utcNow = utcNow ?? (() => DateTime.UtcNow);
            _pollInterval = pollInterval ?? DefaultPollInterval;
        }

        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            TryRunStartupBackup();

            while (!stoppingToken.IsCancellationRequested)
            {
                TryRunScheduledBackupIfDue();

                try
                {
                    await Task.Delay(_pollInterval, stoppingToken);
                }
                catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
                {
                    break;
                }
            }
        }

        internal LocalBackupSnapshotMetadata? TryRunStartupBackup()
        {
            try
            {
                var settings = _catalog.GetSettings();
                if (!settings.RunOnStartup) return null;

                return _catalog.CreateSnapshot(
                    LocalBackupKind.Startup,
                    note: "Automatic startup backup",
                    checkDiskSpace: true);
            }
#pragma warning disable CA1031 // Scheduled background failures must log warnings and never crash the host
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Startup local backup failed");
                _catalog.RecordScheduleError(ex.Message);
                return null;
            }
#pragma warning restore CA1031
        }

        internal LocalBackupSnapshotMetadata? TryRunScheduledBackupIfDue()
        {
            try
            {
                var settings = _catalog.GetSettings();
                if (LocalBackupCadence.Normalize(settings.Cadence) == LocalBackupCadence.Disabled)
                {
                    return null;
                }

                var nowUtc = _utcNow();
                var nextDue = LocalBackupCatalogService.ComputeNextRunUtc(settings, nowUtc);
                if (!nextDue.HasValue || nowUtc < nextDue.Value)
                {
                    return null;
                }

                return _catalog.CreateSnapshot(
                    LocalBackupKind.Scheduled,
                    note: $"Scheduled {settings.Cadence} backup",
                    checkDiskSpace: true);
            }
#pragma warning disable CA1031 // Scheduled background failures must log warnings and never crash the host
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "Scheduled local backup failed");
                _catalog.RecordScheduleError(ex.Message);
                return null;
            }
#pragma warning restore CA1031
        }
    }
}

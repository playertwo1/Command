using System;
using System.IO;
using System.Linq;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public sealed class NotebookBotMigrationU9Tests
    {
        [Fact]
        public void PreviewAndApply_ExcludesTelegram_BlocksDuplicateExecutor_AndSupportsRollback()
        {
            var root = Path.Combine(Path.GetTempPath(), $"cmd-u9-{Guid.NewGuid():N}");
            var src = Path.Combine(root, "legacy");
            var dst = Path.Combine(root, "command");
            var bkp = Path.Combine(root, "backups");
            try
            {
                Directory.CreateDirectory(src);
                Directory.CreateDirectory(dst);
                File.WriteAllText(Path.Combine(src, "profiles.json"), "{\"ok\":true}");
                File.WriteAllText(Path.Combine(src, "telegram_state.json"), "{\"token\":\"secret\"}");
                File.WriteAllText(Path.Combine(dst, "existing.json"), "{\"orig\":1}");

                var planner = new NotebookBotMigrationPlanner();
                var blocked = planner.ApplyWithBackup(src, dst, bkp, isLegacyProcessRunning: true);
                Assert.False(blocked.Applied);
                Assert.Equal("DUPLICATE_EXECUTOR_DETECTED", blocked.StatusCode);

                var preview = planner.BuildPreview(src);
                Assert.Contains(preview.Items, i => i.RelativePath == "profiles.json" && i.Decision == "IMPORT");
                Assert.Contains(preview.Items, i => i.RelativePath == "telegram_state.json" && i.Decision == "SKIP");

                var applied = planner.ApplyWithBackup(src, dst, bkp, isLegacyProcessRunning: false);
                Assert.True(applied.Applied);
                Assert.Equal(1, applied.CopiedFiles);
                Assert.Equal(1, applied.SkippedFiles);
                Assert.True(File.Exists(Path.Combine(dst, "profiles.json")));
                Assert.False(File.Exists(Path.Combine(dst, "telegram_state.json")));

                Assert.True(NotebookBotMigrationPlanner.RollbackFromBackup(applied.BackupDirectory!, dst));
                Assert.True(File.Exists(Path.Combine(dst, "existing.json")));
                Assert.False(File.Exists(Path.Combine(dst, "profiles.json")));
            }
            finally
            {
                if (Directory.Exists(root)) Directory.Delete(root, recursive: true);
            }
        }
    }
}
